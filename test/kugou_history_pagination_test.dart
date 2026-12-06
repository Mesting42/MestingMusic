import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_history_cloud.dart';

const _owner = PlatformSession(
  userId: '4294967297',
  token: 'concept-fixture',
  kugouStandardToken: 'main-fixture',
);

http.Response _page(
  List<Map<String, Object>> songs, {
  int more = 0,
  String cursor = '',
  String owner = '4294967297',
  String dataset = 'history-id',
}) => http.Response(
  jsonEncode({
    'status': 1,
    'data': {
      'userid': owner,
      'id': dataset,
      'songs': songs,
      'has_more': more,
      'bp': cursor,
      'bp_finished': 'incremental-finish',
    },
  }),
  200,
);

KugouHistoryCloud _cloud(
  Future<http.Response> Function(http.Request) handler, {
  PlatformSession? Function()? identity,
}) => KugouHistoryCloud(
  client: MockClient(handler),
  currentIdentity: identity ?? () => _owner,
  clock: () => DateTime.fromMillisecondsSinceEpoch(1794873600000),
  device: () async => const {'mid': 'mid', 'dfid': 'dfid', 'uuid': 'uuid'},
);

void main() {
  test(
    'follows bp through all pages and merges later recording operations',
    () async {
      final cursors = <String>[];
      final cloud = _cloud((request) async {
        final cursor = (jsonDecode(request.body) as Map)['bp'] as String;
        cursors.add(cursor);
        return cursor.isEmpty
            ? _page(
                [
                  {'mxid': '1', 'pc': 1, 'ot': 100, 'op': 1},
                  {'mxid': '2', 'pc': 2, 'ot': 100, 'op': 1},
                ],
                more: 1,
                cursor: 'next-page',
              )
            : _page([
                {'mxid': '1', 'pc': 1, 'ot': 110, 'op': 0},
                {'mxid': '2', 'pc': 3, 'ot': 120, 'op': 1},
                {'mxid': '3', 'pc': 1, 'ot': 90, 'op': 1},
              ]);
      });
      final facts = await cloud.history(_owner);
      expect(cursors, ['', 'next-page']);
      expect(facts.map((fact) => fact.recordingId), ['2', '3']);
      expect(facts.first.playCount, 3);
    },
  );

  test(
    'missing and repeated continuation cursors fail without a partial list',
    () async {
      for (final cursor in ['', 'same-page']) {
        var calls = 0;
        final cloud = _cloud((_) async {
          calls++;
          return _page(
            [
              {'mxid': '1', 'pc': 1, 'ot': 100},
            ],
            more: 1,
            cursor: cursor,
          );
        });
        await expectLater(cloud.history(_owner), throwsFormatException);
        expect(calls, cursor.isEmpty ? 1 : 2);
      }
    },
  );

  test(
    'account and dataset changes between pages discard the partial result',
    () async {
      for (final differentOwner in [true, false]) {
        var calls = 0;
        final cloud = _cloud((_) async {
          calls++;
          return calls == 1
              ? _page(
                  [
                    {'mxid': '1'},
                  ],
                  more: 1,
                  cursor: 'next-page',
                )
              : _page(
                  [
                    {'mxid': '2'},
                  ],
                  owner: differentOwner ? '9' : _owner.userId,
                  dataset: differentOwner ? 'history-id' : 'reset-dataset',
                );
        });
        await expectLater(cloud.history(_owner), throwsFormatException);
        expect(calls, 2);
      }
    },
  );

  test(
    'uses the Android default bound of 1000 operations without an extra page',
    () async {
      var calls = 0;
      final cloud = _cloud((_) async {
        final offset = calls++ * 600;
        return _page(
          [
            for (var index = 1; index <= 600; index++)
              {'mxid': '${offset + index}', 'pc': 1, 'ot': 100},
          ],
          more: 1,
          cursor: 'page-$calls',
        );
      });
      final facts = await cloud.history(_owner);
      expect(calls, 2);
      expect(facts, hasLength(1000));
      expect(facts.last.recordingId, '1000');
    },
  );

  test('delete confirmation can appear on the continuation page', () async {
    final cloud = _cloud((request) async {
      if (request.url.path.endsWith('/upload_songs')) {
        return _page([
          {'mxid': '42', 'code': 1},
        ]);
      }
      final cursor = (jsonDecode(request.body) as Map)['bp'];
      return cursor == ''
          ? _page(
              [
                {'mxid': '1', 'pc': 1, 'ot': 100},
              ],
              more: 1,
              cursor: 'next-page',
            )
          : _page([
              {'mxid': '42', 'pc': 2, 'ot': 1794873600, 'op': 0},
            ]);
    });
    expect(
      await cloud.delete(_owner, '42', 2),
      KugouHistoryDeletionResult.confirmed,
    );
  });
}
