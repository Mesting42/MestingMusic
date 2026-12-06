import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/immersive_lyrics.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_content.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_composer.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_app_icon.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_login_options_page.dart';
import 'package:mesting_music/features/lyrics/presentation/lyric_display_settings.dart';
import 'package:mesting_music/features/themes/personal_style.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/beta_anchored_menu.dart';
import 'package:mesting_music/shared/widgets/collection_play_all_button.dart';

const _track = Track(
  id: 'instrumental',
  title: '钢琴独奏',
  artist: '',
  album: '',
  duration: Duration(minutes: 2),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
);
const _owner = PlatformSession(
  userId: '211',
  token: 'test-only',
  platform: MusicPlatform.netease,
);

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  testWidgets('instrumental sentinel is centered in the lyrics viewport', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    const viewport = ValueKey('instrumental-viewport');
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          currentTrackProvider.overrideWithValue(_track),
          positionProvider.overrideWith(
            (_) => Stream.value(const Duration(seconds: 20)),
          ),
          currentTimedLyricsProvider.overrideWith(
            (_) async => const LyricsDocument(
              isSynced: true,
              lines: [LyricsLine(time: Duration.zero, text: '纯音乐，请欣赏')],
            ),
          ),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                key: viewport,
                width: 430,
                height: 310,
                child: ImmersiveLyrics(referenceDesign: true),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getCenter(find.text('纯音乐，请欣赏')),
      tester.getCenter(find.byKey(viewport)),
    );
    expect(find.byType(ListView), findsNothing);
  });

  testWidgets(
    'filter expands from the same slot and returns the trigger',
    (tester) async {
      const control = ValueKey('anchored-filter');
      var selected = '默认顺序';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, redraw) => Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: BetaAnchoredMenu<String>(
                    key: control,
                    tooltip: '歌单排序',
                    value: selected,
                    values: const ['默认顺序', '按名称'],
                    label: (value) => value,
                    onSelected: (value) => redraw(() => selected = value),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final source = tester.getRect(find.byKey(control));
      await tester.tap(find.byKey(control));
      await tester.pumpAndSettle();
      final first = find.text('默认顺序').hitTestable();
      expect(first, findsOneWidget);
      expect(tester.getCenter(first).dy, closeTo(source.center.dy, 2));
      await tester.tap(find.text('按名称').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('beta-menu-morph-field')), findsNothing);
      expect(find.text('按名称'), findsOneWidget);
      expect(tester.getRect(find.byKey(control)).top, source.top);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('lyric size saves to the intended presentation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
    addTearDown(container.dispose);
    final controller = container.read(personalStyleProvider.notifier);
    await tester.runAsync(() => controller.change({'lyricSize': 24}));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: Scaffold(body: LyricDisplaySettings())),
      ),
    );
    final slider = tester.widget<GlassSlider>(find.byType(GlassSlider));
    expect(slider.thumbRadius, 11);
    expect(slider.trackHeight, 4);
    expect(slider.divisions, 20);
    slider.onChanged!(32);
    slider.onChangeEnd!(32);
    await tester.pumpAndSettle();
    final saved = container.read(personalStyleProvider);
    expect(saved.forDesktopLyrics(DesktopLyricTarget.sidebar).lyricSize, 32);
    expect(saved.forDesktopLyrics(DesktopLyricTarget.player).lyricSize, 24);
  });

  testWidgets('playlist dropdown changes order without starting playback', (
    tester,
  ) async {
    PlaybackOrder? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: PlaylistSongToolbar(
              onPlayWithOrder: (order) => selected = order,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('playlist-play-order')));
    await tester.pumpAndSettle();
    expect(find.text('播放顺序'), findsOneWidget);
    expect(find.text('循环方式'), findsOneWidget);
    await tester.tap(find.text('随机播放'));
    await tester.pump();
    await tester.tap(find.text('列表循环'));
    await tester.pump();
    expect(selected, isNull);
    await tester.tapAt(const Offset(10, 560));
    await tester.pumpAndSettle();
    await tester.tap(find.text('播放全部'));
    expect(selected?.shuffle, isTrue);
    expect(selected?.repeat, PlaybackRepeat.all);
  });

  testWidgets(
    'switch page places current logout after both platform marks',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWithBuild((_, _) => _owner),
          ],
          child: const MaterialApp(home: MusicPlatformSwitchPage()),
        ),
      );
      await tester.pumpAndSettle();
      final logout = find.byKey(const ValueKey('platform-switch-sign-out'));
      expect(find.byType(PlatformSwitchMark), findsNWidgets(3));
      for (final name in ['酷狗音乐', '汽水音乐']) {
        expect(
          tester.getTopLeft(logout).dy,
          greaterThan(tester.getBottomLeft(find.text(name)).dy),
        );
      }
      await tester.tap(logout);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('退出登录？'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(logout, findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'room chat smile is inside the field and the second tab inserts a face',
    (tester) async {
      final text = TextEditingController(text: '前后')
        ..selection = const TextSelection.collapsed(offset: 1);
      addTearDown(text.dispose);
      tester.view.physicalSize = const Size(390, 750);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: KugouChatComposer(
                roomStyle: true,
                controller: text,
                sending: false,
                keyboardVisible: false,
                hintText: '我来说说',
                onSend: () {},
              ),
            ),
          ),
        ),
      );
      final smile = find.byTooltip('表情');
      expect(
        tester
            .getRect(find.byType(TextField))
            .contains(tester.getCenter(smile)),
        isTrue,
      );
      await tester.tap(smile);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('kugou-room-emoji-page-0')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('kugou-room-emoji-page-1')));
      await tester.pumpAndSettle();
      final grid = find.byType(GridView).hitTestable();
      expect(grid, findsOneWidget);
      final last = find.byTooltip(KugouChatContent.emojiNames.last);
      for (
        var turn = 0;
        turn < 8 && last.hitTestable().evaluate().isEmpty;
        turn++
      ) {
        await tester.drag(grid, const Offset(0, -205));
        await tester.pumpAndSettle();
      }
      expect(last.hitTestable(), findsOneWidget);
      await tester.tap(last.hitTestable());
      expect(text.text, '前[/${KugouChatContent.emojiNames.last}]后');
    },
  );
}
