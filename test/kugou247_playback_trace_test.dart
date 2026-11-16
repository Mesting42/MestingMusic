import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/open.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_playback_trace.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_coordinator.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_repository.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_worker.dart';
import 'release_107_listening_sync_test.dart' as fixture;
import 'support/deterministic_audio_player.dart';

const _hash = '0123456789abcdef0123456789abcdef';
const _origin = AudioOrigin(
  AudioOrigin.kugou,
  'kugou_$_hash',
  mediaHash: _hash,
  albumRecordingId: '7654321',
);
final _official = fixture.track.copyWith(
  audioAsset: 'https://cdn.example.test/official.mp3',
  audioOrigin: _origin,
);
final _measurement = {
  'traceProtocol': kugouPlaybackTraceProtocol,
  'heardMs': 75000,
  'recordingId': '7654321',
  'title': 'A & B',
  'trackId': _official.id,
  'hash': _hash,
  'audioOrigin': _origin.toJson(),
  'endedAtMs': DateTime.utc(
    2026,
    11,
    14,
    1,
    58,
    37,
    426,
  ).millisecondsSinceEpoch,
  'reason': '完整播放',
};

class _Trace implements KugouPlaybackTraceGateway {
  final calls = <Map<String, Object?>>[];
  final first = Completer<void>();
  Future<void>? waitForReceipt;
  bool uncertain = false;
  @override
  Future<bool> report(identity, Map<String, Object?> measurement) async {
    calls.add(measurement);
    if (!first.isCompleted) first.complete();
    await waitForReceipt;
    if (uncertain) throw const SocketException('fixture');
    return true;
  }
}

class _HistorySignal extends fixture.FakeGateway {
  final uploaded = Completer<void>();

  @override
  Future<bool> uploadHistory(
    PlatformSession identity,
    String recordingId,
    int time,
    int count,
  ) async {
    final accepted = await super.uploadHistory(
      identity,
      recordingId,
      time,
      count,
    );
    if (!uploaded.isCompleted) uploaded.complete();
    return accepted;
  }
}

