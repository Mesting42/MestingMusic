import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/netease/netease_connection_models.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_page.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/official_footprint.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/official_footprint_providers.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/beta_personal_profile.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_pages.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_login_options_page.dart';
import 'package:mesting_music/features/music_platform/presentation/netease_personal_statistics.dart';
import 'package:mesting_music/features/settings/presentation/haptic_settings_page.dart';
import 'package:mesting_music/features/settings/presentation/settings_page.dart';
import 'package:mesting_music/shared/widgets/apple_settings.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/beta_scroll_behavior.dart';
import 'support/personal_profile_fixture.dart';
import 'support/pump_artwork_ready.dart';
import 'support/release_145_qa.dart';

class _SettingsProfileAccount extends PlatformAccountController {
  _SettingsProfileAccount(this.platform);

  final MusicPlatform platform;

  @override
  Future<PlatformSession?> build() async =>
      PlatformSession(userId: '7001', token: 'fixture', platform: platform);
}

class _TotalSource implements OfficialFootprintSource {
  int calls = 0;
  bool fail = false;
  @override
  Future<int> totalSeconds() async {
    calls++;
    if (fail) throw StateError('Synthetic unavailable');
    return 5610 * 3600 + 120;
  }

  @override
  Future<OfficialListenPeriod> currentWeek() async =>
      throw UnimplementedError();
  @override
  Future<OfficialListenPeriod> currentMonth() async =>
      throw UnimplementedError();
  @override
  Future<OfficialListenPeriod> history(String month) async =>
      throw UnimplementedError();
}

