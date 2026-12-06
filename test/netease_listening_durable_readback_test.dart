import 'dart:async';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/netease/diagnostics/netease_footprint_observations.dart';
import 'package:mesting_music/features/music_platform/netease/diagnostics/netease_listening_audit.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/listening_footprint_models.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/listening_footprint_reader.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/official_footprint.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_reporter.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_recent_readback.dart';

import 'netease_v112_listening_test.dart' show officialOrigin, session, song;
import 'netease_v114_workflows_test.dart' show eapiBody;
import 'release_107_listening_sync_test.dart' show FakeClock, FakeFeed;
import 'release_145_footprint_test.dart'
    show Footprint145Fixture, footprint145Now;

const _owner = 'netease:7';

Future<void> _putStart(
  ListeningSyncStore store,
  String id,
  DateTime start, {
  String owner = _owner,
}) => store.put(
  owner: owner,
  id: id,
  kind: 'netease-startplay',
  payload: {
    'id': '17',
    'startlogtime': start.millisecondsSinceEpoch ~/ 1000,
    'startedAtMs': start.millisecondsSinceEpoch,
    'protocolVersion': 2,
    'audioOrigin': officialOrigin.toJson(),
  },
  now: start,
  state: ListeningSyncState.accepted,
);

Map<String, Object> _cloudPlay(DateTime when) => {
  'playTime': when.millisecondsSinceEpoch,
  'data': {'id': 17},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a pending diagnostic write does not hold back the official report',
    () async {
      final finishCapture = Completer<void>();
      final captured = Completer<OfficialListeningReport>();
      final reader = ListeningFootprintReader(
        Footprint145Fixture(),
        current: () => true,
        now: () => footprint145Now,
        onOfficialReport: (_, report, _) async {
          captured.complete(report);
          await finishCapture.future;
        },
      );
      addTearDown(reader.dispose);
      try {
        await reader.loadSelected().timeout(const Duration(seconds: 2));
        expect(reader.report.value, same(await captured.future));
        expect(reader.report.loading, isFalse);
      } finally {
        finishCapture.complete();
      }
    },
  );

  test(
    'persists the closed duration while its start request is blocked',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ListeningSyncStore(db);
      final feed = FakeFeed();
      addTearDown(feed.close);
      final clock = FakeClock();
      final startedAt = clock.now;
      final entered = Completer<void>();
      final blocked = Completer<http.Response>();
      final logs = <Map>[];
      final api = NeteaseApi(
        MockClient((request) async {
          logs.add(
            (jsonDecode(eapiBody(request)['logs'] as String) as List).single
                as Map,
          );
          if (logs.length == 1) {
            entered.complete();
            return blocked.future;
          }
          return http.Response('{"code":200}', 200);
        }),
      )..configure(session);
      final reporter = NeteaseListeningReporter(
        feed: feed,
        music: NeteaseMusicRepository(api),
        store: store,
        clock: clock,
        current: () => true,
        observeLifecycle: false,
        automaticTimers: false,
      );
      addTearDown(reporter.dispose);

      try {
        feed.setTrack(song);
        feed.setState(true, true);
        await entered.future.timeout(const Duration(seconds: 2));
        clock.elapse(31000);
        feed.setTrack(null);
        final rows = await store
            .watch(_owner)
            .firstWhere(
              (rows) => rows.any(
                (row) =>
                    row.kind == 'netease-scrobble' &&
                    row.state == ListeningSyncState.queued,
              ),
            )
            .timeout(const Duration(seconds: 2));
        expect(
          rows.firstWhere((row) => row.kind == 'netease-startplay').state,
          ListeningSyncState.dispatched,
        );
        final end = rows.singleWhere((row) => row.kind == 'netease-scrobble');
        expect(end.number('heardMs'), 31000);
        expect(end.number('closedAtMs'), clock.now.millisecondsSinceEpoch);
        expect(logs, hasLength(1));
      } finally {
        blocked.complete(http.Response('{"code":200}', 200));
        await reporter.settle();
      }

      final rows = await store.entries(_owner);
      expect(
        rows.map((row) => row.state),
        everyElement(ListeningSyncState.accepted),
      );
      expect(
        rows.map((row) => row.number('reportBusinessCode')),
        everyElement(200),
      );
      expect(logs.map((log) => log['action']), ['startplay', 'play']);
      expect(
        logs.map((log) => log['json']['startlogtime']),
        everyElement(startedAt.millisecondsSinceEpoch ~/ 1000),
      );
    },
  );

  test(
    'matches only the playback near the cloud timestamp and records later reads',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ListeningSyncStore(db), clock = FakeClock();
      final original = clock.now, day = footprintDay(original);
      await _putStart(
        store,
        'older-play',
        original.subtract(const Duration(hours: 3)),
      );
      await _putStart(store, 'actual-play', original);
      await _putStart(store, 'other-account', original, owner: 'netease:8');
      var responseSongs = [_cloudPlay(original), _cloudPlay(original)];
      final api = NeteaseApi(
        MockClient((request) async {
          expect(request.url.path, endsWith('/play-record/song/list'));
          return http.Response(
            jsonEncode({
              'code': 200,
              'data': {'list': responseSongs},
            }),
            200,
          );
        }),
      )..configure(session);
      NeteaseRecentReadback reader() => NeteaseRecentReadback(
        music: NeteaseMusicRepository(api),
        store: store,
        owner: _owner,
        clock: clock,
        current: () => true,
      );

      await reader().observe();
      expect(
        (await store.entry(_owner, 'older-play'))!.payload['cloudConfirmed'],
        isNull,
      );
      expect(
        (await store.entry(
          'netease:8',
          'other-account',
        ))!.payload['cloudConfirmed'],
        isNull,
      );
      expect(
        (await store.entry(_owner, 'actual-play'))!.number('recentPlayTimeMs'),
        original.millisecondsSinceEpoch,
      );

      // The match survives recreation of the reader and reserves the same cloud
      // row even when another local start is later loaded near its timestamp.
      await _putStart(
        store,
        'nearby-replay',
        original.add(const Duration(seconds: 5)),
      );
      clock.elapse(const Duration(days: 1).inMilliseconds);
      final nextDay = footprintDay(clock.now);
      await reader().observe();
      expect(
        (await store.entry(_owner, 'nearby-replay'))!.payload['cloudConfirmed'],
        isNull,
      );
      clock.elapse(const Duration(days: 1).inMilliseconds);
      final secondDay = footprintDay(clock.now);
      responseSongs = [];
      await reader().observe();
      final actual = (await store.entry(_owner, 'actual-play'))!;
      expect(actual.state, ListeningSyncState.accepted);
      expect(actual.payload['recentReadbackDays'], {
        day: true,
        nextDay: true,
        secondDay: false,
      });
    },
  );

  test(
    'overlapping start windows stay unconfirmed when a cloud row is ambiguous',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ListeningSyncStore(db), clock = FakeClock();
      final original = clock.now;
      await _putStart(
        store,
        'first',
        original.subtract(const Duration(seconds: 2)),
      );
      await _putStart(store, 'second', original);
      final api = NeteaseApi(
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'code': 200,
              'data': {
                'list': [_cloudPlay(original)],
              },
            }),
            200,
          ),
        ),
      )..configure(session);
      await NeteaseRecentReadback(
        music: NeteaseMusicRepository(api),
        store: store,
        owner: _owner,
        clock: clock,
        current: () => true,
      ).observe();
      final rows = await store.entries(_owner);
      expect(rows.map((row) => row.number('recentPlayTimeMs')), [0, 0]);
    },
  );

  test(
    'audit joins the event pair and distinguishes omitted and zero official days',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ListeningSyncStore(db);
      final start = DateTime.utc(2026, 11, 17, 15, 59, 50);
      final end = start.add(const Duration(seconds: 45));
      final playDay = footprintDay(start), nextDay = footprintDay(end);
      final period = FootprintPeriod.containing(start, FootprintScale.week);
      final event =
          'netease-play:${start.microsecondsSinceEpoch}:17:0000000001';
      final basePayload = {
        'id': '17',
        'startlogtime': start.millisecondsSinceEpoch ~/ 1000,
      };
      await store.put(
        owner: _owner,
        id: '$event:start',
        kind: 'netease-startplay',
        payload: {
          ...basePayload,
          'recentPlayTimeMs': start.millisecondsSinceEpoch,
          'recentReadbackDays': {
            playDay: true,
            nextDay: false,
            'private': true,
          },
        },
        now: start,
        state: ListeningSyncState.accepted,
      );
      await store.put(
        owner: _owner,
        id: event,
        kind: 'netease-scrobble',
        payload: {
          ...basePayload,
          'heardMs': 45000,
          'time': 45,
          'realtime': 45,
          'measuredAtMs': end.millisecondsSinceEpoch,
          'closedAtMs': end.millisecondsSinceEpoch,
          'dispatchedAtMs': end.millisecondsSinceEpoch,
          'outcomeAtMs': end.millisecondsSinceEpoch,
          'reportBusinessCode': 200,
          'reportTransport': 'weblog',
          'title': 'private-title',
        },
        now: end,
        state: ListeningSyncState.accepted,
      );

      Future<void> observe(DateTime at, int? seconds) =>
          recordNeteaseFootprintObservation(
            store: store,
            owner: _owner,
            selected: period,
            readAt: at,
            current: () => true,
            report: OfficialListeningReport(
              period: OfficialListenPeriod(
                start: period.start,
                end: period.end,
                seconds: seconds ?? 0,
                days: {playDay: ?seconds},
              ),
              days: {
                if (seconds != null)
                  playDay: OfficialFootprintDay(
                    day: playDay,
                    songSeconds: seconds,
                    podcastSeconds: 0,
                    audiobookSeconds: 0,
                  ),
              },
              isRealtime: true,
            ),
          );
      await observe(start, 1800);
      await observe(start.add(const Duration(seconds: 1)), 1860);
      await observe(end, null);
      final last = end.add(const Duration(days: 1));
      await observe(last, 0);
      final report = NeteaseListeningAudit.build(
        owner: _owner,
        month: '2026-11',
        days: [],
        entries: await store.entries(_owner),
        now: last,
      );
      final entries = (report.data['entries'] as List).cast<Map>();
      expect(entries.map((row) => row['playGroup']), ['play-1', 'play-1']);
      expect(entries.first['recentReadbacks'], {
        playDay: 'seen',
        nextDay: 'notInRecentResponse',
      });
      expect(entries.last['closedDay'], nextDay);
      expect(entries.last['outcomeDay'], nextDay);
      expect(entries.last['businessCode'], 200);
      final days = (report.data['officialDayObservations'] as List)
          .cast<Map>()
          .where((row) => row['day'] == playDay)
          .toList();
      expect(days.map((row) => row['firstSongSeconds']), [1800, null, 0]);
      expect(days.map((row) => row['lastSongSeconds']), [1860, null, 0]);
      expect(report.json, isNot(contains(event)));
      expect(report.json, isNot(contains('private')));
      expect(report.json, isNot(contains('${start.millisecondsSinceEpoch}')));
    },
  );
}
