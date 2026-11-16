import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/open.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/core/network/music_network_diagnostics.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_main_bi_protocol.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_main_bi_repository.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_playback_trace.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_repository.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_worker.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'release_107_listening_sync_test.dart' as fixture;

const _identity = PlatformSession(
  userId: '12345',
  token: 'concept-fixture',
  kugouStandardToken: 'standard-fixture',
);
const _uuid = '1234567890abcdef1234567890abcdef';
const _nonce = '0123456789abcdef0123456789abcdef';
const _installation = 'd55d5d33-1e6b-4023-a2ee-123456789abc';
const _hash = '0123456789abcdef0123456789abcdef';
const _origin = AudioOrigin(
  AudioOrigin.kugou,
  'kugou_$_hash',
  mediaHash: _hash,
  albumRecordingId: '7654321',
);
// PyCryptodome AES-256-CBC + PKCS7 fixture, independently encoded from JSON.
const _genData =
    'v8xYYo+ZfpUzLfAmw3xQBl0lW8xKOLk9NqTwORjPwxLrSITfRMf/pDPgAVC3o2Yb'
    'AIv9E6HRX8nfEAzT2Y0KRDlPBfb6gYBCwNjLfpy+DxMRHUARoY1iBZr8cLU/vt6pF'
    'q3uNYvtwlEPrmD7H/lHzw==';
const _key = KugouMainBiKey(
  uuid: _uuid,
  nonce: _nonce,
  serverString: 'server-fixture',
  cookie: 'cookie-fixture',
  clientTimeSeconds: 1794614400,
  serverTimeSeconds: 1794614401,
);
final _now = DateTime.utc(2026, 11, 14);
final _measurement = <String, Object?>{
  'traceProtocol': kugouPlaybackTraceProtocol,
  'trackId': 'kugou_$_hash',
  'segmentId': 'fresh',
  'hash': _hash,
  'audioOrigin': _origin.toJson(),
  'recordingId': '7654321',
  'heardMs': 15500,
  'endedAtMs': _now.millisecondsSinceEpoch,
  'title': 'fixture',
  'reason': '切换音质',
};

KugouMainBiPlaybackRepository _repository(
  http.Client client, {
  PlatformSession? Function()? current,
  Future<String?> Function(String)? readDevice,
  Future<void> Function(String, String)? saveDevice,
  DateTime Function()? wallClock,
  int Function()? monotonic,
}) => KugouMainBiPlaybackRepository(
  client: client,
  currentIdentity: current ?? () => _identity,
  device: () async => {'uuid': _uuid, 'mid': 'actual-fixture-mid'},
  installationId: () async => _installation,
  deviceInfo: () async =>
      const ListeningDeviceInfo('fixture-model', '16', 1080, 2400),
  clock: wallClock ?? () => _now,
  monotonicMilliseconds: monotonic ?? () => 0,
  nonceGenerator: () => _nonce,
  readDeviceId: readDevice ?? (_) async => null,
  saveDeviceId: saveDevice ?? (_, _) async {},
);

