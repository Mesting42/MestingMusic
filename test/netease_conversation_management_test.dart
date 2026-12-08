import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_page.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/shared/widgets/music_refresh_indicator.dart';

import 'support/personal_profile_fixture.dart';
import 'support/release_151_qa.dart';

class _Inbox extends NeteaseMessagesRepository {
  _Inbox(super.music);
  DateTime latest = DateTime(2026, 12, 7);
  static const peer = NeteasePerson('7002', '会话管理好友');
  @override
  Future<List<NeteaseConversation>> conversations([int offset = 0]) async => [
    NeteaseConversation(
      peer,
      NeteaseChatMessage(
        id: 'fixture',
        from: peer,
        to: const NeteasePerson('7001', '自己'),
        text: '未读测试消息',
        time: latest,
      ),
      3,
    ),
  ];
  @override
  Future<Map<String, int>> counts() async => {'privateMsgCount': 3};
}

void main() {
  setUpAll(initialize151QA);
  testWidgets(
    'manage selection, read, confirmed local removal and newer-message return',
    (tester) async {
      late _Inbox inbox;
      final fixture = await PersonalProfileFixture.create(
        extraOverrides: [
          neteaseMessagesRepositoryProvider.overrideWith((ref) {
            inbox = _Inbox(ref.watch(neteaseMusicRepositoryProvider));
            ref.onDispose(inbox.dispose);
            return inbox;
          }),
        ],
      );
      addTearDown(fixture.dispose);
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = defaultTargetPlatform == TargetPlatform.windows
          ? const Size(1100, 800)
          : const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            theme: theme151(false),
            home: const NeteaseMessagesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('管理'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('全选'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);
      await tester.tap(find.text('标记已读'));
      await tester.pumpAndSettle();
      expect(inbox.reads.includes(_Inbox.peer.id, inbox.latest), isTrue);
      await tester.tap(find.text('会话管理好友'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除会话'));
      await tester.pumpAndSettle();
      expect(find.text('删除所选会话？'), findsOneWidget);
      // Cancelling must leave the selection and conversation untouched.
      await tester.tap(find.widgetWithText(TextButton, '取消').last);
      await tester.pumpAndSettle();
      expect(find.text('会话管理好友'), findsOneWidget);
      await tester.tap(find.text('删除会话'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '删除会话').last);
      await tester.pumpAndSettle();
      expect(find.text('会话管理好友'), findsNothing);
      final refresh = tester
          .widget<MusicRefreshIndicator>(find.byType(MusicRefreshIndicator))
          .onRefresh;
      await refresh();
      await tester.pumpAndSettle();
      expect(find.text('会话管理好友'), findsNothing);
      inbox.latest = inbox.latest.add(const Duration(seconds: 1));
      await refresh();
      await tester.pumpAndSettle();
      expect(find.text('会话管理好友'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );
}
