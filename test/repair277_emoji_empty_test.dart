import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_content.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_message_body.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/notifications/kugou_conversation_history.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'support/ui_fix_capture.dart';

const _owner = PlatformSession(userId: '12345', token: 'fixture-only');

KugouSocialRepository _repository(Object? lists, Object? total) =>
    KugouSocialRepository(
      KugouSocialApi(
        KugouOfficialApi(
          client: MockClient((request) async {
            expect(request.url.path, '/v2/friends_list');
            return http.Response(
              jsonEncode({
                'status': 1,
                'data': {'total': total, 'list_ver': 9, 'lists': lists},
              }),
              200,
              headers: {'content-type': 'application/json;charset=utf-8'},
            );
          }),
          currentIdentity: () => _owner,
          device: () async => {
            'mid': 'fixture',
            'uuid': 'fixture',
            'dfid': 'fixture',
          },
        ),
      ),
    );

void main() {
  setUpAll(initializeUiFixCapture);
  test('named chat emoji preserve Unicode runs and unknown bracketed text', () {
    const unicode = '😀👨‍👩‍👧‍👦❤️';
    const wire = '$unicode 你好[/傲慢] [/自定义文字] [说明]';
    final runs = KugouChatContent.parseText(wire);
    expect(runs.map((row) => row.text).join(), wire);
    expect(runs.where((row) => row.asset != null), hasLength(1));
    expect(
      runs.firstWhere((row) => row.asset != null).asset,
      'assets/images/kugou-chat-emoji/face-023.webp',
    );
    expect(KugouChatContent.preview(wire), '$unicode 你好[表情] [/自定义文字] [说明]');
    expect(KugouChatContent.parseText(unicode).single.text, unicode);
  });

  test('all 97 shipped emoji names have distinct deterministic assets', () {
    final runs = KugouChatContent.parseText(
      KugouChatContent.emojiNames.map((name) => '[/$name]').join(),
    );
    expect(runs, hasLength(97));
    expect(runs.map((row) => row.asset).toSet(), hasLength(97));
    expect(runs.every((row) => row.asset != null), isTrue);
  });

  test('conversation summary uses a concise emoji preview', () {
    const summary = KugouConversationSummary(
      tag: 'CHAT:12345:67890',
      peerId: '67890',
      title: '听友',
      avatar: '',
      time: 0,
      unreadCount: 1,
      lastMessage: {
        'message': {'msgtype': 201, 'alert': '你好[/微笑]😀'},
      },
    );
    expect(summary.preview, '你好[表情]😀');
  });

  test('history decodes Unicode and distinguishes real expression images', () {
    final rows = parseKugouNoticeHistory({
      'status': 1,
      'list': [
        {
          'msgid': 1,
          'addtime': 1,
          'uid': 54321,
          'message': r'{"msgtype":201,"alert":"\ud83d\ude00[/傲慢]"}',
        },
        {
          'msgid': 2,
          'addtime': 2,
          'uid': 54321,
          'message': {
            'msgtype': 205,
            'url': 'http://imge.kugou.com/expressions/animated.gif',
            'thumbUrl': 'https://imge.kugou.com/expressions/preview.png',
            'alert': '[表情]',
          },
        },
        {
          'msgid': 3,
          'addtime': 3,
          'uid': 54321,
          'message': {
            'msgtype': 201,
            'url': 'https://imge.kugou.com/expressions/animated.gif',
            'alert': '这条是文字',
          },
        },
        {
          'msgid': 4,
          'addtime': 4,
          'uid': 54321,
          'message': {
            'msgtype': 202,
            'url': 'http://localhost.localdomain/fixture.png',
          },
        },
      ],
    });
    expect(rows[0].text, '😀[/傲慢]');
    expect(rows[1].image?.isExpression, isTrue);
    expect(
      rows[1].image?.uri.toString(),
      'http://imge.kugou.com/expressions/animated.gif',
    );
    expect(rows[2].image, isNull);
    expect(rows[2].text, '这条是文字');
    expect(rows[3].image, isNull);
    expect(rows[3].text, '图片暂不可显示');
  });

  for (final empty in <Object?>[
    null,
    <String, Object?>{},
    '',
    '  ',
    <Object>[],
  ]) {
    test('explicit zero friends accepts empty ${empty.runtimeType}', () async {
      final page = await _repository(
        empty,
        0,
      ).contacts(_owner, KugouContacts.friends);
      expect(page.contacts, isEmpty);
      expect(page.total, 0);
      expect(page.hasMore, isFalse);
    });
  }

  test(
    'empty encoding cannot erase nonzero or unknown friend counts',
    () async {
      for (final count in <Object?>[1, null, 'unknown']) {
        await expectLater(
          _repository(
            <String, Object?>{},
            count,
          ).contacts(_owner, KugouContacts.friends),
          throwsA(isA<KugouOfficialException>()),
        );
      }
      await expectLater(
        _repository({
          'unexpected': 'row',
        }, 0).contacts(_owner, KugouContacts.friends),
        throwsA(isA<KugouOfficialException>()),
      );
    },
  );

  testWidgets(
    'incoming named emoji uses the local image and Unicode stays text',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) =>
              RepaintBoundary(key: uiFixCaptureKey, child: child!),
          home: const Scaffold(
            body: Center(child: KugouChatMessageBody(text: '😀[/傲慢]')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final image = tester.widget<Image>(find.byType(Image));
      expect((image.image as AssetImage).assetName, endsWith('face-023.webp'));
      expect(image.semanticLabel, '傲慢表情');
      final rich = tester.widget<Text>(find.byType(Text));
      expect(rich.textSpan!.toPlainText(includePlaceholders: false), '😀');
      expect(tester.takeException(), isNull);
      await captureUiFix(tester, '139-named-emoji');
    },
  );

  testWidgets(
    'zero-object response reaches the illustrated friend empty state',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            kugouSocialRepositoryProvider.overrideWithValue(_repository({}, 0)),
          ],
          child: MaterialApp(
            builder: (_, child) =>
                RepaintBoundary(key: uiFixCaptureKey, child: child!),
            home: const Scaffold(
              body: KugouContactList(
                owner: _owner,
                group: KugouContacts.friends,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('互相关注即可成为好友'), findsOneWidget);
      expect(find.textContaining('格式'), findsNothing);
      expect(find.byType(Image), findsOneWidget);
      expect(tester.takeException(), isNull);
      await captureUiFix(tester, '139-friends-empty');
    },
  );
}
