import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_message_center_store.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';

const _owner = PlatformSession(userId: '12345', token: 'synthetic-only');
const _room = KugouFriendRoom(
  id: 42,
  eventId: 'test-event',
  ownerId: '12345',
  listVersion: '',
);

Map<String, dynamic> _text(String id, {String tag = 'genting:42'}) => {
  'tag': tag,
  'msgid': id,
  'uid': '54321',
  // The push envelope's type describes the transport. The nested 801 is the
  // actual room-message type and must survive the same parser as history.
  'type': 0,
  'msgtype': 0,
  'addtime': 1794873600 + int.parse(id),
  'message': {'msgtype': 801, 'alert': 'Synthetic room text $id'},
};

http.Response _ok(List<Map<String, dynamic>> rows) => http.Response(
  jsonEncode({
    'status': 1,
    'data': {'list': rows},
  }),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

KugouFriendListenRepository _repository(
  Future<http.Response> Function(http.Request) send, {
  required Future<List<Map<String, dynamic>>> Function(String tag) cached,
  PlatformSession? Function()? current,
}) => KugouFriendListenRepository(
  KugouSocialApi(
    KugouOfficialApi(
      client: MockClient(send),
      currentIdentity: current ?? () => _owner,
      device: () async => {
        'mid': 'fixture',
        'uuid': 'fixture',
        'dfid': 'fixture',
      },
    ),
  ),
  _owner,
  roomMessages: cached,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'live accepted room row displays even when tag history is empty',
    () async {
      final store = KugouMessageCenterStore(
        owner: _owner,
        isCurrent: () => true,
        pull: (_) => throw StateError('History synchronizer not used'),
        cacheFile: () async => null,
      );
      addTearDown(store.dispose);
      await store.mergeReceived([_text('701')]);
      final repository = _repository(
        (request) async {
          expect(request.method, 'GET');
          expect(request.url.path, '/msg.mobile/v3/msgtag/history');
          expect(request.url.queryParameters['tag'], 'genting:42');
          return _ok([]);
        },
        cached: (tag) async {
          await store.restore();
          return store.messages(tag);
        },
      );
      final rows = await repository.chat(_room);
      expect(rows, hasLength(1));
      expect(rows.single.id, '701');
      expect(rows.single.type, 801);
      expect(rows.single.sender, '54321');
      expect(rows.single.text, 'Synthetic room text 701');
    },
  );

  test(
    'cache and history deduplicate IDs and exclude another room and type',
    () async {
      final repository = _repository(
        (_) async =>
            _ok([_text('702'), _text('703'), _text('999', tag: 'genting:99')]),
        cached: (_) async => [
          _text('701'),
          _text('702'),
          _text('998', tag: 'genting:99'),
          {
            ..._text('997'),
            'message': {'msgtype': 3011, 'roomid': 42},
          },
        ],
      );
      final rows = await repository.chat(_room);
      expect(rows.map((row) => row.id), ['701', '702', '703']);
    },
  );

  test('history failure preserves real cached room text', () async {
    final repository = _repository(
      (_) async =>
          http.Response(jsonEncode({'status': 0, 'errcode': 30002}), 200),
      cached: (_) async => [_text('701')],
    );
    expect((await repository.chat(_room)).single.id, '701');
    final empty = _repository(
      (_) async =>
          http.Response(jsonEncode({'status': 0, 'errcode': 30002}), 200),
      cached: (_) async => [],
    );
    await expectLater(
      empty.chat(_room),
      throwsA(isA<KugouOfficialException>()),
    );
  });

  test('typed room system alerts retain the real text and avatar', () async {
    final repository = _repository(
      (_) async => _ok([
        {
          ..._text('701'),
          'message': {
            'msgtype': 801,
            'sysMsg': 12,
            'alert': '听友 来啦！',
            'nickname': '听友',
            'imgUrl': 'https://imge.kugou.com/example.jpg',
          },
        },
        {
          ..._text('702'),
          'message': {'msgtype': 801, 'sysMsg': 3},
        },
      ]),
      cached: (_) async => [],
    );
    final event =
        (await repository.chat(_room)).single as KugouFriendChatMessage;
    expect(event.system, isTrue);
    expect(event.text, '听友 来啦！');
    expect(event.nickname, '听友');
    expect(event.avatar, 'https://imge.kugou.com/example.jpg');
  });

  test(
    'late history reply cannot expose cached text after account retirement',
    () async {
      PlatformSession? account = _owner;
      final response = Completer<http.Response>();
      final started = Completer<void>();
      final repository = _repository(
        (_) async {
          started.complete();
          return response.future;
        },
        cached: (_) async => [_text('701')],
        current: () => account,
      );
      final pending = repository.chat(_room);
      await started.future;
      account = null;
      response.complete(_ok([]));
      await expectLater(pending, throwsA(isA<KugouOfficialException>()));
    },
  );
}
