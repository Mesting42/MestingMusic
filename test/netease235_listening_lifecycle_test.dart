import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_coordinator.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_reporter.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';

import 'netease_v112_listening_test.dart' show session, song;
import 'netease_v114_workflows_test.dart' show eapiBody;
import 'release_107_listening_sync_test.dart' show FakeClock, FakeFeed;

/// Exercise the durable reporter and decrypted transport together. No live
/// platform, audio decoder or real account participates in these fixtures.
class _Fixture {
  final database = AppDatabase(NativeDatabase.memory());
  final feed = FakeFeed();
  final clock = FakeClock();
  final logs = <Map<String, dynamic>>[];
  late final store = ListeningSyncStore(database);
  late final api = NeteaseApi(
    MockClient((request) async {
      if (request.url.path.endsWith('/feedback/weblog')) {
        expect(request.url.host, 'clientlog.music.163.com');
        final decoded = jsonDecode(eapiBody(request)['logs'] as String) as List;
        logs.addAll(
          decoded.map((row) => Map<String, dynamic>.from(row as Map)),
        );
      }
      return http.Response('{"code":200,"data":{"list":[]}}', 200);
    }),
  )..configure(session);
  NeteaseListeningReporter? reporter;
  bool current = true;

  List<Map<String, dynamic>> get starts =>
      logs.where((row) => row['action'] == 'startplay').toList();
  List<Map<String, dynamic>> get durations => logs
      .where((row) => row['action'] == 'play')
      .map((row) => Map<String, dynamic>.from(row['json'] as Map))
      .toList();

  Future<void> start({bool playing = true}) async {
    feed.setTrack(song);
    feed.setState(playing, true);
    reporter = NeteaseListeningReporter(
      feed: feed,
      music: NeteaseMusicRepository(api),
      store: store,
      current: () => current,
      clock: clock,
      observeLifecycle: false,
      automaticTimers: false,
    );
    await reporter!.settle();
  }

  void complete() {
    feed.state = const ListeningPlaybackSnapshot(
      playing: false,
      ready: false,
      completed: true,
    );
    feed.stateEvents.add(feed.state);
  }

