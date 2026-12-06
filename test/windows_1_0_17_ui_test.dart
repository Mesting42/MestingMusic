import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:mesting_music/app/windows/desktop_glass.dart';
import 'package:mesting_music/app/windows/desktop_window_chrome.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/auth/presentation/beta_welcome_page.dart';
import 'package:mesting_music/features/auth/presentation/entry_glass.dart';
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/downloads/audio_downloads_page.dart';
import 'package:mesting_music/features/legal/presentation/disclaimer_dialog.dart';
import 'package:mesting_music/features/music_platform/data/last_platform_login.dart';
import 'package:mesting_music/features/music_platform/domain/platform_regions.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_profile_provider.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_profile_edit_page.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/release_151_qa.dart';

const _windows = TargetPlatformVariant({TargetPlatform.windows});
const _owner = PlatformSession(
  userId: 'fixture',
  token: 'fixture',
  nickname: '梅斯特林',
  platform: MusicPlatform.netease,
);

class _Account extends PlatformAccountController {
  _Account(this.value);
  final PlatformSession? value;
  @override
  Future<PlatformSession?> build() async => value;
}

Future<SharedPreferences> _preferences() {
  SharedPreferences.setMockInitialValues({
    userAgreementAcceptedPreferenceKey: true,
    privacyPolicyAcceptedPreferenceKey: true,
  });
  return SharedPreferences.getInstance();
}

Widget _app(Widget home, {bool dark = false, bool chrome = false}) =>
    MaterialApp(
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: theme151(dark),
      builder: (_, child) => capture151Builder(
        chrome
            ? DesktopWindowChrome(
                integrated: true,
                style: DesktopCaptionStyle.windows,
                child: child!,
              )
            : child!,
      ),
      home: chrome ? null : home,
      onGenerateRoute: chrome ? (_) => betaLoginRoute<void>(home) : null,
    );

void _window(WidgetTester tester, Size size, {double scale = 1}) {
  tester.view.devicePixelRatio = scale;
  tester.view.physicalSize = size * scale;
  addTearDown(tester.view.reset);
}

