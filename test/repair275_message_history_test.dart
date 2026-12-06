import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';

const owner = PlatformSession(userId: '100', token: 'fixture-only');
const device = {
  'mid': 'fixture-mid',
  'uuid': 'fixture-uuid',
  'dfid': 'fixture-dfid',
};

Map<String, dynamic> message({
  required String id,
  required String tag,
  String uid = '200',
  int time = 1700000000,
  Map<String, dynamic> payload = const {'msgtype': 801, 'alert': '旧消息'},
}) => {
  'msgid': id,
  'tag': tag,
  'uid': uid,
  'addtime': time,
  'message': payload,
};

http.Response response(Map<String, dynamic> payload) => http.Response(
  jsonEncode(payload),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

KugouConversationHistoryRepository repository(
  Future<http.Response> Function(http.Request) handler, {
  PlatformSession? Function()? identity,
}) => KugouConversationHistoryRepository(
  KugouOfficialApi(
    client: MockClient(handler),
    currentIdentity: identity ?? () => owner,
    device: () async => device,
    clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
  ),
);

void main() {
  test('aliases merge by private peer without losing distinct messages', () {
    final page = KugouConversationHistoryRepository.parsePage({
      'status': 1,
      'is_end': 1,
      'list': [
        message(id: '21', tag: '___CHAT:FANS___'),
        message(id: '22', tag: 'CHAT:200_100'),
        message(id: '23', tag: 'chat:100_200', uid: '100'),
        message(id: '24', tag: 'chat:100_300', uid: '300'),
        message(id: '25', tag: 'sys', uid: '200'),
      ],
    }, '100');
    final rows = KugouConversationHistoryRepository.summarize(
      page.messages,
      '100',
    );
    final peer = rows.where((row) => row.peerId == '200').single;
    expect(peer.tag, 'chat:100_200');
    expect(peer.lastMessage['msgid'], '23');
    expect(page.messages.where((row) => row['tag'] == peer.tag).length, 3);
    expect(rows.where((row) => row.peerId == '300'), hasLength(1));
    expect(rows.where((row) => !row.isPrivate), hasLength(1));
  });
  test('accepts numeric sync positions in both inbox transports', () {
    final payload = {
      'status': 1,
      's': 8421,
      'syt': 9,
      'is_end': 1,
      'list': <Object>[],
    };
    final history = KugouConversationHistoryRepository.parsePage(
      payload,
      '100',
    );
    expect(history.cursor, '8421');
    expect(history.syncToken, '9');
    expect(parseKugouNoticePoll(payload, MusicPlatform.kugou).cursor, '8421');
  });
  test(
    'long-chain restore signs the native token and cursor without sending syt',
    () async {
      var count = 0;
      final api = repository((request) async {
        count++;
        expect(request.method, 'POST');
        expect(request.url.host, 'gateway.kugou.com');
        expect(request.url.path, '/msg.mobile/v3/sync/pull');
        expect(request.url.queryParameters['userid'], '100');
        expect(request.url.queryParameters['sv'], '1');
        expect(
          request.url.queryParameters.keys,
          unorderedEquals([
            ...device.keys,
            'userid',
            'token',
            'appid',
            'clientver',
            'clienttime',
            'sv',
            'signature',
          ]),
        );
        expect(request.url.queryParameters['token'], 'fixture-only');
        expect(request.url.queryParameters['syt'], isNull);
        expect(jsonDecode(request.body), {'s': count == 1 ? '' : 'cursor-1'});
        final unsigned = {...request.url.queryParameters}..remove('signature');
        expect(
          request.url.queryParameters['signature'],
          kugouNoticeSignature(owner, unsigned, request.body),
        );
        return response({
          'status': 1,
          's': 'cursor-$count',
          'syt': 'local-only',
          'is_end': count == 1 ? 0 : 1,
          'list': <Object>[],
        });
      });
      final first = await api.pull(owner);
      expect(first.isEnd, isFalse);
      expect(first.syncToken, 'local-only');
      final last = await api.pull(owner, cursor: first.cursor);
      expect(last.isEnd, isTrue);
      expect(count, 2);
    },
  );

  test(
    'restore preserves private and system histories independently from poll md filter',
    () {
      final private = message(id: '1', tag: 'chat:100_200');
      final system = {
        ...message(
          id: '2',
          tag: 'notification',
          payload: {
            'msgtype': 100,
            'title': '账号安全',
            'content': {'text': '登录提醒'},
          },
        ),
        'md': 'system',
      };
      final page = KugouConversationHistoryRepository.parsePage({
        'status': 1,
        's': 'end',
        'syt': '',
        'is_end': 1,
        'list': [private, system],
      }, owner.userId);
      expect(page.messages.map((r) => r['tag']), [
        'chat:100_200',
        'notification',
      ]);
      expect(page.messages.last['message'], system['message']);
      final summaries = KugouConversationHistoryRepository.summarize(
        page.messages,
        owner.userId,
      );
      expect(summaries, hasLength(2));
      expect(
        summaries.firstWhere((r) => r.tag == 'notification').preview,
        '登录提醒',
      );
    },
  );

  test('one summary per raw tag keeps last preview and the peer identity', () {
    final rows = [
      message(
        id: '10',
        tag: 'chat:100_200',
        payload: {
          'msgtype': 801,
          'nickname': 'Suyu',
          'alert': '收到',
          'user_pic': 'https://example.com/peer.jpg',
        },
      ),
      message(
        id: '11',
        tag: 'chat:100_200',
        uid: '100',
        time: 1700000020,
        payload: {
          'msgtype': 801,
          'nickname': '自己',
          'alert': '发送',
          'user_pic': 'https://example.com/owner.jpg',
        },
      ),
      message(
        id: '12',
        tag: 'upgrade',
        time: 1700000030,
        payload: {'msgtype': 100, 'title': '升级提醒', 'alert': '最新版本'},
      ),
      message(
        id: '13',
        tag: 'upgrade',
        time: 1700000040,
        payload: {'msgtype': 100, 'title': '升级提醒', 'alert': '新版本说明'},
      ),
    ];
    final summaries = KugouConversationHistoryRepository.summarize(
      rows,
      owner.userId,
    );
    expect(summaries.map((e) => e.tag), ['upgrade', 'chat:100_200']);
    final peer = summaries.last;
    expect(peer.peerId, '200');
    expect(peer.title, 'Suyu');
    expect(peer.avatar, 'https://example.com/peer.jpg');
    expect(peer.preview, '发送');
    expect(peer.time, 1700000020000);
    expect(peer.lastMessage['msgid'], '11');
    expect(peer.unreadCount, isNull);
  });

  test('empty envelope metadata cannot mask a real system sender', () {
    final rows = [
      for (final id in ['21', '22'])
        {
          ...message(
            id: id,
            tag: 'mchat:100_200',
            payload: {
              'msgtype': 100,
              'title': '',
              'nickname': '勋章收藏馆',
              'icon': '',
              'user_pic': 'https://imge.kugou.com/medal.png',
              'alert': '恭喜！解锁新勋章！',
            },
          ),
          'title': '',
          'icon': '',
        },
    ];
    final summary = KugouConversationHistoryRepository.summarize(
      rows,
      owner.userId,
    ).single;
    expect(summary.title, '勋章收藏馆');
    expect(summary.avatar, 'https://imge.kugou.com/medal.png');
    expect(summary.isPrivate, isFalse);
    expect(summary.lastMessage['msgid'], '22');
  });

  test(
    'empty confirmed history differs from service rejection with code',
    () async {
      final empty = await repository(
        (_) async => response({'status': 1, 'is_end': 1, 's': '', 'list': []}),
      ).pull(owner);
      expect(empty.isEnd, isTrue);
      expect(empty.messages, isEmpty);
      await expectLater(
        repository(
          (_) async => response({'status': 0, 'errcode': 3001}),
        ).pull(owner),
        throwsA(
          isA<KugouOfficialException>().having(
            (e) => e.serviceCode,
            'exact service code',
            3001,
          ),
        ),
      );
    },
  );

  test(
    'malformed and non-progressing pages fail instead of erasing stored history',
    () {
      for (final data in [
        {'status': 1, 'is_end': 0, 's': '', 'list': []},
        {'status': 1, 'is_end': 0, 's': 'same', 'list': []},
        {'status': 1, 'is_end': 1, 's': 'end', 'list': {}},
        {
          'status': 1,
          'is_end': 1,
          's': 'end',
          'list': ['broken-row'],
        },
        {
          'status': 1,
          'is_end': 1,
          's': 'end',
          'list': [
            {'tag': 'upgrade'},
          ],
        },
        {'status': 1, 's': 'end', 'list': []},
      ]) {
        expect(
          () => KugouConversationHistoryRepository.parsePage(
            data,
            owner.userId,
            previousCursor: 'same',
          ),
          throwsA(isA<KugouOfficialException>()),
        );
      }
    },
  );

  test('native command/read envelopes do not become message-center cards', () {
    final page = KugouConversationHistoryRepository.parsePage({
      'status': 1,
      's': 'end',
      'is_end': 1,
      'list': [
        message(id: '1', tag: 'syscmd'),
        {...message(id: '2', tag: 'chat:100_200'), 'type': 6},
        message(id: '3', tag: 'report', payload: {'msgtype': 93}),
        {...message(id: '4', tag: 'report'), 'platform': 'ios'},
        message(
          id: '5',
          tag: 'medal',
          payload: {'msgtype': 100, 'title': '勋章收藏馆'},
        ),
      ],
    }, owner.userId);
    expect(page.messages.map((e) => e['tag']), ['medal']);
  });

  test('account changes during history read reject late results', () async {
    PlatformSession? active = owner;
    final api = repository((_) async {
      active = const PlatformSession(userId: '900', token: 'other-fixture');
      return response({'status': 1, 'is_end': 1, 's': '', 'list': []});
    }, identity: () => active);
    await expectLater(
      api.pull(owner),
      throwsA(
        isA<KugouOfficialException>().having(
          (e) => e.message,
          'account guard',
          contains('账号已变化'),
        ),
      ),
    );
  });

  test(
    'unread badge comes only from an explicit count rather than restored rows',
    () {
      final summaries = KugouConversationHistoryRepository.summarize([
        {...message(id: '1', tag: 'chat:100_200'), 'unread_count': 3},
        message(id: '2', tag: 'notification'),
      ], owner.userId);
      expect(summaries.firstWhere((s) => s.isPrivate).unreadCount, 3);
      expect(summaries.firstWhere((s) => !s.isPrivate).unreadCount, isNull);
    },
  );

  test(
    'native max msgid wins over timestamp skew and hides index-only exclusions',
    () {
      final summaries = KugouConversationHistoryRepository.summarize([
        message(
          id: '9',
          tag: 'upgrade',
          time: 1700000090,
          payload: {'msgtype': 100, 'alert': '旧内容'},
        ),
        message(
          id: '10',
          tag: 'upgrade',
          time: 1700000010,
          payload: {'msgtype': 100, 'alert': '最新内容'},
        ),
        {...message(id: '11', tag: 'hidden'), 'type': 4},
        {...message(id: '12', tag: 'deleted'), 'isdelete': 1},
        message(id: '13', tag: 'mcomment2'),
        message(id: '14', tag: 'receipt', payload: {'msgtype': 283}),
      ], owner.userId);
      expect(summaries, hasLength(1));
      expect(summaries.single.lastMessage['msgid'], '10');
      expect(summaries.single.preview, '最新内容');
    },
  );
}
