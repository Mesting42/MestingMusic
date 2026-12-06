import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_v4_grade_protocol.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_history_cloud.dart';

const _owner = PlatformSession(
  userId: '4294967297',
  token: 'concept-fixture',
  kugouStandardToken: 'android-fixture',
);
const _recording = '4294967298';
const _now = 1794873600;

http.Response _historyResponse(List<Map<String, Object>> songs) =>
    http.Response(
      jsonEncode({
        'status': 1,
        'data': {'songs': songs},
      }),
      200,
    );

KugouHistoryCloud _cloud(
  Future<http.Response> Function(http.Request) handler, {
  PlatformSession? Function()? identity,
}) => KugouHistoryCloud(
  client: MockClient(handler),
  currentIdentity: identity ?? () => _owner,
  clock: () => DateTime.fromMillisecondsSinceEpoch(_now * 1000),
  device: () async => const {'mid': 'mid', 'dfid': 'dfid', 'uuid': 'uuid'},
);

void main() {
  test(
    'signed delete confirms a current tombstone for the same recording',
    () async {
      final requests = <http.Request>[];
      final cloud = _cloud((request) async {
        requests.add(request);
        if (request.url.path.endsWith('/upload_songs')) {
          return _historyResponse([
            {'mxid': _recording, 'code': 1},
          ]);
        }
        return _historyResponse([
          {'mxid': _recording, 'ot': _now - 20, 'pc': 3, 'op': 1},
          {'mxid': _recording, 'ot': _now, 'pc': 3, 'op': 0},
        ]);
      });

      expect(
        await cloud.delete(_owner, _recording, 3),
        KugouHistoryDeletionResult.confirmed,
      );
      expect(requests.map((request) => request.url.path), [
        '/playhistory/v1/upload_songs',
        '/playhistory/v1/get_songs',
      ]);
      final write = requests.first;
      final query = Map<String, String>.of(write.url.queryParameters);
      final signature = query.remove('signature');
      expect(write.method, 'POST');
      expect(write.url.host, 'gateway.kugou.com');
      expect(signature, KugouV4GradeProtocol.signature(query, write.body));
      expect(jsonDecode(write.body), {
        'userid': 4294967297,
        'token': _owner.kugouStandardToken,
        'songs': [
          {'mxid': 4294967298, 'ot': _now, 'pc': 3, 'op': 0},
        ],
      });
      expect(await cloud.history(_owner), isEmpty);
    },
  );

  test('empty, stale and superseded deletes remain accepted only', () async {
    for (final rows in <List<Map<String, Object>>>[
      [],
      [
        {'mxid': _recording, 'ot': _now - 1, 'op': 0},
      ],
      [
        {'mxid': _recording, 'ot': _now, 'op': 0},
        {'mxid': _recording, 'ot': _now + 1, 'op': 1},
      ],
    ]) {
      var writes = 0;
      final cloud = _cloud((request) async {
        if (request.url.path.endsWith('/upload_songs')) {
          writes++;
          return _historyResponse([
            {'mxid': _recording, 'code': 1},
          ]);
        }
        return _historyResponse(rows);
      });
      expect(
        await cloud.delete(_owner, _recording, 0),
        KugouHistoryDeletionResult.accepted,
      );
      expect(writes, 1);
    }
  });

  test('matching recording receipt must acknowledge the operation', () async {
    for (final (receipt, error) in [
      ({'mxid': _recording}, throwsFormatException),
      ({'mxid': '815472053', 'code': 1}, throwsFormatException),
      ({'mxid': _recording, 'code': 0}, throwsStateError),
    ]) {
      var requests = 0;
      final cloud = _cloud((_) async {
        requests++;
        return _historyResponse([receipt]);
      });
      await expectLater(cloud.delete(_owner, _recording, 1), error);
      expect(requests, 1);
    }
  });

  test(
    'a switch during readback cannot surface a previous owner result',
    () async {
      PlatformSession? active = _owner;
      final cloud = _cloud((request) async {
        if (request.url.path.endsWith('/upload_songs')) {
          return _historyResponse([
            {'mxid': _recording, 'code': 1},
          ]);
        }
        active = null;
        return _historyResponse([
          {'mxid': _recording, 'ot': _now, 'op': 0},
        ]);
      }, identity: () => active);
      await expectLater(cloud.delete(_owner, _recording, 1), throwsStateError);
    },
  );
}
