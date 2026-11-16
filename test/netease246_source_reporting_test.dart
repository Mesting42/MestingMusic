import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/core/persistence/playback_persistence_controller.dart';
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_coordinator.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_reporter.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_source.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v112_listening_test.dart' show officialOrigin, session, song;
import 'netease_v114_workflows_test.dart' show eapiBody;
import 'release_107_listening_sync_test.dart' show FakeClock, FakeFeed;
import 'support/deterministic_audio_player.dart';

const _owner = 'netease:7';
const _fallbackOrigin = AudioOrigin('BugPk · 网易云同曲', 'netease_17');
final _fallback = song.copyWith(audioOrigin: _fallbackOrigin);

class _ReloadablePlayer extends DeterministicAudioPlayer {
  Completer<void>? loading;
  Completer<void>? startedReload;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final pending = loading;
    if (pending != null) {
      startedReload!.complete();
      await pending.future;
    }
    return super.setAudioSources(
      audioSources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      shuffleOrder: shuffleOrder,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase database;
  late ListeningSyncStore store;
  late FakeClock clock;
  late NeteaseMusicRepository music;
  late List<Map> logs;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = ListeningSyncStore(database);
    clock = FakeClock();
    logs = [];
    final api = NeteaseApi(
      MockClient((request) async {
        if (request.url.path.endsWith('/feedback/weblog')) {
          logs.addAll(
            (jsonDecode(eapiBody(request)['logs'] as String) as List)
                .cast<Map>(),
          );
        }
        return http.Response('{"code":200,"data":{"list":[]}}', 200);
      }),
    )..configure(session);
    music = NeteaseMusicRepository(api);
    addTearDown(database.close);
  });

  NeteaseListeningReporter report(ListeningAudioFeed feed) {
    final reporter = NeteaseListeningReporter(
      feed: feed,
      music: music,
      store: store,
      clock: clock,
      current: () => true,
      automaticTimers: false,
      observeLifecycle: false,
    );
    addTearDown(() async {
      reporter.dispose();
      await reporter.settle();
    });
    return reporter;
  }

  test(
    'same recording switches only count official intervals, after readiness',
    () async {
      final feed = FakeFeed();
      addTearDown(feed.close);
      feed.setTrack(song.copyWith(clearAudioOrigin: true));
      feed.setState(true, true);
      final reporter = report(feed);
      clock.elapse(7000);
      feed.setTrack(song);
      clock.elapse(8000);
      reporter.checkpoint();
      await reporter.settle();
      expect(logs, isEmpty);
      feed.setState(true, false);
      clock.elapse(4000);
      feed.setState(true, true);
      clock.elapse(6000);
      feed.setTrack(_fallback);
      feed.setState(true, true);
      clock.elapse(95000);
      feed.setTrack(song);
      clock.elapse(3000);
      feed.setState(true, true);
      feed.setTrack(song.copyWith(duration: const Duration(minutes: 3)));
      clock.elapse(9000);
      feed.setTrack(null);
      await reporter.settle();
      expect(logs.where((log) => log['action'] == 'startplay'), hasLength(2));
      final plays = logs.where((log) => log['action'] == 'play');
      expect(plays.map((log) => log['json']['realtime']), [6, 9]);
      final rows = await store.entries(_owner);
      expect(rows, hasLength(4));
      expect(
        rows.every((r) => hasOfficialNeteaseListeningOrigin(r.payload)),
        isTrue,
      );
      expect(
        rows.any((row) => row.payload.toString().contains('https:')),
        isFalse,
      );
    },
  );

  test(
    'restored downloads preserve official, third-party and missing origin',
    () async {
      for (final track in [
        song,
        _fallback,
        song.copyWith(clearAudioOrigin: true),
        song.copyWith(
          audioOrigin: const AudioOrigin(AudioOrigin.netease, 'netease_18'),
        ),
      ]) {
        final restored = Track.fromJson(track.toJson());
        final local = downloadedPlaybackTrack(
          AudioDownloadTask(
            id: 'fixture',
            owner: _owner,
            track: restored,
            phase: AudioDownloadPhase.completed,
            uri: 'file:///audio/download.mp3',
          ),
        );
        expect(local.hasLocalAudio, isTrue);
        expect(local.audioOrigin, track.audioOrigin);
        expect(officialNeteaseListeningOrigin(local) != null, track == song);
      }
    },
  );

  test(
    'real handler commits a source after reload and keeps local daily time',
    () async {
      final player = _ReloadablePlayer();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      final persistence = PlaybackPersistenceController(
        database: database,
        audioHandler: handler,
        listeningClock: clock,
      );
      await persistence.activateOwner(_owner);
      persistence.start();
      final localThirdParty = _fallback.copyWith(
        audioAsset: 'file:///fixture.mp3',
      );
      final localOfficial = song.copyWith(
        audioAsset: 'file:///fixture-official.mp3',
      );
      await handler.replaceQueue([localThirdParty], autoplay: true);
      // The deterministic decoder publishes when the test asks for a real
      // handler broadcast. No audio, filesystem media or network is needed.
      await handler.updateNotificationExtras(
        favorite: true,
        lyricsOverlayVisible: false,
        lyricsOverlayLocked: false,
      );
      await database.recordPlayback(_owner, localThirdParty, Duration.zero);
      final reporter = report(
        HandlerListeningAudioFeed(handler, committedSources: true),
      );
      await Future<void>.delayed(Duration.zero);
      clock.elapse(10000);
      player.loading = Completer<void>();
      player.startedReload = Completer<void>();
      final changing = handler.refreshVerifiedSource(
        (_) async => localOfficial,
      );
      await player.startedReload!.future;
      clock.elapse(8000);
      reporter.checkpoint();
      await reporter.settle();
      expect(logs, isEmpty);
      final load = player.loading!;
      player.loading = null;
      load.complete();
      expect(await changing, isTrue);
      clock.elapse(7000);
      expect(
        await handler.refreshVerifiedSource((_) async => localThirdParty),
        isTrue,
      );
      clock.elapse(3000);
      await reporter.settle();
      await persistence.dispose();
      final local = await database
          .select(database.playbackDailyHistories)
          .getSingle();
      expect(local.totalPlayedMs, greaterThanOrEqualTo(20000));
      expect(logs.where((log) => log['action'] == 'startplay'), hasLength(1));
      final duration = logs.singleWhere((log) => log['action'] == 'play');
      expect(duration['json']['realtime'], 7);
    },
  );

  test(
    'summary facts keep held rows distinct from sendable duration',
    () async {
      final now = clock.now;
      for (var i = 0; i < 3; i++) {
        await store.put(
          owner: _owner,
          id: 'summary-$i',
          kind: 'netease-scrobble',
          payload: {
            'id': '17',
            'heardMs': 60500,
            'protocolVersion': i == 2 ? 3 : 2,
            if (i != 0) 'audioOrigin': officialOrigin.toJson(),
          },
          now: now,
          state: ListeningSyncState.open,
        );
      }
      final rows = await store.watchNeteaseTotals(_owner).first;
      final pending = rows.where((row) => row.officialOrigin && !row.native);
      expect(pending.single.seconds, 60);
      expect(rows.fold<int>(0, (sum, row) => sum + row.count), 3);
    },
  );

  test(
    'settings summary stays bounded as distinct listening history grows',
    () async {
      await database.transaction(() async {
        for (var song = 1; song <= 1500; song++) {
          await store.put(
            owner: _owner,
            id: 'summary-large-$song',
            kind: 'netease-scrobble',
            payload: {
              'id': '$song',
              'heardMs': 60500,
              'protocolVersion': 2,
              'audioOrigin': AudioOrigin(
                AudioOrigin.netease,
                'netease_$song',
              ).toJson(),
            },
            now: clock.now,
          );
        }
      });
      final rows = await store.watchNeteaseTotals(_owner).first;
      expect(rows, hasLength(1));
      expect(rows.single.count, 1500);
      expect(rows.single.seconds, 1500 * 60);
      expect(rows.single.officialOrigin, isTrue);
      expect(rows.single.native, isFalse);
    },
  );
}
