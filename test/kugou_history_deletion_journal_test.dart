import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/open.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_repository.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_worker.dart';

const _identity = PlatformSession(userId: '12345', token: 'fixture-token');
const _owner = 'kugou:12345';
const _recording = '7654321';
final _track = 'kugou_${'a' * 32}';
final _now = DateTime(2026, 11, 17, 12, 0, 0, 500);

class _HistoryGateway implements ListeningPlatformGateway {
  Completer<String>? resolving;
  final resolved = Completer<void>();
  Completer<void>? uploading;
  final dispatched = Completer<void>();
  final sequence = <String>[];

  @override
  Future<void> prepare(PlatformSession identity) async {}
  @override
  Future<List<OfficialHistoryFact>> history(PlatformSession identity) async =>
      [];
  @override
  Future<String> resolveRecording(
    PlatformSession identity,
    String trackId,
  ) async {
    if (!resolved.isCompleted) resolved.complete();
    return resolving == null ? _recording : resolving!.future;
  }

  @override
  Future<bool> uploadHistory(
    PlatformSession identity,
    String recordingId,
    int time,
    int count,
  ) async {
    sequence.add('upload');
    if (!dispatched.isCompleted) dispatched.complete();
    await uploading?.future;
    sequence.add('upload-finished');
    return true;
  }

  @override
  Future<int?> gradeSeconds(PlatformSession identity) async => null;
  @override
  Future<bool> reportGrade(
    PlatformSession identity,
    int baseline,
    int delta,
  ) async => false;
  @override
  Future<bool> reportEvent(
    PlatformSession identity,
    Map<String, Object?> payload,
  ) async => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    const dll = String.fromEnvironment('SQLITE3_TEST_DLL');
    if (Platform.isWindows && dll.isNotEmpty) {
      open.overrideFor(OperatingSystem.windows, () => DynamicLibrary.open(dll));
    }
  });

  late AppDatabase database;
  late ListeningSyncStore store;
  late _HistoryGateway gateway;
  late ListeningSyncWorker worker;
  void restartWorker() {
    worker = ListeningSyncWorker(
      store: store,
      gateway: gateway,
      identity: _identity,
      currentIdentity: () => _identity,
      now: () => _now,
    );
  }

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    store = ListeningSyncStore(database);
    gateway = _HistoryGateway();
    restartWorker();
  });
  tearDown(() async {
    worker.dispose();
    await database.close();
  });

  Future<void> queue(String id, {String recording = _recording, int? start}) =>
      store.put(
        owner: _owner,
        id: id,
        kind: 'history',
        payload: {
          'trackId': _track,
          'recordingId': recording,
          'playCount': 3,
          'time': (start ?? _now.millisecondsSinceEpoch - 60000) ~/ 1000,
          'startedAtMs': start,
        },
        now: _now,
      );

  test(
    'delete waits for a dispatched upload and suppresses old rows after restart',
    () async {
      gateway.uploading = Completer<void>();
      await queue('history:inflight');
      final draining = worker.flush();
      await gateway.dispatched.future;
      final deleting = store.deleteKugouHistory(
        _owner,
        _recording,
        trackId: _track,
        now: _now,
        delete: () async => gateway.sequence.add('delete'),
      );
      // Wait until the durable intent is visible while the upload is held.
      while (await store.entry(
            _owner,
            'history-delete:recording:$_recording',
          ) ==
          null) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(gateway.sequence, ['upload']);
      gateway.uploading!.complete();
      await Future.wait([draining, deleting]);
      expect(gateway.sequence, ['upload', 'upload-finished', 'delete']);

      worker.dispose();
      store = ListeningSyncStore(database);
      restartWorker();
      await queue('history:late-old');
      await worker.flush();
      expect(
        (await store.entry(_owner, 'history:late-old'))!.state,
        ListeningSyncState.interrupted,
      );
      expect(
        gateway.sequence.where((entry) => entry == 'upload'),
        hasLength(1),
      );
    },
  );

  test(
    'deletion during recording resolution prevents a later dispatch',
    () async {
      gateway.resolving = Completer<String>();
      await queue('history:resolving', recording: '');
      final draining = worker.flush();
      await gateway.resolved.future;
      final deleting = store.deleteKugouHistory(
        _owner,
        _recording,
        trackId: _track,
        now: _now,
        delete: () async => gateway.sequence.add('delete'),
      );
      while ((await store.entry(_owner, 'history:resolving'))!.state !=
          ListeningSyncState.interrupted) {
        await Future<void>.delayed(Duration.zero);
      }
      gateway.resolving!.complete(_recording);
      await Future.wait([draining, deleting]);
      expect(gateway.sequence, ['delete']);
      expect(
        (await store.entry(_owner, 'history:resolving'))!.state,
        ListeningSyncState.interrupted,
      );
    },
  );

  test(
    'same-second new playback and other account or recording retain history',
    () async {
      await store.deleteKugouHistory(
        _owner,
        _recording,
        trackId: _track,
        now: _now,
        delete: () async {},
      );
      await queue('history:new-play', start: _now.millisecondsSinceEpoch + 50);
      await worker.flush();
      expect(gateway.sequence, ['upload', 'upload-finished']);
      await store.put(
        owner: 'kugou:67890',
        id: 'history:other',
        kind: 'history',
        payload: {'trackId': _track, 'recordingId': _recording, 'time': 1},
        now: _now,
      );
      final other = (await store.entry('kugou:67890', 'history:other'))!;
      expect(await store.claimHistory(other, _now), isTrue);
      // Different album recordings may share an audio hash. A known mix ID
      // takes precedence over that fallback identity when matching deletion.
      await queue('history:other-recording', recording: '7654322', start: 1);
      final otherRecording = (await store.entry(
        _owner,
        'history:other-recording',
      ))!;
      expect(await store.claimHistory(otherRecording, _now), isTrue);
    },
  );

  test('an uncertain remote delete retains the saved user intent', () async {
    await queue('history:old');
    await expectLater(
      store.deleteKugouHistory(
        _owner,
        _recording,
        trackId: _track,
        now: _now,
        delete: () async => throw const FormatException('fixture uncertainty'),
      ),
      throwsFormatException,
    );
    await worker.flush();
    expect(gateway.sequence, isEmpty);
    expect(
      (await store.entry(_owner, 'history:old'))!.state,
      ListeningSyncState.interrupted,
    );
  });
}
