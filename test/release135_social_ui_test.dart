import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/data/platform_category_search.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_category_search_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';
import 'package:mesting_music/features/search/presentation/beta_category_search_results.dart';
import 'package:mesting_music/features/search/search_providers.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/release_152_qa.dart';
import 'support/ui_fix_capture.dart';

const _owner = PlatformSession(userId: '12345', token: 'fixture');
const _user = KugouContact(id: '54321', name: '测试听友', relation: 0);
const _target = NoticeTarget(
  kind: NoticeTargetKind.conversation,
  id: '54321',
  tag: 'chat:12345_54321',
);

class _Search extends MusicSearchController {
  @override
  MusicSearchState build() => const MusicSearchState(query: '测试听友');
}

class _Categories extends CategorySearchController {
  @override
  CategorySearchState build() => const CategorySearchState(
    '测试听友',
    selected: PlatformSearchKind.users,
    pages: {
      PlatformSearchKind.users: CategorySearchSlice(
        more: false,
        items: [
          PlatformSearchHit(
            kind: PlatformSearchKind.users,
            id: '54321',
            title: '测试听友',
            subtitle: '酷狗 ID：54321 · 粉丝 18',
            kugouUser: _user,
          ),
        ],
      ),
    },
  );
}

class _Social extends KugouSocialRepository {
  _Social()
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            client: MockClient(
              (_) async => throw StateError('Unexpected HTTP'),
            ),
            currentIdentity: () => _owner,
            device: () async => {'mid': 'mid', 'uuid': 'uuid', 'dfid': 'dfid'},
          ),
        ),
      );

  int follows = 0, sent = 0;
  @override
  Future<KugouSocialProfile> setFollowing(
    PlatformSession owner,
    String target,
    bool follow,
  ) async {
    follows++;
    return KugouSocialProfile(_user, {'relation': follow ? 1 : 0});
  }

  @override
  Future<NoticeTarget> conversation(
    PlatformSession owner,
    KugouContact peer, {
    NoticeTarget? existing,
  }) async => _target;

  @override
  Future<List<KugouNoticeChatMessage>> chat(
    PlatformSession owner,
    NoticeTarget target, {
    String before = '',
  }) async => parseKugouNoticeHistory({
    'status': 1,
    'list': [
      {
        'msgid': 1,
        'uid': 54321,
        'addtime': 10,
        'message': {'msgtype': 801, 'alert': '一起来听歌吧 🎵'},
      },
      {
        'msgid': 2,
        'uid': 54321,
        'addtime': 11,
        'message': {
          'msgtype': 803,
          'duration': 3,
          'url': 'http://voicemsg.bssdlbig.kugou.com/fixture.m4a',
        },
      },
    ],
  });

  @override
  Future<String> send(
    PlatformSession owner,
    NoticeTarget target,
    String text,
  ) async {
    sent++;
    return '300';
  }
}

void main() {
  setUpAll(initialize151QA);
  setUpAll(initializeUiFixCapture);
  for (final dark in [false, true]) {
    testWidgets('Kugou search follows from real result row dark=$dark', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final host = BetaBottomSearchHost(
        location: '/music',
        openMusicSearch: () {},
      );
      addTearDown(host.dispose);
      final social = _Social();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            musicSearchControllerProvider.overrideWith(_Search.new),
            categorySearchProvider.overrideWith(_Categories.new),
            kugouSocialRepositoryProvider.overrideWithValue(social),
          ],
          child: MaterialApp(
            theme: theme152(dark).copyWith(
              textTheme: theme152(dark).textTheme.apply(fontFamily: 'UiFixCJK'),
              primaryTextTheme: theme152(
                dark,
              ).primaryTextTheme.apply(fontFamily: 'UiFixCJK'),
            ),
            builder: (context, child) => BetaBottomSearchScope(
              host: host,
              child: RepaintBoundary(key: uiFixCaptureKey, child: child!),
            ),
            home: Scaffold(
              backgroundColor: theme152(dark).colorScheme.surface,
              body: const BetaCategorySearchResults(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('search-kind-users')), findsOneWidget);
      expect(find.text('酷狗 ID：54321 · 粉丝 18'), findsOneWidget);
      await tester.tap(find.text('关注'));
      await tester.pumpAndSettle();
      expect(social.follows, 1);
      expect(find.text('已关注'), findsOneWidget);
      await captureUiFix(tester, '135-search-${dark ? 'dark' : 'light'}');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('Kugou chat sends emoji and renders voice dark=$dark', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final host = BetaBottomSearchHost(
        location: '/music/me',
        openMusicSearch: () {},
      );
      addTearDown(host.dispose);
      final social = _Social();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
            kugouSocialRepositoryProvider.overrideWithValue(social),
          ],
          child: MaterialApp(
            theme: theme152(dark).copyWith(
              textTheme: theme152(dark).textTheme.apply(fontFamily: 'UiFixCJK'),
              primaryTextTheme: theme152(
                dark,
              ).primaryTextTheme.apply(fontFamily: 'UiFixCJK'),
            ),
            builder: (context, child) => BetaBottomSearchScope(
              host: host,
              child: RepaintBoundary(key: uiFixCaptureKey, child: child!),
            ),
            home: const KugouPrivateChat(_owner, _user),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 秒语音'), findsOneWidget);
      expect(find.byTooltip('录制语音'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '你好 ');
      await tester.tap(find.byTooltip('表情'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('微笑'));
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '你好 [/微笑]');
      await captureUiFix(tester, '135-chat-${dark ? 'dark' : 'light'}');
      await tester.tap(find.byTooltip('发送'));
      await tester.pumpAndSettle();
      expect(social.sent, 1);
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              widget.textSpan?.toPlainText(includePlaceholders: false) == '你好 ',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