void main() {
  setUpAll(initialize151QA);

  for (final (hasAccount, dark) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    testWidgets(
      'Windows welcome layouts support last account=$hasAccount dark=$dark',
      (tester) async {
        _window(tester, const Size(1266, 713));
        final preferences = await _preferences();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
              platformAccountProvider.overrideWith(() => _Account(null)),
              lastPlatformLoginProvider.overrideWith(
                (_) async => hasAccount
                    ? (
                        platform: MusicPlatform.netease,
                        ownerId: _owner.ownerId,
                        nickname: _owner.nickname,
                      )
                    : null,
              ),
            ],
            child: _app(const BetaWelcomePage(), dark: dark, chrome: true),
          ),
        );
        await tester.pumpAndSettle();
        final panel = find.byKey(
          ValueKey(
            hasAccount ? 'desktop-welcome-returning' : 'desktop-welcome-first',
          ),
        );
        expect(tester.getSize(panel).width, closeTo(1266 * .85, 1));
        // The backdrop covers the caption area while the controls stay inset.
        final backdrop = find.byType(EntryGlassBackdrop);
        expect(tester.getTopLeft(backdrop).dy, 0);
        expect(tester.getTopLeft(panel).dy, greaterThan(48));
        expect(find.text('继续登录'), hasAccount ? findsOneWidget : findsNothing);
        expect(find.text('酷狗登录'), findsOneWidget);
        expect(find.text('网易云登录'), findsOneWidget);
        expect(find.text('汽水登录'), findsOneWidget);
        final lastMenu = find.byTooltip('上次登录账号选项');
        if (hasAccount) {
          final card = tester.getRect(
            find.byKey(const ValueKey('welcome-last-login')),
          );
          final more = tester.getRect(lastMenu);
          final resume = tester.getRect(
            find.widgetWithText(FilledButton, '继续登录'),
          );
          expect(more.size, const Size.square(42));
          expect(resume.height, more.height);
          expect(resume.width, greaterThan(more.width * 2));
          expect(resume.center.dy, more.center.dy);
          expect(more.right, lessThan(resume.left));
          expect(card.contains(more.topLeft), isTrue);
          expect(card.contains(resume.bottomRight), isTrue);
        }
        if (capture151) {
          final context = tester.element(find.byType(BetaWelcomePage));
          await tester.runAsync(() async {
            await Future.wait([
              precacheImage(
                ResizeImage(
                  const AssetImage('assets/branding/welcome/glass-m.png'),
                  width: hasAccount ? 96 : 154,
                ),
                context,
              ),
              for (final file in [
                'kugou.jpg',
                'netease.jpg',
                'netease-glyph.png',
                'qishui-glyph.png',
              ])
                precacheImage(
                  AssetImage('assets/images/platform-$file'),
                  context,
                ),
            ]);
          });
          await tester.pump();
        }
        await shot151(
          tester,
          hasAccount
              ? (dark ? 'welcome-returning-dark' : 'welcome-returning-light')
              : 'welcome-first-light',
        );
        if (hasAccount) {
          await tester.tap(lastMenu);
          await tester.pumpAndSettle();
          expect(find.text('忘记此账号').hitTestable(), findsOneWidget);
          await tester.tapAt(const Offset(20, 125));
          await tester.pumpAndSettle();
          expect(find.text('忘记此账号'), findsNothing);
          expect(lastMenu.hitTestable(), findsOneWidget);
        }

        tester.view.devicePixelRatio = 1.25;
        tester.view.physicalSize = const Size(690, 620) * 1.25;
        await tester.pumpAndSettle();
        expect(tester.getSize(panel).width, lessThan(690));
        final kugou = find.byKey(const ValueKey('welcome-kugou-login'));
        await tester.ensureVisible(kugou);
        await tester.tap(kugou);
        await tester.pumpAndSettle();
        expect(find.text('微信扫码登录'), findsOneWidget);
        await shot151(tester, 'platform-methods-125dpi');
        await tester.tap(find.text('手机号登录'));
        await tester.pumpAndSettle();
        expect(find.text('获取验证码'), findsOneWidget);
        await shot151(tester, 'platform-sms-125dpi');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: _windows,
    );
  }

  testWidgets(
    'Windows profile and pickers use the compact desktop layout',
    (tester) async {
      _window(tester, const Size(880, 645), scale: 1.25);
      final preferences = await _preferences();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWith(() => _Account(_owner)),
            platformEditableProfileProvider(_owner).overrideWith(
              (_) async => const PlatformProfileInfo(
                '梅斯特林',
                '',
                birthday: '2004-04-02',
                sex: 1,
                province: '广东省',
                city: '深圳市',
              ),
            ),
            musicRegionsProvider.overrideWith(
              (_) async => const [
                MusicRegion('广东省', '44', [(name: '深圳市', code: '4403')]),
              ],
            ),
          ],
          child: _app(
            Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  final ready =
                      ref.watch(platformAccountProvider).value != null;
                  return TextButton(
                    onPressed: ready
                        ? () => openPlatformProfileEditor(context)
                        : null,
                    child: const Text('编辑'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('编辑'));
      await tester.pumpAndSettle();
      double surfaceWidth() => tester
          .getSize(
            find
                .descendant(
                  of: find.byType(Dialog).last,
                  matching: find.byType(DesktopGlass),
                )
                .first,
          )
          .width;
      expect(surfaceWidth(), lessThanOrEqualTo(560));
      expect(find.text('保存资料').hitTestable(), findsOneWidget);
      final avatar = find.byKey(const ValueKey('platform-edit-avatar'));
      final nickname = find.byKey(const ValueKey('platform-edit-nickname'));
      expect(
        tester.getRect(avatar).right,
        lessThan(tester.getRect(nickname).left),
      );
      await shot151(tester, 'profile-light');
      for (final (label, width) in [('生日', 320), ('地区', 348)]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(surfaceWidth(), lessThanOrEqualTo(width));
        await shot151(
          tester,
          label == '生日' ? 'profile-birthday' : 'profile-region',
        );
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
    variant: _windows,
  );

  testWidgets('Windows downloads show distinct table and task controls', (
    tester,
  ) async {
    _window(tester, const Size(1050, 660));
    final preferences = await _preferences();
    final client = MockClient((_) async => throw StateError('network fixture'));
    addTearDown(client.close);
    const song = Track(
      id: 'fixture',
      title: 'Sea Mistt Beat',
      artist: '油壶 / Drift',
      album: 'Flare',
      duration: Duration(seconds: 100),
      audioAsset: '',
      coverAsset: '',
      lyricsAsset: '',
    );
    final manager = AudioDownloadManager(
      client: client,
      resolve: (_) async => throw StateError('network fixture'),
      publish: (_, _, _, _) async => '',
      currentOwner: () => _owner.ownerId,
      directory: () async => Directory.systemTemp,
      persist: (_) async {},
      restored: [
        AudioDownloadTask(
          id: 'paused',
          owner: _owner.ownerId,
          track: song,
          phase: AudioDownloadPhase.paused,
          total: 10000,
          received: 3400,
        ),
        AudioDownloadTask(
          id: 'failed',
          owner: _owner.ownerId,
          track: song,
          phase: AudioDownloadPhase.failed,
          error: '网络连接失败',
        ),
      ],
    );
    addTearDown(manager.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          platformAccountProvider.overrideWith(() => _Account(_owner)),
          audioDownloadManagerProvider.overrideWithValue(manager),
        ],
        child: _app(const AudioDownloadsPage(downloadedOnly: true)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('专辑'), findsOneWidget);
    expect(find.text('播放全部'), findsOneWidget);
    await shot151(tester, 'downloads-library');
    await tester.tap(find.text('下载任务'));
    await tester.pumpAndSettle();
    expect(find.text('进度与状态'), findsOneWidget);
    expect(find.text('下载失败'), findsOneWidget);
    expect(find.byTooltip('继续下载'), findsOneWidget);
    await shot151(tester, 'downloads-tasks');
    await tester.tap(find.byTooltip('取消下载'));
    await tester.pumpAndSettle();
    expect(manager.taskById('paused')!.phase, AudioDownloadPhase.cancelled);
    expect(find.text('已取消'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: _windows);
}