  Future<void> close() async {
    reporter?.dispose();
    await reporter?.settle();
    await feed.close();
    await database.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final boundary in ['track-change', 'dispose']) {
    test('$boundary sends measured interruption rather than playend', () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.clock.elapse(11000);
      if (boundary == 'dispose') {
        f.reporter!.dispose();
      } else {
        f.feed.setTrack(null);
      }
      await f.reporter!.settle();
      expect(f.durations, hasLength(1));
      expect(f.durations.single['end'], 'interrupt');
      expect(f.durations.single['realtime'], 11);
      final rows = await f.store.entries('netease:7');
      expect(
        rows.singleWhere((r) => r.kind == 'netease-scrobble').text('endReason'),
        'interrupt',
      );
    });
  }

  test(
    'natural completion sends playend once despite repeated snapshots',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.clock.elapse(12000);
      f.complete();
      f.complete();
      await f.reporter!.settle();
      expect(f.starts, hasLength(1));
      expect(f.durations, hasLength(1));
      expect(f.durations.single['end'], 'playend');
      expect(f.durations.single['realtime'], 12);
    },
  );

  for (final metadata in [false, true]) {
    test(
      'same-song restart opens one new instance; metadata=$metadata',
      () async {
        final f = _Fixture();
        addTearDown(f.close);
        await f.start();
        f.clock.elapse(12000);
        f.complete();
        await f.reporter!.settle();
        f.clock.elapse(60000);
        if (metadata) f.feed.setTrack(song);
        f.feed.setState(false, true);
        f.clock.elapse(9000);
        expect(f.starts, hasLength(1));
        final restartedAt = f.clock.now;
        f.feed.setState(true, true);
        f.feed.setState(true, true);
        f.feed.setTrack(song);
        f.clock.elapse(7000);
        f.complete();
        await f.reporter!.settle();
        expect(f.starts, hasLength(2));
        expect(f.durations.map((d) => d['realtime']), [12, 7]);
        expect(f.durations.map((d) => d['end']), ['playend', 'playend']);
        expect(
          f.durations.last['startlogtime'],
          restartedAt.millisecondsSinceEpoch ~/ 1000,
        );
        expect(f.durations.last['time'], 7);
      },
    );
  }

  test(
    'restart readiness during seek waits for seek end and excludes the wait',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.clock.elapse(4000);
      f.complete();
      await f.reporter!.settle();
      f.feed.seek(true);
      f.feed.setState(true, true);
      f.clock.elapse(9000);
      await f.reporter!.settle();
      expect(f.starts, hasLength(1));
      f.feed.seek(false);
      f.clock.elapse(6000);
      f.complete();
      await f.reporter!.settle();
      expect(f.starts, hasLength(2));
      expect(f.durations.map((d) => d['realtime']), [4, 6]);
    },
  );

  test('account retirement cannot restart the completed song', () async {
    final f = _Fixture();
    addTearDown(f.close);
    await f.start();
    f.clock.elapse(4000);
    f.complete();
    await f.reporter!.settle();
    f.current = false;
    f.feed.setState(true, true);
    f.clock.elapse(9000);
    f.complete();
    await f.reporter!.settle();
    expect(f.starts, hasLength(1));
    expect(f.durations, hasLength(1));
  });

  test(
    'native repeat boundary and repeated state events do not double-open',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.clock.elapse(5000);
      f.feed.repeats.add(null);
      f.feed.setState(true, true);
      f.feed.setTrack(song);
      f.clock.elapse(6000);
      f.complete();
      await f.reporter!.settle();
      expect(f.starts, hasLength(2));
      expect(f.durations.map((d) => d['realtime']), [5, 6]);
    },
  );

  test(
    'recovering an unclosed new event keeps its interruption reason',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      await f.start();
      f.clock.elapse(6000);
      f.reporter!.checkpoint();
      await f.reporter!.settle();
      final open = (await f.store.entries(
        'netease:7',
      )).singleWhere((r) => r.kind == 'netease-scrobble');
      expect(open.state, ListeningSyncState.open);
      expect(open.text('endReason'), 'interrupt');
      // Simulate the next process reading only a saved checkpoint. The current
      // reporter is retired before its dispose, so it cannot send its tail.
      f.current = false;
      f.reporter!.dispose();
      await f.reporter!.settle();
      f.reporter = null;
      f.feed.setTrack(null);
      f.current = true;
      f.reporter = NeteaseListeningReporter(
        feed: f.feed,
        music: NeteaseMusicRepository(f.api),
        store: f.store,
        current: () => f.current,
        clock: f.clock,
        observeLifecycle: false,
        automaticTimers: false,
      );
      await f.reporter!.settle();
      expect(f.durations.single['end'], 'interrupt');
    },
  );

  test(
    'legacy rows without source proof stay intact through recovery and readback',
    () async {
      final f = _Fixture();
      addTearDown(f.close);
      final original = DateTime(2026, 11, 9);
      for (final state in [
        ListeningSyncState.open,
        ListeningSyncState.queued,
        ListeningSyncState.accepted,
        ListeningSyncState.unknown,
      ]) {
        await f.store.put(
          owner: 'netease:7',
          id: 'old-${state.name}',
          kind: state == ListeningSyncState.accepted
              ? 'netease-startplay'
              : 'netease-scrobble',
          payload: {
            'id': '17',
            'protocolVersion': 2,
            'time': 9,
            'heardMs': 9000,
          },
          now: original,
          state: state,
        );
      }
      await f.start(playing: false);
      await f.reporter!.recoverPending();
      f.reporter!.checkpoint();
      await f.reporter!.settle();
      expect(f.logs, isEmpty);
      for (final state in [
        ListeningSyncState.open,
        ListeningSyncState.queued,
        ListeningSyncState.accepted,
        ListeningSyncState.unknown,
      ]) {
        final row = (await f.store.entry('netease:7', 'old-${state.name}'))!;
        expect(row.state, state);
        expect(row.updatedAt, original);
        expect(row.payload, {
          'id': '17',
          'protocolVersion': 2,
          'time': 9,
          'heardMs': 9000,
        });
      }
    },
  );
}
