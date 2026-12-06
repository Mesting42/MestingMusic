import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/data/playback_quality_catalog.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_quality_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_membership_page.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_options.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_quality_button.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';
import 'package:mesting_music/shared/widgets/music_notice.dart';
import 'repair271_membership_test.dart'
    show Account271, MemberRepository271, nativeMember271;
import 'support/release_144_qa.dart';

const _track = Track(
  id: 'netease_7',
  title: '测试歌曲',
  artist: '',
  album: '',
  duration: Duration(minutes: 3),
  audioAsset: 'https://fixture.invalid/song',
  coverAsset: '',
  lyricsAsset: '',
  source: TrackSource.netease,
  audioOrigin: AudioOrigin(AudioOrigin.netease, '7'),
  playbackQuality: '320',
);
const _captureKey = ValueKey('release154-capture');

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tester.takeException(), isNull);
}

Future<void> _capture(WidgetTester tester, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_154')) return;
  final future = tester
      .renderObject<RenderRepaintBoundary>(find.byKey(_captureKey))
      .toImage();
  await tester.runAsync(() async {
    final image = await future;
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File(
      'D:/AnLi/.codex-artifacts/2026-11-16-repair271/ui/$name.png',
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize144QA);
  for (final dark in [false, true]) {
    testWidgets('official member card and confirmed local fallback $dark', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final repo = MemberRepository271(nativeMember271());
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          platformAccountProvider.overrideWith(Account271.new),
          neteaseMusicRepositoryProvider.overrideWithValue(repo),
          neteaseLocalSvipProvider.overrideWith((_) => true),
        ],
      );
      await container.read(platformAccountProvider.future);
      final host = BetaBottomSearchHost(
        location: '/member',
        openMusicSearch: () {},
      );
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        host.dispose();
        container.dispose();
      });
      final calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.mesting.music/netease_creator'),
        (call) async {
          calls.add(call.method);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          const MethodChannel('com.mesting.music/netease_creator'),
          null,
        ),
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: LiquidGlassWidgets.wrap(
            brightnessResolver: Theme.maybeBrightnessOf,
            adaptiveQuality: false,
            child: MaterialApp(
              theme: theme144(dark),
              builder: (context, child) => RepaintBoundary(
                key: _captureKey,
                child: BetaBottomSearchScope(host: host, child: child!),
              ),
              home: const NeteaseMembershipPage(),
            ),
          ),
        ),
      );
      await _frames(tester);
      expect(find.text('VIP'), findsOneWidget);
      expect(find.text('至尊SVIP'), findsNothing);
      expect(find.text('会员等级 Lv.6'), findsOneWidget);
      expect(find.text('有效期至 2030 年 12 月 16 日'), findsOneWidget);
      await _capture(tester, 'official-vip-$dark');
      await tester.tap(find.text('查看网易云官方会员权益'));
      await tester.pump();
      expect(calls, ['membership']);
      repo.payload = nativeMember271(svip: 300);
      container.invalidate(neteaseOfficialMembershipProvider);
      await _frames(tester);
      expect(find.text('SVIP'), findsOneWidget);
      expect(find.text('VIP'), findsNothing);
      await _capture(tester, 'official-svip-$dark');
      repo.payload = nativeMember271(vip: 0);
      container.invalidate(neteaseOfficialMembershipProvider);
      await _frames(tester);
      expect(find.text('当前账号未开通网易云官方会员'), findsOneWidget);
      expect(find.text('至尊SVIP'), findsOneWidget);
      repo.payload = {'code': 200, 'data': {}};
      container.invalidate(neteaseOfficialMembershipProvider);
      await _frames(tester);
      expect(find.text('暂未确认网易云官方会员状态'), findsOneWidget);
      expect(find.text('至尊SVIP'), findsNothing);
      await _capture(tester, 'membership-unknown-$dark');
    });

    testWidgets(
      'premium resource tiers stay visible and prompt for official membership $dark',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});
        final repo = MemberRepository271(nativeMember271(vip: 0));
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(
              await SharedPreferences.getInstance(),
            ),
            platformAccountProvider.overrideWith(Account271.new),
            neteaseMusicRepositoryProvider.overrideWithValue(repo),
            currentTrackProvider.overrideWith((_) => _track),
            platformPlaybackQualitiesProvider(_track).overrideWith(
              (_) async => VerifiedPlaybackQualities(
                _track,
                {PlatformAudioQuality.high: _track},
                current: () => true,
                candidates: {
                  PlatformAudioQuality.high,
                  PlatformAudioQuality.lossless,
                  PlatformAudioQuality.hiRes,
                  PlatformAudioQuality.jyEffect,
                },
              ),
            ),
          ],
        );
        await container.read(platformAccountProvider.future);
        var disposed = false;
        addTearDown(() async {
          if (!disposed) {
            await tester.pumpWidget(const SizedBox());
            container.dispose();
          }
        });
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: LiquidGlassWidgets.wrap(
              brightnessResolver: Theme.maybeBrightnessOf,
              adaptiveQuality: false,
              child: MaterialApp(
                theme: theme144(dark),
                builder: (context, child) =>
                    RepaintBoundary(key: _captureKey, child: child!),
                home: Scaffold(
                  body: Consumer(
                    builder: (context, ref, _) => TextButton(
                      onPressed: () => showPlatformQualityPicker(context, ref),
                      child: const Text('选择音质'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('选择音质'));
        await _frames(tester);
        expect(
          find.byKey(const ValueKey('quality-option-flac')),
          findsOneWidget,
        );
        expect(find.text('高清环绕声  VIP'), findsOneWidget);
        expect(find.text('Hi-Res  VIP'), findsOneWidget);
        await _capture(tester, 'official-quality-$dark');
        await tester.tap(find.byKey(const ValueKey('quality-option-flac')));
        await _frames(tester);
        expect(find.text('请开通网易云官方 VIP 后使用该音质'), findsOneWidget);
        expect(repo.reads, 1);
        await _capture(tester, 'official-quality-prompt-$dark');
        await tester.tap(find.text('取消'));
        await _frames(tester);
        repo.payload = nativeMember271();
        await tester.tap(find.byKey(const ValueKey('quality-option-flac')));
        await _frames(tester);
        expect(find.text('请开通网易云官方 VIP 后使用该音质'), findsNothing);
        expect(find.text('网易云暂未提供此歌曲的该档音质'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));
        await _frames(tester);
        await tester.pumpWidget(const SizedBox());
        container.dispose();
        disposed = true;
      },
    );

    for (final full in [false, true]) {
      testWidgets(
        'notice retains full material while entering and exiting $dark full=$full',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = const Size(390, 844);
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({});
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                sharedPreferencesProvider.overrideWithValue(
                  await SharedPreferences.getInstance(),
                ),
              ],
              child: LiquidGlassWidgets.wrap(
                brightnessResolver: Theme.maybeBrightnessOf,
                adaptiveQuality: false,
                child: GlassRenderingModeScope(
                  mode: full
                      ? GlassRenderingMode.fullGlass
                      : GlassRenderingMode.performance,
                  child: MaterialApp(
                    theme: theme144(dark),
                    builder: (context, child) =>
                        RepaintBoundary(key: _captureKey, child: child!),
                    home: Scaffold(
                      body: Builder(
                        builder: (context) => Stack(
                          children: [
                            Align(
                              alignment: Alignment.topCenter,
                              child: Padding(
                                padding: const EdgeInsets.only(top: 23),
                                child: Text(
                                  '下载管理',
                                  style: TextStyle(
                                    fontSize: 24,
                                    color: dark ? Colors.white : Colors.black,
                                  ),
                                ),
                              ),
                            ),
                            Center(
                              child: TextButton(
                                onPressed: () => showMusicNotice(
                                  context,
                                  icon: Icons.check_rounded,
                                  title: '已删除',
                                  message: '',
                                ),
                                child: const Text('删除'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.tap(find.text('删除'));
          await tester.pump();
          final notice = find.byKey(const ValueKey('apple-status-notice'));
          for (final (elapsed, name) in [
            (0, 'enter-0'),
            (60, 'enter-60'),
            (120, 'enter-180'),
            (80, 'steady'),
          ]) {
            await tester.pump(Duration(milliseconds: elapsed));
            expect(notice, findsOneWidget);
            expect(
              find.ancestor(of: notice, matching: find.byType(FadeTransition)),
              findsNothing,
            );
            await _capture(tester, 'notice-$name-$dark-full-$full');
          }
          await tester.pump(const Duration(milliseconds: 2370));
          await tester.pump(const Duration(milliseconds: 70));
          expect(notice, findsOneWidget);
          await _capture(tester, 'notice-exit-$dark-full-$full');
          await tester.pump(const Duration(milliseconds: 200));
          expect(notice, findsNothing);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        },
      );
    }
  }
}