/// The account badge is intentionally continuous; bound settling without
/// disabling the motion that the scroll/action cases are exercising.
Future<void> settle188(WidgetTester tester) async {
  for (var frame = 0; frame < 12; frame++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(initialize145QA);
  Future<void> mount(
    WidgetTester tester,
    PersonalProfileFixture fixture,
    Widget child, {
    bool dark = false,
    bool narrow = false,
    bool disableAnimations = true,
  }) async {
    final host = BetaBottomSearchHost(
      location: '/profile',
      openMusicSearch: () {},
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(narrow ? 320 : 390, 844);
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 34);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 34);
    addTearDown(tester.view.reset);
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      host.dispose();
      await fixture.dispose();
    });
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fixture.container,
        child: MaterialApp(
          theme: theme145(dark),
          scrollBehavior: const BetaScrollBehavior(),
          builder: (context, child) => capture145Builder(
            context,
            MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: disableAnimations,
                textScaler: TextScaler.linear(narrow ? 1.3 : 1),
              ),
              child: child!,
            ),
          ),
          home: BetaBottomSearchScope(
            host: host,
            child: Scaffold(body: child),
          ),
        ),
      ),
    );
    await pumpArtworkReady(tester);
    await settle188(tester);
  }

  testWidgets('Kugou profile shortcuts use three identical dividers', (
    tester,
  ) async {
    final fixture = await PersonalProfileFixture.create();
    await mount(
      tester,
      fixture,
      KugouSocialShortcuts(
        const PlatformSession(
          userId: '7001',
          token: 'fixture',
          platform: MusicPlatform.kugou,
        ),
        onSign: () {},
      ),
    );
    final dividers = tester
        .widgetList<Divider>(
          find.descendant(
            of: find.byType(KugouSocialShortcuts),
            matching: find.byType(Divider),
          ),
        )
        .toList();
    expect(dividers, hasLength(3));
    expect(dividers.last.color, dividers.first.color);
    expect(dividers.last.indent, dividers.first.indent);
    expect(dividers.last.endIndent, dividers.first.endIndent);
    expect(dividers.last.thickness, dividers.first.thickness);
  });

  testWidgets(
    'My account menu dispatches the destination on selection',
    (tester) async {
      final fixture = await PersonalProfileFixture.create(
        accountFactory: () => _SettingsProfileAccount(MusicPlatform.netease),
      );
      await mount(
        tester,
        fixture,
        const BetaPersonalProfile(),
        disableAnimations: false,
      );
      await tester.tap(find.bySemanticsLabel('账号选项').first);
      await settle188(tester);
      expect(find.byType(BetaLiquidMenu), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(BetaLiquidMenu),
          matching: find.text('设置'),
        ),
        findsNothing,
      );
      final action = find.text('切换音乐平台').hitTestable();
      expect(action, findsOneWidget);
      await tester.tap(action);
      // Only the next route's first frame is allowed here, not a close spring.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      final destination = find.byType(MusicPlatformSwitchPage);
      expect(destination, findsOneWidget);
      final transition = ModalRoute.of(tester.element(destination))!.animation!;
      expect(transition.status, AnimationStatus.forward);
      expect(transition.value, greaterThan(0));
      expect(find.byType(BetaLiquidMenu), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final platform in [MusicPlatform.netease, MusicPlatform.kugou]) {
    testWidgets('${platform.name} My opens the embedded settings section', (
      tester,
    ) async {
      final fixture = await PersonalProfileFixture.create(
        accountFactory: () => _SettingsProfileAccount(platform),
      );
      await mount(
        tester,
        fixture,
        const BetaPersonalProfile(openSettings: true),
      );
      expect(find.byType(SettingsPage), findsNothing);
      expect(find.byType(SettingsSectionsSliver), findsOneWidget);
      expect(find.text('设置').hitTestable(), findsOneWidget);
      expect(find.text('装扮').hitTestable(), findsOneWidget);
      final groups = find.descendant(
        of: find.byType(SettingsSectionsSliver),
        matching: find.byType(AppleSettingsGroup),
      );
      final colors = Theme.of(tester.element(groups.first)).colorScheme;
      expect(colors.surface, Colors.white);
      expect(colors.surfaceContainerLow, const Color(0xfff5f5f7));
      final backdrop = find.ancestor(
        of: find.byType(SettingsSectionsSliver),
        matching: find.byWidgetPredicate(
          (widget) => widget is ColoredBox && widget.color == Colors.white,
        ),
      );
      expect(backdrop, findsWidgets);
      final haptics = find.byKey(const ValueKey('settings-haptics'));
      await tester.ensureVisible(haptics);
      await tester.tap(haptics);
      await settle188(tester);
      expect(find.byType(HapticSettingsPage), findsOneWidget);
      Navigator.of(tester.element(find.byType(HapticSettingsPage))).pop();
      await settle188(tester);
      final storage = find.byKey(const ValueKey('settings-storage-management'));
      await tester.scrollUntilVisible(
        storage,
        280,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(storage), alignment: .4);
      await tester.pump();
      expect(storage.hitTestable(), findsOneWidget);
      final developer = find.byKey(
        const ValueKey('settings-developer-options'),
      );
      await tester.scrollUntilVisible(
        developer,
        220,
        scrollable: find.byType(Scrollable).first,
      );
      await Scrollable.ensureVisible(tester.element(developer), alignment: .4);
      await tester.pump();
      expect(find.text('连接与播放诊断'), findsNothing);
      expect(find.text('流畅度诊断'), findsNothing);
      await tester.tap(developer);
      await settle188(tester);
      expect(find.text('连接与播放诊断').hitTestable(), findsOneWidget);
      expect(find.text('流畅度诊断').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-qishui-signer')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final dark in [false, true]) {
    testWidgets(
      'My shows official metrics and two rows of account shortcuts dark=$dark',
      (tester) async {
        final source = _TotalSource();
        final fixture = await PersonalProfileFixture.create(
          footprintSource: source,
        );
        await mount(tester, fixture, const BetaPersonalProfile(), dark: dark);
        expect(find.text('674 首喜欢  ·  5 个歌单'), findsNothing);
        expect(find.text('9 关注'), findsOneWidget);
        expect(find.text('4 粉丝'), findsOneWidget);
        expect(find.text('5610 小时'), findsOneWidget);
        expect(find.text('Lv.9'), findsOneWidget);
        final recent = tester.getCenter(find.text('最近'));
        final downloaded = tester.getCenter(find.text('已下载'));
        final signIn = tester.getCenter(find.text('签到'));
        final membership = tester.getCenter(find.text('会员'));
        expect(recent.dy, downloaded.dy);
        expect(signIn.dy, membership.dy);
        expect(recent.dy, lessThan(signIn.dy));
        final metricYs = [
          for (final id in ['following', 'followers', 'level', 'duration'])
            tester.getCenter(find.byKey(ValueKey('netease-personal-$id'))).dy,
        ];
        expect(metricYs.toSet().length, 1);
        expect(source.calls, 1);
        source.fail = true;
        await fixture.container
            .read(officialFootprintReaderProvider)!
            .refreshTotalOnly();
        await settle188(tester);
        expect(find.text('5610 小时'), findsOneWidget);
        expect(
          find.byTooltip('官方总时长 5610 小时 2 分钟，刷新失败，保留上次结果'),
          findsOneWidget,
        );
        await capture145UI(tester, 'my-${dark ? 'dark' : 'light'}');
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'missing or mismatched account totals never become zero or another owner',
    (tester) async {
      final source = _TotalSource()..fail = true;
      final fixture = await PersonalProfileFixture.create(
        footprintSource: source,
        personalStats: const NeteasePersonalStats(
          following: 123,
          followers: 456,
          ownerId: 'netease:other',
        ),
      );
      await mount(
        tester,
        fixture,
        NeteasePersonalStatistics(
          session: fixture.container.read(platformAccountProvider).value!,
        ),
        narrow: true,
      );
      expect(find.text('— 关注'), findsOneWidget);
      expect(find.text('— 粉丝'), findsOneWidget);
      expect(find.text('— 小时'), findsOneWidget);
      expect(find.text('123 关注'), findsNothing);
      expect(find.text('0 小时'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final narrow in [false, true]) {
    testWidgets(
      'four resource actions remain one accessible row narrow=$narrow',
      (tester) async {
        final fixture = await PersonalProfileFixture.create();
        var downloads = 0;
        await mount(
          tester,
          fixture,
          SafeArea(
            child: Column(
              children: [
                const SizedBox(height: 40),
                NeteaseResourceActions(
                  item: const NeteaseItem(
                    id: '123',
                    name: '测试歌单',
                    kind: NeteaseEntity.playlist,
                  ),
                  showDownload: true,
                  onDownload: () => downloads++,
                ),
              ],
            ),
          ),
          dark: narrow,
          narrow: narrow,
        );
        final actions = ['save', 'more', 'comments', 'download'];
        final rects = [
          for (final id in actions)
            tester.getRect(find.byKey(ValueKey('resource-action-$id'))),
        ];
        expect(rects.map((r) => r.top).toSet().length, 1);
        expect(rects.every((r) => r.width >= 44 && r.height >= 44), true);
        expect(find.byTooltip('更多相关功能'), findsOneWidget);
        expect(find.byTooltip('歌单评论'), findsOneWidget);
        await tester.tap(
          find.byKey(const ValueKey('resource-action-download')),
        );
        await settle188(tester);
        expect(downloads, 1);
        await tester.tap(find.byKey(const ValueKey('resource-action-save')));
        await settle188(tester);
        expect(find.text('已收藏'), findsOneWidget);
        expect(
          tester
              .widget<BetaGlassButton>(
                find.byKey(const ValueKey('resource-action-save')),
              )
              .label,
          '取消收藏',
        );
        await capture145UI(
          tester,
          narrow ? 'actions-dark-narrow' : 'actions-light',
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
