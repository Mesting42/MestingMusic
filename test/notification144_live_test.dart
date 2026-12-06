import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_bridge.dart';
import 'package:mesting_music/features/notifications/notification_runner.dart';
import 'package:mesting_music/features/notifications/notification_sources.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';

const _owner = PlatformSession(userId: '42', token: 'test-only-token');

Map<String, dynamic> _message({String sender = '8'}) => {
  'msgid': '9001',
  'uid': sender,
  'tag': 'chat:8_42',
  'md': 'listen',
  'addtime': 1700000000,
  'message': {'msgtype': 201, 'nickname': '听友', 'content': '你好'},
};

class _Bridge extends MusicNotificationBridge {
  final calls = <(String, Map<String, Object?>?)>[];
  bool accepted = true;
  void Function()? bound;

  @override
  bool get supported => true;

  @override
  Future<T?> call<T>(String method, [Map<String, Object?>? arguments]) async {
    calls.add((method, arguments));
    if (method == 'bind') bound?.call();
    return (method == 'receive' ? accepted : null) as T?;
  }
}

void main() {
  test(
    'live private delivery publishes its exact conversation without a poll lease',
    () async {
      final account = NoticeAccount(_owner);
      final bridge = _Bridge();
      final runner = MusicNoticeRunner(
        bridge: bridge,
        readAccount: (_) async => account,
      );
      expect(
        await runner.receiveKugouRows(account, [
          _message(),
        ], isCurrent: () => true),
        isTrue,
      );
      expect(bridge.calls.map((call) => call.$1), ['bind', 'receive']);
      final event = (bridge.calls.last.$2!['events'] as List).single as Map;
      expect(event['id'], 'message:9001');
      expect(event['body'], '你好');
      final target = NoticeTarget.fromJson(event['target']);
      expect(target.kind, NoticeTargetKind.conversation);
      expect(target.id, '8');
      expect(target.tag, 'chat:8_42');
      expect(
        Uri.parse(
          noticeDestinationRoute({
            'platform': 'kugou',
            'scope': account.scope,
            'target': target.toJson(),
          }),
        ).queryParameters['tag'],
        'chat:8_42',
      );
    },
  );

  test(
    'owner echoes stay in history without posting an incoming notification',
    () async {
      final account = NoticeAccount(_owner);
      final bridge = _Bridge();
      final runner = MusicNoticeRunner(
        bridge: bridge,
        readAccount: (_) async => account,
      );
      expect(
        await runner.receiveKugouRows(account, [
          _message(sender: '42'),
        ], isCurrent: () => true),
        isTrue,
      );
      expect(bridge.calls, isEmpty);
      final feed = parseKugouNoticePoll(
        {
          'status': 1,
          'list': [_message(sender: '42')],
        },
        MusicPlatform.kugou,
        ownerId: '42',
      );
      expect(feed.events, isEmpty);
      expect(feed.kugouRows, hasLength(1));
    },
  );

  test(
    'changing credentials after binding blocks the retired account delivery',
    () async {
      final account = NoticeAccount(_owner);
      final bridge = _Bridge();
      var current = true;
      bridge.bound = () => current = false;
      final runner = MusicNoticeRunner(
        bridge: bridge,
        readAccount: (_) async => account,
      );
      expect(
        await runner.receiveKugouRows(account, [
          _message(),
        ], isCurrent: () => current),
        isFalse,
      );
      expect(bridge.calls.map((call) => call.$1), ['bind']);
    },
  );

  test('a replaced secure account never reaches the native bridge', () async {
    final account = NoticeAccount(_owner);
    final bridge = _Bridge();
    final runner = MusicNoticeRunner(
      bridge: bridge,
      readAccount: (_) async => NoticeAccount(
        const PlatformSession(userId: '42', token: 'replacement'),
      ),
    );
    expect(
      await runner.receiveKugouRows(account, [
        _message(),
      ], isCurrent: () => true),
      isFalse,
    );
    expect(bridge.calls, isEmpty);
  });

  test(
    'uncommitted native receipt remains unacknowledged for transport retry',
    () async {
      final account = NoticeAccount(_owner);
      final bridge = _Bridge()..accepted = false;
      final runner = MusicNoticeRunner(
        bridge: bridge,
        readAccount: (_) async => account,
      );
      expect(
        await runner.receiveKugouRows(account, [
          _message(),
        ], isCurrent: () => true),
        isFalse,
      );
    },
  );
}
