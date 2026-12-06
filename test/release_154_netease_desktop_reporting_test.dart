import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_reporter.dart';
import 'package:mesting_music/features/music_platform/netease/netease_listening_source.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_native_log.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_log.dart';
import 'package:mesting_music/features/music_platform/netease/netease_recent_readback.dart';

import 'netease_v112_listening_test.dart' show officialOrigin, session, song;
import 'release_107_listening_sync_test.dart' show FakeClock, FakeFeed;

const _owner = 'netease:7';

class _DesktopClient extends http.BaseClient {
  _DesktopClient({this.missingReceiptAt});

  final int? missingReceiptAt;
  final names = <String>[];
  final sequences = <int>[];
  final urls = <Uri>[];
  DateTime? recentStart;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    urls.add(request.url);
    final bytes = await request.finalize().toBytes();
    if (request.url.path.endsWith('/play-record/song/list')) {
      return response({
        'code': 200,
        'data': {
          'list': [
            if (recentStart case final date?)
              {
                'playTime': date.millisecondsSinceEpoch,
                'data': {'id': 17},
              },
          ],
        },
      });
    }
    if (request.url.path.endsWith('/feedback/weblog')) {
      return response({'code': 200});
    }
    expect(request.method, 'POST');
    expect(
      request.url.toString(),
      'https://clientlog3.music.163.com/api/clientlog/encrypt/upload?multiupload=true',
    );
    expect(request.followRedirects, isFalse);
    expect(request.headers['cookie'], contains('os=pc'));
    expect(request.headers['cookie'], contains('deviceId=${session.deviceId}'));
    final prefix = utf8.decode(bytes.take(256).toList(), allowMalformed: true);
    names.add(RegExp(r'filename="(op_\d+_0_\d+)"').firstMatch(prefix)![1]!);
    final start = prefix.indexOf('\r\n\r\n') + 4;
    final file = Uint8List.sublistView(bytes, start);
    expect(ascii.decode(file.take(4).toList()), 'NCBL');
    final header = ByteData.sublistView(file);
    expect(header.getUint32(4, Endian.little), 3);
    sequences.add(header.getUint32(58, Endian.little));
    final uuid = Uint8List.sublistView(file, 10, 26);
    final infoEnd = header.getUint16(8, Endian.little);
    final metadata = NeteaseNativeLog.chacha(
      Uint8List.sublistView(file, 74, infoEnd),
      Uint8List.sublistView(file, 26, 58),
      Uint8List.sublistView(uuid, 0, 12),
      ByteData.sublistView(uuid).getUint32(12, Endian.little) >> 2,
    );
    final auth = jsonDecode(utf8.decode(metadata)) as Map;
    expect(auth['MUSIC_U'], session.cookies['MUSIC_U']);
    expect(auth['deviceId'], session.deviceId);
    expect(auth['os'], 'pc');
    return response({
      'code': 200,
      'data': {
        'successfiles': [
          names.length == missingReceiptAt ? 'other' : names.last,
        ],
      },
    });
  }

  http.StreamedResponse response(Map<String, Object?> data) =>
      http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(data))), 200);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('desktop events preserve both measured clocks and the playback day', () {
    final startedAt = DateTime.parse('2026-11-19T23:58:00+08:00');
    final endedAt = startedAt.add(const Duration(seconds: 40));
    final log = neteaseDesktopPlaybackLog(
      id: '17',
      started: false,
      mediaSeconds: 80,
      realSeconds: 40,
      durationSeconds: 240,
      startedAt: startedAt,
      sourceId: '0',
      downloaded: false,
      endReason: 'playend',
    );
    expect(log['action'], '_pld');
    expect(
      log['json'],
      containsPair('startlogtime', startedAt.millisecondsSinceEpoch ~/ 1000),
    );
    expect(log['json'], containsPair('time', 80));
    expect(log['json'], containsPair('realtime', 40));
    expect(log['json'], containsPair('resource_time', 240));
    expect(log['json'], containsPair('end', 'playend'));
    final line =
        '${endedAt.millisecondsSinceEpoch ~/ 1000}\u0001_pld\u0001'
        '${jsonEncode(log['json'])}';
    final key = Uint8List.fromList(List.filled(32, 1));
    final file = NeteaseNativeLog.encode(
      line: line,
      userInfo: '{}',
      sequence: 0,
      uuid: Uint8List(16),
      secret: key,
      completeFrame: true,
    );
    final frameStart =
        ByteData.sublistView(file).getUint16(8, Endian.little) + 6;
    final frame = NeteaseNativeLog.chacha(
      Uint8List.sublistView(file, frameStart),
      key,
      Uint8List(12),
      0,
    );
    expect(frame[6] & 1, 1);
    expect(utf8.decode(frame.sublist(9)), line);
  });

  for (final missingReceiptAt in [null, 1, 2]) {
    test(
      'journal delivers each desktop file once with missing receipt ${missingReceiptAt ?? "none"}',
      () async {
        final db = AppDatabase(NativeDatabase.memory());
        addTearDown(db.close);
        final store = ListeningSyncStore(db);
        final feed = FakeFeed(), clock = FakeClock()..elapse(86385000);
        addTearDown(feed.close);
        final client = _DesktopClient(missingReceiptAt: missingReceiptAt);
        final api = NeteaseApi(client)..configure(session);
        final music = NeteaseMusicRepository(api, desktopLogEnabled: true);
        final reporter = NeteaseListeningReporter(
          feed: feed,
          music: music,
          store: store,
          clock: clock,
          current: () => true,
          observeLifecycle: false,
          automaticTimers: false,
        );
        addTearDown(reporter.dispose);
        final startTime = clock.now;
        feed.setTrack(song);
        feed.setState(true, true, speed: 2);
        await reporter.settle();
        clock.elapse(42000);
        feed.setTrack(null);
        await reporter.settle();
        final rows = await store.entries(_owner, kinds: neteaseListeningKinds);
        final start = rows.singleWhere(
          (row) => row.kind == neteaseDesktopStartKind,
        );
        final end = rows.singleWhere(
          (row) => row.kind == neteaseDesktopDurationKind,
        );
        expect(
          start.state,
          missingReceiptAt == 1
              ? ListeningSyncState.unknown
              : ListeningSyncState.accepted,
        );
        expect(end.state, switch (missingReceiptAt) {
          1 => ListeningSyncState.interrupted,
          2 => ListeningSyncState.unknown,
          _ => ListeningSyncState.accepted,
        });
        expect(
          start.number('eventlogtime'),
          startTime.millisecondsSinceEpoch ~/ 1000,
        );
        expect(
          end.number('eventlogtime'),
          clock.now.millisecondsSinceEpoch ~/ 1000,
        );
        expect(end.number('startlogtime'), start.number('eventlogtime'));
        expect(end.number('time'), 84);
        expect(end.number('realtime'), 42);
        expect(end.text('endReason'), 'interrupt');
        expect(start.text('reportTransport'), neteaseDesktopLogTransport);
        expect(end.text('reportTransport'), neteaseDesktopLogTransport);
        expect(client.sequences, [0, if (missingReceiptAt != 1) 1]);
        expect(api.cookies, session.cookies);
        await reporter.recoverPending();
        expect(client.names, hasLength(missingReceiptAt == 1 ? 1 : 2));

        if (missingReceiptAt == null) {
          client.recentStart = startTime;
          await NeteaseRecentReadback(
            music: music,
            store: store,
            owner: _owner,
            clock: clock,
            current: () => true,
          ).observe();
          final observed = (await store.entry(_owner, start.id))!;
          expect(
            observed.number('recentPlayTimeMs'),
            startTime.millisecondsSinceEpoch,
          );
          expect(observed.state, ListeningSyncState.accepted);
        }
      },
    );
  }

  test(
    'old queued events retain weblog and a disabled build holds desktop events',
    () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final store = ListeningSyncStore(db);
      final feed = FakeFeed(), clock = FakeClock();
      addTearDown(feed.close);
      final client = _DesktopClient();
      final api = NeteaseApi(client)..configure(session);
      for (final (kind, version) in [
        (neteaseDurationKind, 2),
        (neteaseDesktopStartKind, neteaseDesktopLogVersion),
      ]) {
        await store.put(
          owner: _owner,
          id: kind,
          kind: kind,
          now: clock.now,
          payload: {
            'id': '17',
            'time': 30,
            'realtime': 30,
            'protocolVersion': version,
            'audioOrigin': officialOrigin.toJson(),
          },
        );
      }
      final reporter = NeteaseListeningReporter(
        feed: feed,
        music: NeteaseMusicRepository(api, desktopLogEnabled: false),
        store: store,
        clock: clock,
        current: () => true,
        observeLifecycle: false,
        automaticTimers: false,
      );
      addTearDown(reporter.dispose);
      await reporter.settle();
      expect(client.urls.single.path, endsWith('/feedback/weblog'));
      expect(
        (await store.entry(_owner, neteaseDesktopStartKind))!.state,
        ListeningSyncState.queued,
      );
      expect(
        (await store.entry(_owner, neteaseDurationKind))!.state,
        ListeningSyncState.accepted,
      );
    },
  );
}
