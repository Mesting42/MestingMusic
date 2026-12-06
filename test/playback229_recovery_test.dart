import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/network/music_network_diagnostics.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_recovery.dart';
import 'package:mesting_music/features/music_platform/netease/netease_track_sources.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v112_fallback_download_test.dart' show recording;
import 'playback_transition_test.dart' show tune, until;
import 'release_165_preview_playback_test.dart' show example, fixtureMusic;
import 'netease_v116_recovery_test.dart' show mp3Response;
import 'support/deterministic_audio_player.dart';

Track _candidate(String provider, String file) => example.copyWith(
  audioAsset: 'https://fixture.example/$file.mp3',
  audioOrigin: AudioOrigin(provider, 'recording-$provider'),
  playbackQuality: '128',
);

class _Player extends DeterministicAudioPlayer {
  _Player({this.completions});

  final Stream<ProcessingState>? completions;
  final failedFiles = <String>{};
  final openedFiles = <String>[];

  @override
  Stream<ProcessingState> get processingStateStream =>
      completions ?? super.processingStateStream;

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final first = sources.firstOrNull;
    final uri = switch (first) {
      // ignore: experimental_member_use
      LockCachingAudioSource() => first.uri,
      UriAudioSource() => first.uri,
      _ => null,
    };
    if (uri != null) {
      final file = uri.pathSegments.last;
      openedFiles.add(file);
      if (failedFiles.contains(file)) {
        throw PlayerException(0, 'Fixture source cannot be opened', 0);
      }
    }
    return super.setAudioSources(
      sources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      shuffleOrder: shuffleOrder,
    );
  }
}

class _Provider implements NeteaseFallbackSource {
  _Provider(this.label, {this.canMatch = true, this.status});
  @override
  final String label;
  bool canMatch;
  final int? status;
  var searches = 0, resolutions = 0;

  @override
  Future<List<Track>> search(Track original) async {
    searches++;
    return canMatch ? [original] : [];
  }