http.Response _json(Object data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

String _actionLine(Uint8List frame) {
  var offset = ByteData.sublistView(frame).getUint16(0, Endian.big) + 2 + 8;
  int varint() {
    var result = 0, shift = 0;
    while (true) {
      final value = frame[offset++];
      result |= (value & 127) << shift;
      if (value < 128) return result;
      shift += 7;
    }
  }

  expect(frame[offset++], 10);
  varint();
  expect(frame[offset++], 10);
  final length = varint();
  return utf8.decode(
    ZLibDecoder().convert(frame.sublist(offset, offset + length)),
  );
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
    'prepare refreshes after clock discontinuity and retains normally advancing sessions',
    () async {
      var wall = _now, monotonic = 5000, handshakes = 0;
      final client = MockClient((request) async {
        expect(request.url.path, '/v2/gen');
        handshakes++;
        return _json({'status': 1, 'data': _genData});
      });
      final repository = _repository(
        client,
        readDevice: (_) async => '7000001',
        wallClock: () => wall,
        monotonic: () => monotonic,
      );
      await repository.prepare(_identity);
      wall = _now.add(const Duration(seconds: 2));
      monotonic = 7000;
      await repository.prepare(_identity);
      expect(handshakes, 1);
      // One wall-clock hour passed while the monotonic clock advanced 2 sec.
      wall = _now.add(const Duration(hours: 1));
      monotonic = 7000;
      await repository.prepare(_identity);
      expect(handshakes, 2);
      // Successful renegotiation establishes a new pair of receive baselines.
      wall = _now.add(const Duration(hours: 1, seconds: 3));
      monotonic = 10000;
      await repository.prepare(_identity);
      expect(handshakes, 2);
      client.close();
    },
  );

  test(
    'prepare discards the cached key when the monotonic clock moves backward',
    () async {
      var monotonic = 5000, handshakes = 0;
      final client = MockClient((request) async {
        expect(request.url.path, '/v2/gen');
        handshakes++;
        return _json({'status': 1, 'data': _genData});
      });
      final repository = _repository(
        client,
        readDevice: (_) async => '7000001',
        monotonic: () => monotonic,
      );
      await repository.prepare(_identity);
      monotonic = 4999;
      await repository.prepare(_identity);
      expect(handshakes, 2);
      client.close();
    },
  );

  test(
    'fresh gen clock drives short token and event age despite phone clock changes',
    () async {
      const identity = PlatformSession(
        userId: '12345',
        token: 'concept-fixture',
        kugouStandardToken: 'standard-fixture',
        kugouBiCredential: KugouBiCredential(
          longToken: '000102030405060708090A0b0C0d0e0f',
          totpKey: 'JBSWY3DPEHPK3PXP',
          serverTimestamp: 1794720030,
        ),
      );
      var wall = _now, monotonic = 5000;
      final client = MockClient((request) async {
        if (request.url.path == '/v2/gen') {
          return _json({'status': 1, 'data': _genData});
        }
        expect(request.url.queryParameters['_t'], '1794614404');
        final frame = KugouMainBiProtocol.decryptPost(
          Uint8List.fromList(request.bodyBytes),
          _key,
        );
        final length = frame[35];
        // Expected token is another original-ARM64 synthetic vector.
        expect(
          utf8.decode(frame.sublist(36, 36 + length)),
          '2000HBL04Yxj5097eGp0DgKoZ0MHcpj30nMI5',
        );
        final action = _actionLine(frame);
        final eventDate = DateTime.fromMillisecondsSinceEpoch(
          1794614402000,
        ).toIso8601String().replaceFirst('T', ' ').substring(0, 23);
        expect(action, contains('client_event_time=$eventDate'));
        expect(action, contains('ivar2=15500'));
        return _json({'status': 1});
      });
      final repository = _repository(
        client,
        current: () => identity,
        readDevice: (_) async => '7000001',
        wallClock: () => wall,
        monotonic: () => monotonic,
      );
      await repository.prepare(identity);
      wall = _now.subtract(const Duration(days: 300));
      monotonic = 8000;
      expect(
        await repository.report(identity, {
          ..._measurement,
          'endedAtMonotonicMs': 6000,
        }),
        isTrue,
      );
      wall = _now.add(const Duration(days: 300));
      expect(
        await repository.report(identity, {
          ..._measurement,
          'endedAtMonotonicMs': 6000,
        }),
        isTrue,
      );
      client.close();
    },
  );

  test('BI rejects a future monotonic event without sending it', () async {
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return _json({'status': 1, 'data': _genData});
    });
    final repository = _repository(client, readDevice: (_) async => '7000001');
    await repository.prepare(_identity);
    await expectLater(
      repository.report(_identity, {..._measurement, 'endedAtMonotonicMs': 1}),
      throwsStateError,
    );
    expect(requests, 1);
    client.close();
  });

  test(
    'device receipt rejection is categorized without copying response material',
    () async {
      final first = MusicNetworkDiagnostics.shared.rows.length;
      final client = MockClient(
        (_) async => _json({
          'status': 0,
          'error_code': 20018,
          'data': {'token': 'do-not-export-response-material'},
        }),
      );
      await expectLater(
        _repository(client).prepare(_identity),
        throwsStateError,
      );
      final rows = MusicNetworkDiagnostics.shared.rows.skip(first).toList();
      expect(
        rows,
        contains(
          isA<Map>()
              .having((r) => r['operation'], 'device stage', 'kugouBiDevice')
              .having((r) => r['phase'], 'receipt phase', 'responseValidate')
              .having((r) => r['outcome'], 'business rejection', 'business')
              .having((r) => r['status'], 'bounded code', 20018),
        ),
      );
      expect(
        jsonEncode(rows),
        isNot(contains('do-not-export-response-material')),
      );
      client.close();
    },
  );

  test(
    'main handshake precedes dispatch and produces one authenticated frame',
    () async {
      final requests = <http.Request>[];
      var saved = '';
      final client = MockClient((request) async {
        requests.add(request);
        switch (request.url.path) {
          case '/collect/v3/qrydid':
            expect(request.url.host, 'gatecollect.kugou.com');
            final metadata = jsonDecode(request.body) as Map;
            expect(metadata['machine'], 'fixture-model');
            expect(metadata['wh'], [1080, 2400]);
            expect(base64Decode(metadata['eud'] as String), hasLength(128));
            expect(base64Decode(metadata['emd'] as String), hasLength(128));
            expect(request.body, isNot(contains(_uuid)));
            expect(request.body, isNot(contains('actual-fixture-mid')));
            return _json({
              'status': 1,
              'errcode': 0,
              'data': {'deviceid': '7000001'},
            });
          case '/v2/gen':
            expect(request.url.host, 'd.kugou.com');
            expect(request.url.queryParameters['appid'], 'and02');
            expect(
              base64Decode(request.url.queryParameters['s']!),
              hasLength(128),
            );
            return _json({'status': 1, 'errcode': 0, 'data': _genData});
          case '/v3/post':
            expect(request.url.host, 'nbcollect.kugou.com');
            expect(request.url.queryParameters['uuid'], _uuid);
            expect(request.url.queryParameters['cookie'], 'cookie-fixture');
            expect(
              request.url.queryParameters['_t'],
              '${_now.millisecondsSinceEpoch ~/ 1000 + 1}',
            );
            final frame = KugouMainBiProtocol.decryptPost(
              Uint8List.fromList(request.bodyBytes),
              _key,
            );
            final declaredHeader = ByteData.sublistView(
              frame,
            ).getUint16(0, Endian.big);
            final tokenLength = frame[35];
            expect(
              utf8.decode(frame.sublist(36, 36 + tokenLength)),
              'standard-fixture',
            );
            final section = declaredHeader + 2;
            expect(
              ByteData.sublistView(frame).getUint32(section + 4, Endian.big),
              10033,
            );
            expect(request.url.queryParameters['length'], '${frame.length}');
            expect(
              latin1.decode(request.bodyBytes),
              isNot(contains('standard-fixture')),
            );
            return _json({'status': 1, 'errcode': 0});
        }
        fail('Unexpected endpoint ${request.url.path}');
      });
      final repository = _repository(
        client,
        saveDevice: (uuid, id) async {
          expect(uuid, _uuid);
          saved = id;
        },
      );
      await Future.wait([
        repository.prepare(_identity),
        repository.prepare(_identity),
      ]);
      expect(saved, '7000001');
      expect(requests, hasLength(2));
      expect(await repository.report(_identity, _measurement), isTrue);
      expect(requests, hasLength(3));
      client.close();
    },
  );

  test(
    'retired authorization cannot dispatch after a late gen response',
    () async {
      PlatformSession? active = _identity;
      final started = Completer<void>();
      final pending = Completer<http.Response>();
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add(request.url.path);
        started.complete();
        return pending.future;
      });
      final repository = _repository(
        client,
        current: () => active,
        readDevice: (_) async => '7000001',
      );
      final preparing = repository.prepare(_identity);
      final expectation = expectLater(preparing, throwsStateError);
      await started.future;
      active = null;
      pending.complete(_json({'status': 1, 'errcode': 0, 'data': _genData}));
      await expectation;
      expect(requests, ['/v2/gen']);
      client.close();
    },
  );

  test(
    'failed negotiation remains queued and an ambiguous post never replays',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      var failGen = true, posts = 0;
      final client = MockClient((request) async {
        if (request.url.path == '/v2/gen') {
          if (failGen) throw const SocketException('fixture-handshake');
          return _json({'status': 1, 'errcode': 0, 'data': _genData});
        }
        posts++;
        throw const SocketException('fixture-after-dispatch');
      });
      final repository = _repository(
        client,
        readDevice: (_) async => '7000001',
      );
      await store.put(
        owner: 'kugou:12345',
        id: 'fresh',
        kind: 'playback_trace',
        payload: _measurement,
        now: _now,
      );
      final worker = ListeningSyncWorker(
        store: store,
        gateway: fixture.FakeGateway(),
        identity: _identity,
        currentIdentity: () => _identity,
        playbackTraceGateway: repository,
        now: () => _now,
      )..registerLiveSegment('fresh');
      await worker.flush();
      expect(
        (await store.entry('kugou:12345', 'fresh'))!.state,
        ListeningSyncState.queued,
      );
      expect(posts, 0);
      failGen = false;
      await worker.flush();
      await worker.flush();
      expect(posts, 1);
      expect(
        (await store.entry('kugou:12345', 'fresh'))!.state,
        ListeningSyncState.unknown,
      );
      worker.dispose();
      client.close();
      await database.close();
    },
  );
}
