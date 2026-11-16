import 'package:mesting_music/core/cache/browse_response_cache.dart';
import 'package:flutter/widgets.dart';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/music_equalizer.dart';
import 'package:mesting_music/features/music_platform/netease/netease_official_effects.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_source.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'release_103_audio_test.dart' show TestEqualizerBridge;
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_reporter.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:drift/native.dart';
import 'release_107_listening_sync_test.dart' show FakeClock, FakeFeed;
import 'netease_v114_workflows_test.dart' show eapiBody;
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/music_platform/domain/membership_badge.dart';
import 'package:mesting_music/shared/models/track.dart';

Track _track() => const Track(
  id: 'netease_163000001',
  title: '测试歌曲',
  artist: '测试歌手',
  album: '测试专辑',
  duration: Duration(minutes: 3),
  audioAsset: 'netease://163000001',
  coverAsset: '',
  lyricsAsset: '',
  source: TrackSource.netease,
);

AudioDownloadManager _manager(AudioDownloadTask task) => AudioDownloadManager(
  client: http.Client(),
  resolveMedia: (track) async => track,
  publish: (file, track, extension, mime) async => task.uri,
  currentOwner: () => 'owner-a',
  directory: () async => Directory.systemTemp,
  persist: (_) async {},
  restored: [task],
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'a retired native bridge cannot release the next platform effect',
    () async {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AndroidMusicEqualizerBridge.channel, (
            call,
          ) async {
            calls.add(call.method);
            if (call.method == 'release') return null;
            return {
              'frequencies': [60000, 230000, 910000, 3600000, 14000000],
              'levels': [0, 0, 0, 0, 0],
              'minimum': -1500,
              'maximum': 1500,
            };
          });
      final old = AndroidMusicEqualizerBridge(),
          next = AndroidMusicEqualizerBridge();
      try {
        await old.bind(7);
        final binding = next.bind(8);
        final lateRelease = old.release();
        await binding;
        await lateRelease;
        await next.apply(8, enabled: true, levels: [1, 2, 3, 2, 1]);
        expect(calls, ['bind', 'bind', 'apply']);
      } finally {
        await next.release();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              AndroidMusicEqualizerBridge.channel,
              null,
            );
      }
    },
  );

  test('member feature ignores a stale browsing snapshot', () async {
    final temporary = await Directory.systemTemp.createTemp(
      'mesting270-membership-',
    );
    final cache = BrowseResponseCache(
      directory: () async => temporary,
      initializeOnRead: true,
    );
    final watch = BrowseCacheWatch(() {});
    var member = false, requests = 0;
    const account = NeteaseSession(
      userId: '7',
      deviceId: 'fixture',
      cookies: {'MUSIC_U': 'synthetic'},
    );
    final client = MockClient((_) async {
      requests++;
      return http.Response(
        jsonEncode({
          'code': 200,
          'data': {
            'associator': {
              'rights': member,
              'expireTime': DateTime(2030).millisecondsSinceEpoch,
            },
          },
        }),
        200,
      );
    });
    final api = NeteaseApi(client, browseCache: cache)..configure(account);
    final music = NeteaseMusicRepository(api);
    await watch.run(() => music.call('/vip/info'));
    member = true;
    final cached = await watch.run(() => music.call('/vip/info'));
    expect(neteaseMembershipTier(cached, DateTime.now()), null);
    final live = await watch.run(music.currentMembership);
    expect(
      neteaseMembershipTier(live, DateTime.now()),
      MembershipBadgeTier.vip,
    );
    expect(requests, 2);
    watch.dispose();
    client.close();
    // Only this freshly-created fixture directory is owned by the test.
    final resolved = await temporary.resolveSymbolicLinks();
    expect(Directory(resolved).parent.path, Directory.systemTemp.absolute.path);
    await temporary.delete(recursive: true);
  });

  test('missing exported document becomes a durable corrupted task', () async {
    final manager = _manager(
      AudioDownloadTask(
        id: 'download-1',
        owner: 'owner-a',
        track: _track(),
        phase: AudioDownloadPhase.completed,
        uri: 'content://missing',
      ),
    );
    addTearDown(manager.dispose);

    await manager.revalidateCompletedFiles(
      owner: 'owner-a',
      readable: (_) async => false,
    );

    expect(manager.taskById('download-1')?.phase, AudioDownloadPhase.corrupted);
    expect(manager.remove('download-1'), isTrue);
  });

  test(
    'a restored corrupted task returns to downloaded when the file is readable',
    () async {
      final manager = _manager(
        AudioDownloadTask(
          id: 'download-2',
          owner: 'owner-a',
          track: _track(),
          phase: AudioDownloadPhase.corrupted,
          uri: 'content://restored',
        ),
      );
      addTearDown(manager.dispose);

      await manager.revalidateCompletedFiles(
        owner: 'owner-a',
        readable: (_) async => true,
      );

      expect(
        manager.taskById('download-2')?.phase,
        AudioDownloadPhase.completed,
      );
    },
  );

  test('official NetEase member tiers require active rights', () {
    final now = DateTime.now();
    expect(
      neteaseMembershipTier({
        'data': {
          'associator': {
            'rights': true,
            'expireTime': now
                .add(const Duration(days: 1))
                .millisecondsSinceEpoch,
          },
        },
      }, now),
      MembershipBadgeTier.vip,
    );
    expect(
      neteaseMembershipTier({
        'data': {
          'associator': {
            'rights': true,
            'expireTime': now
                .subtract(const Duration(minutes: 1))
                .millisecondsSinceEpoch,
          },
        },
      }, now),
      isNull,
    );
  });

  test(
    'official presets use actual ten-band curves and keep platform settings separate',
    () async {
      expect(neteaseOfficialEqPresets.length, 22);
      final pop = neteaseOfficialEqPresets.singleWhere((p) => p.id == 'pop');
      expect(pop.levels, [-1.5, -1, 0, 1.79, 4, 3.79, 1.79, .5, -1, 1]);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final kugou = MusicEqualizerController(
        bridge: TestEqualizerBridge(),
        preferences: preferences,
        sessions: const Stream.empty(),
        preferenceKey: musicEqualizerPreferenceKey,
      );
      final netease = MusicEqualizerController(
        bridge: TestEqualizerBridge(),
        preferences: preferences,
        sessions: const Stream.empty(),
        preferenceKey: '${musicEqualizerPreferenceKey}_netease',
        authorizeEffect: (_) async => true,
      );
      addTearDown(kugou.dispose);
      addTearDown(netease.dispose);
      await kugou.selectPreset('摇滚');
      await netease.selectCurve(
        frequencies: NeteaseOfficialEqPreset.frequencies,
        levels: pop.levels,
        effectId: 'netease-official:pop',
        effectName: '网易云官方 · 流行',
      );
      expect(kugou.state.preset, '摇滚');
      expect(netease.state.effectId, 'netease-official:pop');
      expect(
        jsonDecode(
          preferences.getString(musicEqualizerPreferenceKey)!,
        )['preset'],
        '摇滚',
      );
    },
  );

  test(
    'persisted official effect stays silent until real membership is checked',
    () async {
      final checked = Completer<bool>();
      SharedPreferences.setMockInitialValues({
        musicEqualizerPreferenceKey: jsonEncode({
          'enabled': true,
          'effectId': 'netease-official:pop',
          'effectName': '官方流行',
        }),
      });
      final bridge = TestEqualizerBridge();
      final controller = MusicEqualizerController(
        bridge: bridge,
        preferences: await SharedPreferences.getInstance(),
        currentSession: 8,
        sessions: const Stream.empty(),
        authorizeEffect: (_) => checked.future,
      );
      addTearDown(controller.dispose);
      expect(controller.state.enabled, false);
      checked.complete(false);
      await controller.bind();
      expect(controller.state.enabled, false);
      expect(bridge.applied.any((a) => a.enabled), false);
    },
  );

  test(
    'expired member effect releases hardware even when applying disabled state would fail',
    () async {
      SharedPreferences.setMockInitialValues({});
      var member = true;
      final bridge = TestEqualizerBridge();
      final controller = MusicEqualizerController(
        bridge: bridge,
        preferences: await SharedPreferences.getInstance(),
        sessions: const Stream.empty(),
        currentSession: 8,
        automaticRightsChecks: false,
        authorizeEffect: (_) async => member,
      );
      addTearDown(controller.dispose);
      await controller.selectCurve(
        frequencies: NeteaseOfficialEqPreset.frequencies,
        levels: neteaseOfficialEqPresets.first.levels,
        effectId: 'netease-official:acg',
        effectName: 'ACG',
      );
      expect(controller.state.enabled, true);
      final before = bridge.releases;
      member = false;
      bridge.failApply = true;
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await controller.bind();
      expect(controller.state.enabled, false);
      expect(bridge.releases, greaterThan(before));
    },
  );

  test('late file validation cannot resurrect a removed task', () async {
    final task = AudioDownloadTask(
      id: 'stale',
      owner: 'owner-a',
      track: _track(),
      phase: AudioDownloadPhase.completed,
      uri: 'content://old',
    );
    final manager = _manager(task);
    addTearDown(manager.dispose);
    final result = Completer<bool>();
    final check = manager.revalidateCompletedFiles(
      owner: 'owner-a',
      readable: (_) => result.future,
    );
    await Future<void>.delayed(Duration.zero);
    expect(manager.remove(task.id), true);
    result.complete(false);
    await check;
    expect(manager.taskById(task.id), null);
  });

  test(
    'member-enabled third-party local playback starts a new official interval',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      final clock = FakeClock();
      final logs = <Map<String, dynamic>>[];
      const account = NeteaseSession(
        userId: '7',
        deviceId: 'fixture',
        cookies: {'MUSIC_U': 'synthetic-member-test'},
      );
      final thirdParty = _track().copyWith(
        audioAsset: 'file:///fixture.mp3',
        audioOrigin: const AudioOrigin('BugPk · 网易云同曲', 'netease_163000001'),
      );
      final api = NeteaseApi(
        MockClient((request) async {
          final path = request.url.path;
          if (path.contains('vip/info')) {
            return http.Response(
              jsonEncode({
                'code': 200,
                'data': {
                  'associator': {
                    'rights': true,
                    'expireTime': DateTime.now()
                        .add(const Duration(days: 2))
                        .millisecondsSinceEpoch,
                  },
                },
              }),
              200,
            );
          }
          if (path.contains('song/enhance/player/url')) {
            return http.Response(
              '{"code":200,"data":[{"id":163000001,"url":"https://media.example/song.mp3","time":180000}]}',
              200,
            );
          }
          if (path.contains('feedback/weblog')) {
            final body = eapiBody(request);
            logs.addAll(
              (jsonDecode(body['logs'] as String) as List)
                  .cast<Map<String, dynamic>>(),
            );
          }
          return http.Response('{"code":200,"data":{"list":[]}}', 200);
        }),
      )..configure(account);
      final music = NeteaseMusicRepository(api);
      final feed = FakeFeed();
      feed.setTrack(thirdParty);
      feed.setState(true, true);
      final reporter = NeteaseListeningReporter(
        feed: feed,
        music: music,
        store: store,
        clock: clock,
        current: () => true,
        verifyLocalRecording: (_) async => true,
        automaticTimers: false,
        observeLifecycle: false,
      );
      addTearDown(() async {
        reporter.dispose();
        await reporter.settle();
        await database.close();
      });
      await Future<void>.delayed(Duration.zero);
      clock.elapse(10000);
      feed.setTrack(null);
      await reporter.settle();

      expect(logs.any((row) => row['action'] == 'startplay'), isTrue);
      expect(logs.any((row) => row['action'] == 'play'), isTrue);
      final rows = await store.entries(account.identity.ownerId);
      final played = rows.singleWhere((r) => r.kind == 'netease-scrobble');
      expect(
        AudioOrigin.fromJson(played.payload['audioOrigin'])?.isNetease,
        false,
      );
      expect(hasMemberLocalListeningGrant(played.payload), true);
      final totals = await store
          .watchNeteaseTotals(account.identity.ownerId)
          .first;
      expect(totals.where((row) => row.memberLocalOrigin).isNotEmpty, true);
    },
  );
  for (final scenario in [
    'non-member',
    'expired',
    'wrong-id',
    'preview',
    'no-copyright',
    'mismatch',
    'unknown-origin',
    'streaming',
    'gain-membership',
    'expires-during-play',
    'expires-with-speed-change',
    'unknown-expiry',
    'continuous-long-play',
  ]) {
    test('member local listening boundary: $scenario', () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      final clock = FakeClock();
      var member = scenario != 'non-member' && scenario != 'gain-membership';
      final expires = clock.now
          .add(
            Duration(
              seconds: scenario == 'expired'
                  ? -1
                  : (scenario == 'expires-during-play' ||
                        scenario == 'expires-with-speed-change')
                  ? 10
                  : 3600,
            ),
          )
          .millisecondsSinceEpoch;
      const account = NeteaseSession(
        userId: '7',
        deviceId: 'fixture',
        cookies: {'MUSIC_U': 'synthetic'},
      );
      final api = NeteaseApi(
        MockClient((request) async {
          if (request.url.path.contains('vip/info')) {
            return http.Response(
              jsonEncode({
                'code': 200,
                'data': {
                  'associator': {
                    'rights': member,
                    if (scenario != 'unknown-expiry') 'expireTime': expires,
                  },
                },
              }),
              200,
            );
          }
          if (request.url.path.contains('song/enhance/player/url')) {
            return http.Response(
              jsonEncode({
                'code': 200,
                'data': [
                  {
                    'id': scenario == 'wrong-id' ? 7 : 163000001,
                    'url': scenario == 'no-copyright'
                        ? null
                        : 'https://media.example/full.mp3',
                    'time': scenario == 'preview' ? 30000 : 180000,
                    if (scenario == 'preview') 'freeTrialInfo': {'end': 30000},
                  },
                ],
              }),
              200,
            );
          }
          return http.Response('{"code":200,"data":{"list":[]}}', 200);
        }),
      )..configure(account);
      final local = _track().copyWith(
        audioAsset: scenario == 'streaming'
            ? 'https://third.example/song.mp3'
            : 'content://downloads/file',
        audioOrigin: scenario == 'unknown-origin'
            ? null
            : const AudioOrigin('第三方', 'recording-1'),
      );
      // This older held row must never be promoted when membership changes.
      await store.put(
        owner: account.identity.ownerId,
        id: 'old-third-party',
        kind: 'netease-scrobble',
        payload: {
          'id': '163000001',
          'audioOrigin': const AudioOrigin('第三方', 'recording-1').toJson(),
          'time': 30,
          'heardMs': 30000,
          'startlogtime': clock.now.millisecondsSinceEpoch ~/ 1000,
        },
        now: clock.now,
        state: ListeningSyncState.queued,
      );
      final feed = FakeFeed()
        ..setTrack(local)
        ..setState(true, true);
      final reporter = NeteaseListeningReporter(
        feed: feed,
        music: NeteaseMusicRepository(api),
        store: store,
        clock: clock,
        current: () => true,
        automaticTimers: false,
        observeLifecycle: false,
        verifyLocalRecording: (_) async => scenario != 'mismatch',
      );
      Future<void> flush() async {
        for (var i = 0; i < 3; i++) {
          await Future<void>.delayed(Duration.zero);
          await reporter.settle();
        }
      }

      addTearDown(() async {
        reporter.dispose();
        await reporter.settle();
        await database.close();
      });
      await flush();
      if (scenario == 'gain-membership') {
        clock.elapse(30000);
        member = true;
        reporter.checkpoint();
        await flush();
      }
      if (scenario == 'continuous-long-play') {
        clock.elapse(80000);
        reporter.checkpoint();
        await flush();
        clock.elapse(40000);
      } else if (scenario == 'expires-with-speed-change') {
        clock.elapse(8000);
        feed.setState(true, true, speed: 2);
        clock.elapse(12000);
      } else {
        clock.elapse(scenario == 'expires-during-play' ? 20000 : 10000);
      }
      reporter.checkpoint();
      await flush();
      feed.setTrack(null);
      await flush();
      final rows = await store.entries(account.identity.ownerId);
      expect(
        (await store.entry(account.identity.ownerId, 'old-third-party'))?.state,
        ListeningSyncState.queued,
      );
      final newRows = rows
          .where(
            (r) => r.kind == 'netease-scrobble' && r.id != 'old-third-party',
          )
          .toList();
      if (scenario == 'continuous-long-play') {
        expect(newRows, hasLength(1));
        expect(newRows.single.number('heardMs'), 120000);
        expect(rows.where((r) => r.kind == 'netease-startplay'), hasLength(1));
      } else if (scenario == 'gain-membership' ||
          scenario == 'expires-during-play' ||
          scenario == 'expires-with-speed-change') {
        expect(newRows, hasLength(1));
        expect(newRows.single.number('heardMs'), 10000);
        if (scenario == 'expires-with-speed-change') {
          expect(newRows.single.number('mediaHeardMs'), 12000);
        }
        expect(hasMemberLocalListeningGrant(newRows.single.payload), true);
        expect(
          AudioOrigin.fromJson(newRows.single.payload['audioOrigin'])?.adapter,
          '第三方',
        );
      } else {
        expect(newRows, isEmpty);
      }
    });
  }
}