  @override
  Future<Track?> resolve(Track candidate) async {
    if (status != null) {
      throw NeteaseSourceFailure('resolve_http_error', httpStatus: status);
    }
    return _candidate(label, '$label-${++resolutions}');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    final directory = await Directory.systemTemp.createTemp(
      'mesting229-audio-',
    );
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(paths, null);
      await directory.delete();
    });
  });

  test(
    'NetEase auto advance skips an audio URL the player cannot open',
    () async {
      final completions = StreamController<ProcessingState>.broadcast();
      final player = _Player(completions: completions.stream)
        ..failedFiles.add('unopenable.mp3');
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(() async {
        await handler.debugDispose();
        await completions.close();
      });
      final first = recording(
        id: 'netease_1',
      ).copyWith(audioAsset: 'file:///one.mp3');
      final broken = recording(id: 'netease_2').copyWith(
        audioAsset: 'https://fixture.example/unopenable.mp3',
        audioOrigin: const AudioOrigin(AudioOrigin.netease, '2'),
      );
      final next = recording(
        id: 'netease_3',
      ).copyWith(audioAsset: 'file:///three.mp3');
      await handler.replaceQueue([first, broken, next], autoplay: false);
      var refreshes = 0;
      handler.configureTrackPlaybackResolver(
        (track) async => track,
        candidatePolicy: (track) => track.id == broken.id
            ? PlaybackCandidatePolicy(
                refresh: (_, _) async {
                  refreshes++;
                  return null;
                },
              )
            : null,
        skipUnplayableOnAutomaticAdvance: neteaseCanSkipPlaybackFailure,
      );
      player.at = first.duration;
      completions.add(ProcessingState.completed);

      await until(
        () => player.playing && handler.mediaItem.value?.id == next.id,
      );
      expect(refreshes, 1);
      expect(
        player.openedFiles,
        containsAllInOrder(['unopenable.mp3', 'three.mp3']),
      );
      expect(
        handler.upcomingQueue.map((item) => item.id),
        isNot(contains(broken.id)),
      );
    },
  );

  test(
    'automatic opens another adapter after original and refreshed URLs fail',
    () async {
      final player = _Player()
        ..failedFiles.addAll(['first.mp3', 'renewed.mp3']);
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      final exclusions = <Set<String>>[];
      var refreshes = 0;
      handler.configureTrackPlaybackResolver(
        (_) async => _candidate('first', 'first'),
        candidatePolicy: (_) => PlaybackCandidatePolicy(
          refresh: (_, _) async {
            refreshes++;
            return _candidate('first', 'renewed');
          },
          next: (excluded, _) async {
            exclusions.add(excluded);
            return _candidate('second', 'working');
          },
        ),
      );
      await handler.playSingleTrack(example);
      expect(player.active, isTrue);
      expect(player.openedFiles, [
        'first.mp3',
        'first.mp3',
        'renewed.mp3',
        'working.mp3',
      ]);
      expect(refreshes, 1);
      expect(exclusions.single, {'first'});
      expect(handler.trackForId(example.id)?.audioOrigin?.adapter, 'second');
    },
  );

  test(
    'manual source reports its failure and never plays another adapter',
    () async {
      final player = _Player()..failedFiles.add('first.mp3');
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      handler.configureTrackPlaybackResolver(
        (_) async => _candidate('first', 'first'),
        candidatePolicy: (_) => PlaybackCandidatePolicy(
          manualLabel: '指定音源',
          refresh: (_, _) async => _candidate('wrong-source', 'working'),
        ),
      );
      await expectLater(
        handler.playSingleTrack(example),
        throwsA(
          isA<PlaybackContinuationException>().having(
            (e) => e.message,
            'message',
            contains('指定音源'),
          ),
        ),
      );
      expect(player.openedFiles, ['first.mp3', 'first.mp3']);
      expect(player.active, isFalse);
    },
  );

  test(
    'a new track owns playback while an old recovery lookup is still pending',
    () async {
      final player = _Player()..failedFiles.add('first.mp3');
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      final next = Completer<Track?>();
      var resolvingNext = false;
      handler.configureTrackPlaybackResolver(
        (track) async =>
            track.id == example.id ? _candidate('first', 'first') : track,
        candidatePolicy: (track) => track.id != example.id
            ? null
            : PlaybackCandidatePolicy(
                refresh: (_, _) async => null,
                next: (_, _) {
                  resolvingNext = true;
                  return next.future;
                },
              ),
      );
      final old = handler.playSingleTrack(example);
      await until(() => resolvingNext);
      await handler.playSingleTrack(tune('latest'));
      next.complete(_candidate('other', 'late'));
      await old;
      expect(handler.mediaItem.value?.id, 'latest');
      expect(player.openedFiles, ['first.mp3', 'first.mp3', 'latest.mp3']);
      expect(player.active, isTrue);
    },
  );

  test(
    'official trial selects a full match and recovery excludes the failed adapter',
    () async {
      final first = _Provider('first');
      final other = _Provider('other');
      final client = MockClient((_) async => mp3Response(175));
      addTearDown(client.close);
      final resolver = NeteaseFallbackResolver([first, other], client);
      final music = fixtureMusic({
        'freeTrialInfo': {'start': 0, 'end': 30},
      });
      Future<Track> choose(Set<String> excluded) => resolveNeteaseTrack(
        music: music,
        fallback: resolver,
        allowFallback: true,
        current: () => true,
        track: example,
        quality: PlatformAudioQuality.standard,
        excludedPlaybackAdapters: excluded,
      );
      final original = await choose({});
      expect(original.isPreview, isFalse);
      expect(original.audioOrigin?.adapter, 'first');
      final renewed = await refreshNeteasePlaybackAddress(
        music: music,
        fallback: resolver,
        track: example,
        failed: original,
        quality: PlatformAudioQuality.standard,
        requireQuality: false,
        current: () => true,
      );
      expect(renewed?.audioAsset, isNot(original.audioAsset));
      expect(first.searches, 1);
      final backup = await choose({'first'});
      expect(backup.audioOrigin?.adapter, 'other');
      expect(first.resolutions, 2);
    },
  );

  test(
    'fresh automatic selection follows configured order after a stale match',
    () async {
      final preferred = _Provider('preferred', canMatch: false);
      final second = _Provider('second');
      final client = MockClient((_) async => mp3Response(175));
      addTearDown(client.close);
      final resolver = NeteaseFallbackResolver([preferred, second], client);
      final music = fixtureMusic({
        'freeTrialInfo': {'start': 0, 'end': 30},
      });
      Future<Track> choose() => resolveNeteaseTrack(
        music: music,
        fallback: resolver,
        allowFallback: true,
        current: () => true,
        track: example,
        quality: PlatformAudioQuality.standard,
      );
      final previous = await choose();
      expect(previous.audioOrigin?.adapter, 'second');
      resolver.rejectCachedUrl(previous);
      preferred.canMatch = true;
      expect((await choose()).audioOrigin?.adapter, 'preferred');
    },
  );

  test(
    'an unavailable manually selected provider does not fall back to another',
    () async {
      final selected = _Provider(NeteaseTrackSource.kuwo.adapter!, status: 502);
      final other = _Provider('other');
      final client = MockClient((_) async => mp3Response(175));
      addTearDown(client.close);
      await expectLater(
        resolveNeteaseTrack(
          music: fixtureMusic({'time': 175474}),
          fallback: NeteaseFallbackResolver([selected, other], client),
          allowFallback: true,
          current: () => true,
          track: example,
          quality: PlatformAudioQuality.standard,
          selectedSource: NeteaseTrackSource.kuwo,
          fallbackOnSelectedFailure: false,
        ),
        throwsA(
          isA<MusicPlatformException>().having(
            (e) => e.message,
            'message',
            contains('酷我'),
          ),
        ),
      );
      expect(other.searches, 0);
    },
  );

  for (final hasMatch in [false, true]) {
    test(
      'distinguish missing recording from failed address, match=$hasMatch',
      () async {
        final provider = _Provider('provider', canMatch: hasMatch, status: 502);
        final client = MockClient((_) async => mp3Response(175));
        addTearDown(client.close);
        await expectLater(
          resolveNeteaseTrack(
            music: fixtureMusic({'url': ''}),
            fallback: NeteaseFallbackResolver([provider], client),
            allowFallback: true,
            current: () => true,
            track: example,
            quality: PlatformAudioQuality.standard,
          ),
          throwsA(
            isA<MusicPlatformException>().having(
              (e) => e.code,
              'code',
              hasMatch ? 'source_address' : 'no_complete_recording',
            ),
          ),
        );
      },
    );
  }

  test(
    'compact diagnostics keep the foreground attempt across platforms',
    () async {
      final log = MusicNetworkDiagnostics();
      void record(
        String platform,
        MusicNetworkOutcome outcome, {
        MusicDiagnosticPhase? phase,
      }) => log.record(
        platform: platform,
        operation: MusicNetworkOperation.audio,
        outcome: outcome,
        phase: phase,
      );
      await MusicPlaybackTrace.run(MusicPlaybackRole.foreground, () async {
        record('kugou', MusicNetworkOutcome.http);
        record(
          'netease',
          MusicNetworkOutcome.connection,
          phase: MusicDiagnosticPhase.playbackOpen,
        );
      });
      await MusicPlaybackTrace.run(MusicPlaybackRole.prebuffer, () async {
        record('kugou', MusicNetworkOutcome.http);
      });
      final events = jsonDecode(log.exportCompact())['events'] as List;
      expect(events.map((e) => e['platform']), ['kugou', 'netease']);
      expect(events.map((e) => e['playbackRole']).toSet(), {'foreground'});
      expect(events.map((e) => e['playbackAttempt']).toSet(), hasLength(1));
      expect(events.last['phase'], 'playbackOpen');
    },
  );
}