class _UnavailableMetadata extends fixture.FakeGateway {
  @override
  Future<void> prepare(identity) async =>
      throw const SocketException('fixture');
  @override
  Future<String> resolveRecording(identity, String trackId) async =>
      throw const SocketException('fixture');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    const dll = String.fromEnvironment('SQLITE3_TEST_DLL');
    if (Platform.isWindows && dll.isNotEmpty) {
      open.overrideFor(OperatingSystem.windows, () => DynamicLibrary.open(dll));
    }
  });

  test(
    'recent playback retains the 1.1.15 account and routes with a main token',
    () async {
      const owner = PlatformSession(
        userId: '4294967297',
        token: 'fixture-base',
        kugouStandardToken: 'fixture-main',
      );
      final calls = <http.Request>[];
      final api = MusicPlatformApi(
        server: fixture.LocalServer(),
        client: MockClient((request) async {
          calls.add(request);
          return http.Response(
            jsonEncode({
              'status': 1,
              'data': {
                'songs': [
                  {'mxid': 7654321, 'ot': 10000, 'pc': 1},
                ],
              },
            }),
            200,
          );
        }),
      )..session = owner;
      final repository = KugouListeningRepository(api);
      expect((await repository.history(owner)).single.recordingId, '7654321');
      expect(
        await repository.uploadHistory(owner, '7654321', 10000, 1),
        isTrue,
      );
      expect(calls.map((request) => request.url.path), [
        '/user/history',
        '/playhistory/upload',
      ]);
      expect(calls.map((request) => request.method), ['GET', 'POST']);
      expect(calls.last.url.queryParameters, containsPair('mxid', '7654321'));
      expect(calls.last.url.queryParameters, containsPair('time', '10000'));
      expect(calls.last.url.queryParameters, containsPair('pc', '1'));
      for (final request in calls) {
        expect(
          request.headers['Authorization'],
          'token=fixture-base;userid=4294967297',
        );
      }
    },
  );

  test(
    'new history can dispatch during a stalled BI receipt and failed history read',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database);
      final gateway = _HistorySignal()..failHistory = true;
      final receipt = Completer<void>();
      final trace = _Trace()..waitForReceipt = receipt.future;
      final now = DateTime(2026, 11, 15);
      const owner = 'kugou:12345';
      for (final segment in ['new', 'previous-process']) {
        await store.put(
          owner: owner,
          id: 'history:$segment',
          kind: 'history',
          payload: {
            ..._measurement,
            'segmentId': segment,
            'playCount': 1,
            'time': 10000,
          },
          now: now,
        );
      }
      await store.put(
        owner: owner,
        id: 'trace:new',
        kind: 'playback_trace',
        payload: {..._measurement, 'segmentId': 'new'},
        now: now,
      );
      final worker = ListeningSyncWorker(
        store: store,
        gateway: gateway,
        playbackTraceGateway: trace,
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
        now: () => now,
      )..registerLiveSegment('new');
      addTearDown(worker.dispose);
      final work = worker.flush();
      try {
        await trace.first.future.timeout(const Duration(seconds: 2));
        await gateway.uploaded.future.timeout(const Duration(seconds: 2));
      } finally {
        receipt.complete();
        await work;
      }
      expect(gateway.historyWrites, 1);
      expect(
        (await store.entry(owner, 'history:previous-process'))?.state,
        ListeningSyncState.queued,
      );
      gateway.failHistory = false;
      await worker.flush();
      expect(gateway.historyWrites, 2);
      expect(
        (await store.entry(owner, 'history:new'))?.state,
        ListeningSyncState.accepted,
      );
      expect(
        (await store.entry(owner, 'history:previous-process'))?.state,
        ListeningSyncState.accepted,
      );
    },
  );

  test('main packet matches independently encoded native-layout fixture', () {
    final packet = KugouPlaybackTracePacket.encode(
      userId: 12345,
      time: DateTime.utc(2026, 11, 14),
      ipAddress: [192, 168, 1, 7],
      fields: {
        'a': '4',
        'ivar2': '75000',
        'scid_albumid': '7654321',
        'i': '12345',
      },
    );
    const expected =
        'c0a80107393000000000000099510000000080a0e6400034000000'
        '789c4bb43551cb2c4b2c32b23537353030502b4ece4c894fcc492acdcd4cb135'
        '37333531363254cbb43534323631050029570c90';
    expect(
      packet.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(),
      expected,
    );
  });

  test(
    'real measurement uses native fields and sends no account token',
    () async {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('OK', 200);
      });
      final repository = KugouPlaybackTraceRepository(
        client: client,
        currentIdentity: () => fixture.identity,
        device: () async => {'mid': 'own-device', 'uuid': 'own-uuid'},
        installationId: () async => 'd55d5d33-1e6b-4023-a2ee-123456789abc',
        deviceInfo: () async =>
            const ListeningDeviceInfo('fixture-model', '16', 1080, 2400),
        ipAddress: () async => [10, 0, 0, 7],
        clock: () => DateTime.utc(2026, 11, 14, 2),
      );
      expect(await repository.report(fixture.identity, _measurement), isTrue);
      final request = requests.single;
      expect(
        request.url.toString(),
        'http://kgmobilestat.kugou.com/app/i/dataflow.php'
        '?cmd=10000&utf8encode=1&imei=own-device',
      );
      final header = ByteData.sublistView(
        Uint8List.fromList(request.bodyBytes),
      );
      expect(request.bodyBytes.sublist(0, 4), [10, 0, 0, 7]);
      expect(header.getUint64(4, Endian.little), 12345);
      expect(
        header.getUint32(23, Endian.little),
        request.bodyBytes.length - 27,
      );
      final line = utf8.decode(
        ZLibDecoder().convert(request.bodyBytes.sublist(27)),
      );
      expect(line, contains('a=4&b=播放'));
      expect(line, contains('ivar2=75000'));
      expect(line, contains('scid_albumid=7654321'));
      expect(line, contains('sty=音频&fs=完整播放'));
      expect(line, contains('c=d55d5d33-1e6b-4023-a2ee-123456789abc&'));
      expect(line, contains('uuid=own-uuid&'));
      expect(line, contains('client_event_time='));
      expect(line, contains('37.426'));
      expect(line, contains('sn=A   B'));
      expect(line, isNot(contains(fixture.identity.token)));
      client.close();
    },
  );

  test(
    'native receipt requires exact OK and never retries another host',
    () async {
      for (final reply in ['ok', ' OK ', 'OK\n', '{}', '']) {
        var calls = 0;
        final client = MockClient((request) async {
          calls++;
          return http.Response(reply, 200);
        });
        final repository = KugouPlaybackTraceRepository(
          client: client,
          currentIdentity: () => fixture.identity,
          device: () async => {'mid': 'own-device', 'uuid': 'own-uuid'},
          installationId: () async => 'd55d5d33-1e6b-4023-a2ee-123456789abc',
          deviceInfo: () async =>
              const ListeningDeviceInfo('fixture-model', '16', 1080, 2400),
          ipAddress: () async => [10, 0, 0, 7],
        );
        final accepted = await repository.report(
          fixture.identity,
          _measurement,
        );
        expect(accepted, reply == 'ok');
        expect(calls, 1);
        client.close();
      }
    },
  );

  test(
    'fresh measured span excludes seek and buffer and uses one upload lane',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      final feed = fixture.FakeFeed(), clock = fixture.FakeClock();
      final gateway = fixture.FakeGateway(), trace = _Trace();
      final coordinator = ListeningSyncCoordinator(
        feed: feed,
        store: store,
        gateway: gateway,
        playbackTraceGateway: trace,
        currentIdentity: () => fixture.identity,
        prepareOwner: (_) async {},
        clock: clock,
        monotonicMilliseconds: () => clock.elapsedMicroseconds ~/ 1000,
        observeLifecycle: false,
        automaticTimers: false,
      );
      await coordinator.activate(fixture.identity);
      feed.setTrack(_official);
      feed.setState(true, true);
      clock.elapse(5000);
      feed.setState(true, false);
      clock.elapse(7000);
      feed.setState(true, true);
      feed.seek(true);
      clock.elapse(9000);
      feed.seek(false);
      clock.elapse(10000);
      feed.setState(false, true);
      await coordinator.settled;
      await trace.first.future.timeout(const Duration(seconds: 2));
      expect(trace.calls.single['heardMs'], 15000);
      expect(trace.calls.single['recordingId'], '7654321');
      expect(gateway.events, isEmpty);
      await coordinator.dispose();
      await feed.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await database.close();
    },
  );

  test('unknown native receipt and old queued rows cannot replay', () async {
    final database = AppDatabase(NativeDatabase.memory());
    final store = ListeningSyncStore(database),
        trace = _Trace()..uncertain = true;
    final now = DateTime(2026, 11, 14, 11);
    await store.put(
      owner: 'kugou:12345',
      id: 'trace-current',
      kind: 'playback_trace',
      payload: {..._measurement, 'segmentId': 'current'},
      now: now,
    );
    await store.put(
      owner: 'kugou:12345',
      id: 'trace-old',
      kind: 'playback_trace',
      payload: {
        'traceProtocol': kugouPlaybackTraceProtocol,
        'segmentId': 'previous-process',
        'recordingId': '7654321',
        'heardMs': 1800000,
      },
      now: now,
    );
    final worker = ListeningSyncWorker(
      store: store,
      gateway: fixture.FakeGateway(),
      playbackTraceGateway: trace,
      identity: fixture.identity,
      currentIdentity: () => fixture.identity,
      now: () => now,
    )..registerLiveSegment('current');
    await worker.flush();
    await worker.flush();
    await worker.verifyPending();
    expect(trace.calls, hasLength(1));
    expect(
      (await store.entry('kugou:12345', 'trace-current'))!.state,
      ListeningSyncState.unknown,
    );
    expect(
      (await store.entry('kugou:12345', 'trace-old'))!.state,
      ListeningSyncState.interrupted,
    );
    worker.dispose();
    await database.close();
  });

  test(
    'same song switches between official, third-party and local audio',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      final feed = fixture.FakeFeed(), clock = fixture.FakeClock();
      final gateway = fixture.FakeGateway(), trace = _Trace();
      final coordinator = ListeningSyncCoordinator(
        feed: feed,
        store: store,
        gateway: gateway,
        playbackTraceGateway: trace,
        currentIdentity: () => fixture.identity,
        prepareOwner: (_) async {},
        clock: clock,
        monotonicMilliseconds: () => clock.elapsedMicroseconds ~/ 1000,
        observeLifecycle: false,
        automaticTimers: false,
      );
      await coordinator.activate(fixture.identity);
      feed.setTrack(_official);
      feed.setState(true, true);
      clock.elapse(18000);
      feed.setTrack(
        _official.copyWith(
          audioAsset: 'https://cdn.example.test/other.mp3',
          audioOrigin: const AudioOrigin('other', 'same song'),
        ),
      );
      // Settle this current interval before simulating minutes spent on other
      // sources. The worker deliberately expires events delayed over two minutes.
      await coordinator.settled;
      await trace.first.future.timeout(const Duration(seconds: 2));
      feed.setState(true, true);
      clock.elapse(60000);
      feed.setTrack(
        _official.copyWith(
          audioAsset: 'file:///imported.mp3',
          clearAudioOrigin: true,
        ),
      );
      feed.setState(true, true);
      clock.elapse(60000);
      feed.setTrack(
        _official.copyWith(audioAsset: 'content://downloads/test.mp3'),
      );
      feed.setState(true, true);
      clock.elapse(11000);
      feed.setTrack(_official);
      feed.setState(true, true);
      clock.elapse(7000);
      feed.setState(false, true);
      await coordinator.settled;
      await trace.first.future.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(trace.calls.map((row) => row['heardMs']), [18000, 11000, 7000]);
      expect(trace.calls.map((row) => row['recordingId']).toSet(), {'7654321'});
      expect(gateway.events, isEmpty);
      await coordinator.dispose();
      await feed.close();
      await database.close();
    },
  );

  test(
    'unavailable legacy setup and one missing ID do not block known playback',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database), trace = _Trace();
      final now = DateTime(2026, 11, 14, 11);
      const origin = AudioOrigin(
        AudioOrigin.kugou,
        'kugou_$_hash',
        mediaHash: _hash,
      );
      for (final id in ['missing', 'known']) {
        await store.put(
          owner: 'kugou:12345',
          id: id,
          kind: 'playback_trace',
          payload: {
            ..._measurement,
            'segmentId': id,
            if (id == 'missing') ...{
              'recordingId': '',
              'audioOrigin': origin.toJson(),
            },
          },
          now: now,
        );
      }
      final worker =
          ListeningSyncWorker(
              store: store,
              gateway: _UnavailableMetadata(),
              playbackTraceGateway: trace,
              identity: fixture.identity,
              currentIdentity: () => fixture.identity,
              now: () => now,
            )
            ..registerLiveSegment('missing')
            ..registerLiveSegment('known');
      await worker.flush();
      await trace.first.future.timeout(const Duration(seconds: 2));
      expect(trace.calls.single['segmentId'], 'known');
      expect(
        (await store.entry('kugou:12345', 'missing'))!.state,
        ListeningSyncState.queued,
      );
      worker.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await database.close();
    },
  );

  test(
    'a clock discontinuity retires an old event instead of inventing its age',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database);
      final trace = _Trace();
      final ended = DateTime(2026, 11, 15);
      await store.put(
        owner: 'kugou:12345',
        id: 'monotonic-trace',
        kind: 'playback_trace',
        payload: {
          ..._measurement,
          'segmentId': 'new',
          'endedAtMonotonicMs': PlaybackMonotonicClock.nowMs,
        },
        now: ended,
      );
      final worker = ListeningSyncWorker(
        store: store,
        gateway: fixture.FakeGateway(),
        playbackTraceGateway: trace,
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
        now: () => ended.add(const Duration(days: 1)),
      )..registerLiveSegment('new');
      addTearDown(worker.dispose);
      await worker.flush();
      expect(trace.calls, isEmpty);
      expect(
        (await store.entry('kugou:12345', 'monotonic-trace'))!.state,
        ListeningSyncState.interrupted,
      );
    },
  );

  test(
    'recovered Lite duration remains read-only while a new interval uploads',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database);
      final gateway = fixture.FakeGateway()..confirmGrade = true;
      final now = DateTime(2026, 11, 15);
      final worker = ListeningSyncWorker(
        store: store,
        gateway: gateway,
        playbackTraceGateway: _Trace(),
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
        now: () => now,
      )..registerLiveSegment('new');
      addTearDown(worker.dispose);
      for (final segment in ['previous-process', 'new']) {
        await store.put(
          owner: 'kugou:12345',
          id: 'grade:$segment',
          kind: 'grade',
          payload: {..._measurement, 'segmentId': segment, 'heardMs': 15000},
          now: now,
        );
      }
      // A manual refresh may inspect old rows but cannot submit them.
      await worker.verifyPending();
      expect(gateway.gradeWrites, 0);
      expect(
        (await store.entry('kugou:12345', 'grade:previous-process'))!.state,
        ListeningSyncState.queued,
      );
      await worker.flush();
      expect(gateway.gradePayloads.single['delta'], 15);
      expect(
        (await store.entry('kugou:12345', 'grade:previous-process'))!.state,
        ListeningSyncState.interrupted,
      );
    },
  );

  test(
    'subsecond carry keeps proof and joins the next actual interval',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      final gateway = fixture.FakeGateway()..confirmGrade = true;
      final now = DateTime(2026, 11, 14, 11);
      final worker = ListeningSyncWorker(
        store: store,
        gateway: gateway,
        playbackTraceGateway: _Trace(),
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
        now: () => now,
      );
      for (var index = 0; index < 2; index++) {
        await store.put(
          owner: 'kugou:12345',
          id: 'fraction-$index',
          kind: 'grade',
          payload: {
            ..._measurement,
            'segmentId': 'fraction-$index',
            'heardMs': 15500,
          },
          now: now,
        );
        // Only intervals measured in this process may enter the duration lane.
        worker.registerLiveSegment('fraction-$index');
        await worker.flush();
      }
      expect(gateway.gradePayloads.map((row) => row['delta']), [15, 16]);
      expect(gateway.total, 881);
      worker.dispose();
      await database.close();
    },
  );

  test(
    'unchanged sync totals do not republish on listening checkpoints',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database), clock = fixture.FakeClock();
      final initial = Completer<void>(), changed = Completer<void>();
      var publications = 0;
      final subscription = store.watchSummary('kugou:12345').listen((summary) {
        publications++;
        if (!initial.isCompleted) initial.complete();
        if (summary.queued == 1 && !changed.isCompleted) changed.complete();
      });
      await initial.future;
      for (var index = 0; index < 10; index++) {
        await store.put(
          owner: 'kugou:12345',
          id: 'checkpoint',
          kind: 'segment',
          payload: {'heardMs': index * 5000},
          now: clock.now,
          state: ListeningSyncState.open,
        );
      }
      await store.put(
        owner: 'kugou:12345',
        id: 'real-duration',
        kind: 'grade',
        payload: {..._measurement, 'heardMs': 15500},
        now: clock.now,
      );
      await changed.future.timeout(const Duration(seconds: 2));
      expect(publications, 2);
      await subscription.cancel();
      await database.close();
    },
  );

  test(
    'official history excludes accumulated local fallback play counts',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database), clock = fixture.FakeClock();
      final feed = fixture.FakeFeed(), trace = _Trace();
      await store.put(
        owner: 'kugou:12345',
        id: 'count:${_official.id}',
        kind: 'control',
        payload: const {'count': 40, 'instance': ''},
        now: clock.now,
        state: ListeningSyncState.verified,
      );
      for (var index = 0; index < 20; index++) {
        await database.recordPlayback(
          'kugou:12345',
          _official.copyWith(
            audioOrigin: const AudioOrigin('third-party', 'same'),
          ),
          Duration.zero,
        );
      }
      final coordinator = ListeningSyncCoordinator(
        feed: feed,
        store: store,
        gateway: fixture.FakeGateway(),
        playbackTraceGateway: trace,
        currentIdentity: () => fixture.identity,
        prepareOwner: (_) async {},
        clock: clock,
        monotonicMilliseconds: () => clock.elapsedMicroseconds ~/ 1000,
        observeLifecycle: false,
        automaticTimers: false,
      );
      await coordinator.activate(fixture.identity);
      feed.setTrack(_official);
      feed.setState(true, true);
      clock.elapse(15500);
      feed.setState(false, true);
      await coordinator.settled;
      final histories = await store.entries('kugou:12345', kinds: {'history'});
      expect(histories.single.number('playCount'), 1);
      await coordinator.dispose();
      await feed.close();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      await database.close();
    },
  );

  test(
    'real decoder loading preserves the quality-change completion reason',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final player = DeterministicAudioPlayer();
      final temporary = await Directory.systemTemp.createTemp(
        'mesting248-decoder-',
      );
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(paths, (_) async => temporary.path);
      addTearDown(() async {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(paths, null);
        await temporary.delete(recursive: true);
      });
      final handler = MestingAudioHandler(tracks: [], player: player);
      final clock = fixture.FakeClock(), trace = _Trace();
      final coordinator = ListeningSyncCoordinator(
        feed: HandlerListeningAudioFeed(handler, committedSources: true),
        store: ListeningSyncStore(database),
        gateway: fixture.FakeGateway(),
        playbackTraceGateway: trace,
        currentIdentity: () => fixture.identity,
        prepareOwner: (_) async {},
        clock: clock,
        monotonicMilliseconds: () => clock.elapsedMicroseconds ~/ 1000,
        observeLifecycle: false,
        automaticTimers: false,
      );
      await coordinator.activate(fixture.identity);
      await handler.replaceQueue([
        _official.copyWith(playbackQuality: '128'),
      ], autoplay: true);
      await handler.updateNotificationExtras(
        favorite: true,
        lyricsOverlayVisible: false,
        lyricsOverlayLocked: false,
      );
      await Future<void>.delayed(Duration.zero);
      final loaded = HandlerListeningAudioFeed(handler, committedSources: true);
      expect(loaded.currentState.playing, isTrue);
      expect(loaded.currentState.ready, isTrue);
      expect(officialKugouListeningOrigin(loaded.currentTrack!), isNotNull);
      clock.elapse(15500);
      expect(
        await handler.refreshVerifiedSource(
          (_) async => _official.copyWith(
            audioAsset: 'https://cdn.example.test/official-high.mp3',
            playbackQuality: '320',
          ),
        ),
        isTrue,
      );
      await coordinator.settled;
      await trace.first.future.timeout(const Duration(seconds: 2));
      expect(trace.calls.first['reason'], '切换音质');
      expect(trace.calls.first['heardMs'], 15500);
      await coordinator.dispose();
      await handler.debugDispose();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await database.close();
    },
  );
}
