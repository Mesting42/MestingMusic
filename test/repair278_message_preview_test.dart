import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_message_body.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_message_history_widgets.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_content.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_image_page.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';

KugouConversationSummary conversation(Map<String, Object?> payload) =>
    KugouConversationSummary(
      tag: 'chat:100_200',
      peerId: '200',
      title: '测试听友',
      avatar: '',
      time: 0,
      unreadCount: 1,
      lastMessage: {'message': payload},
    );

void main() {
  test('chat time uses the native four-minute grouping boundary', () {
    final now = DateTime(2026, 11, 17, 12);
    final first = DateTime(2026, 11, 17, 11).millisecondsSinceEpoch;
    expect(kugouChatTime(first + 239000, first, now: now), '');
    expect(kugouChatTime(first + 240000, first, now: now), '11:04');
    final midnight = DateTime(2026, 11, 17).millisecondsSinceEpoch;
    expect(kugouChatTime(midnight, midnight - 1000, now: now), '00:00');
  });
  test('mutual days require a confirmed relation and establishment event', () {
    final now = DateTime(2026, 11, 17, 12);
    final rows = parseKugouNoticeHistory({
      'status': 1,
      'list': [
        {
          'msgid': '1', 'uid': '200',
          'addtime': DateTime(2026, 11, 16, 8).millisecondsSinceEpoch ~/ 1000,
          'message': {'msgtype': 223, 'source': 1},
        },
        {
          'msgid': '2', 'uid': '200',
          'addtime': DateTime(2026, 11, 17, 8).millisecondsSinceEpoch ~/ 1000,
          'message': {'msgtype': 223, 'source': 8, 'alert': '自定义提示'},
        },
      ],
    });
    expect(rows.every((e) => e.isFriendship), isTrue);
    expect(rows.first.text, '我们已经是好友啦，快来打个招呼吧！');
    expect(rows.last.text, '自定义提示');
    expect(kugouMutualFollowDays(rows, 3, now: now), 2);
    expect(kugouMutualFollowDays(rows, 1, now: now), isNull);
    expect(kugouMutualFollowDays(rows.skip(1), 3, now: now), isNull);
  });
  test('official HTTP-only photo receipt preserves its usable scheme', () {
    final image = KugouChatImage.fromPayload(202, {
      'url': 'http://imagemsg.bssdl.kugou.com/fixture.jpg',
      'width': 360,
      'height': 800,
    });
    expect(
      image?.uri.toString(),
      'http://imagemsg.bssdl.kugou.com/fixture.jpg',
    );
    expect(image?.aspectRatio, .45);
    expect(
      KugouChatImage.fromPayload(202, {
        'url': 'http://other.example/fixture.jpg',
      }),
      isNull,
    );
  });
  testWidgets('inbox renders named emoji before opening a conversation', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KugouConversationTile(
            conversation: conversation({'msgtype': 201, 'alert': '你好[/微笑]😀'}),
            unread: 1,
            onTap: () => opened = true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final image = tester.widget<Image>(find.byType(Image));
    expect((image.image as AssetImage).assetName, endsWith('face-000.webp'));
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(SelectionArea), findsNothing);
    final preview = tester.widget<KugouChatMessageBody>(
      find.byType(KugouChatMessageBody),
    );
    expect(preview.preview, isTrue);
    expect(preview.text, '你好[/微笑]😀');
    await tester.tap(find.text('测试听友'));
    expect(opened, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('inbox requests an expression thumbnail without opening chat', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: KugouConversationTile(
            conversation: conversation({
              'msgtype': 205,
              'url': 'https://imge.kugou.com/expressions/moving.gif',
              'thumbUrl': 'https://imge.kugou.com/expressions/thumb.png',
            }),
            unread: 0,
            onTap: () {},
          ),
        ),
      ),
    );
    final image = tester.widget<Image>(find.byType(Image));
    expect(
      (image.image as NetworkImage).url,
      'https://imge.kugou.com/expressions/moving.gif',
    );
    expect(image.semanticLabel, '表情');
    expect(tester.getSize(find.byType(Image)).longestSide, 28);
    // Widget tests intentionally return HTTP 400. The renderer's bounded
    // fallback must keep the conversation row usable when artwork is offline.
    await tester.pumpAndSettle();
    expect(find.text('测试听友'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'chat photo opens zoomable media and back returns to its bubble',
    (tester) async {
      final image = KugouChatImage.fromPayload(202, {
        'url': 'http://imagemsg.bssdl.kugou.com/fixture.jpg',
        'width': 360,
        'height': 800,
      })!;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: KugouChatMessageBody(text: '[图片]', image: image),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Image));
      await tester.pumpAndSettle();
      expect(find.byType(KugouChatImagePage), findsOneWidget);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(viewer.maxScale, 6);
      expect(viewer.panEnabled, isTrue);
      expect(viewer.scaleEnabled, isTrue);
      final fullImage = tester.widget<Image>(
        find.descendant(
          of: find.byType(KugouChatImagePage),
          matching: find.byType(Image),
        ),
      );
      expect((fullImage.image as NetworkImage).url, image.uri.toString());
      Navigator.of(tester.element(find.byType(KugouChatImagePage))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(KugouChatImagePage), findsNothing);
      expect(find.byType(KugouChatMessageBody), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
