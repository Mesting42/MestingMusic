import 'dart:async';
import 'dart:ui' show ImageByteFormat, PointerDeviceKind;

import 'package:audio_service/audio_service.dart';
import 'package:flutter/cupertino.dart'
    show CupertinoIcons, CupertinoSlidingSegmentedControl;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart'
    show LiquidGlassSwitch;
import 'package:mesting_music/app/windows/desktop_page_frame.dart';
import 'package:mesting_music/app/windows/desktop_page_motion.dart';
import 'package:mesting_music/app/windows/desktop_glass.dart';
import 'package:mesting_music/app/windows/desktop_profile_layout.dart';
import 'package:mesting_music/app/windows/desktop_search_field.dart';
import 'package:mesting_music/app/windows/desktop_window_chrome.dart';
import 'package:mesting_music/app/windows/windows_music_shell.dart';
import 'package:mesting_music/app/windows/windows_playback_bar.dart';
import 'package:mesting_music/features/player/presentation/nailong_progress.dart';
import 'package:mesting_music/app/windows/windows_playback_dock_material.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/core/audio/playback_preferences.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/cache/playback_disk_storage.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/platform/distribution_channel.dart';
import 'package:mesting_music/features/auth/beta_account_choice.dart';
import 'package:mesting_music/features/experience/presentation/discovery_playlist_showcase.dart';
import 'package:mesting_music/features/experience/presentation/desktop_player_layout.dart';
import 'package:mesting_music/features/experience/presentation/editorial_widgets.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/guest_platform.dart';
import 'package:mesting_music/features/music_platform/data/platform_explore.dart';
import 'package:mesting_music/features/music_platform/data/platform_recommendations.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/full/netease_catalog.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_page.dart';
import 'package:mesting_music/features/music_platform/netease/netease_features_repository.dart';
import 'package:mesting_music/features/music_platform/platform_recommendation_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/desktop_artist_masthead.dart';
import 'package:mesting_music/features/music_platform/presentation/beta_personal_profile.dart';
import 'package:mesting_music/features/music_platform/presentation/library_collection_masthead.dart';
import 'package:mesting_music/features/music_platform/presentation/personal_library_sections.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_avatar.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_search_landing.dart';
import 'package:mesting_music/features/music_platform/presentation/song_actions_sheet.dart';
import 'package:mesting_music/features/music_platform/presentation/song_comments_route.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_mine_widgets.dart';
import 'package:mesting_music/features/player/presentation/music_shell.dart';
import 'package:mesting_music/features/player/presentation/shinchan_progress_walker.dart';
import 'package:mesting_music/features/queue/presentation/beta_playback_queue.dart';
import 'package:mesting_music/features/search/search_providers.dart';
import 'package:mesting_music/features/settings/presentation/settings_page.dart';
import 'package:mesting_music/features/themes/app_theme.dart';
import 'package:mesting_music/features/themes/theme_controller.dart';
import 'package:mesting_music/features/themes/beta_appearance.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/features/themes/music_theme_preset.dart';
import 'package:mesting_music/features/themes/profile_effect_style.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/models/song_list_memory.dart';
import 'package:mesting_music/shared/widgets/artwork_image.dart';
import 'package:mesting_music/shared/widgets/beta_content_insets.dart';
import 'package:mesting_music/shared/widgets/beta_page_motion.dart';
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';
import 'package:mesting_music/shared/widgets/beta_selection_controls.dart';
import 'package:mesting_music/shared/widgets/collection_play_all_button.dart';
import 'package:mesting_music/shared/widgets/collection_track_search.dart';
import 'package:mesting_music/shared/widgets/music_glass_inputs.dart';
import 'package:mesting_music/shared/widgets/song_list_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/personal_profile_fixture.dart';

void main() {
  testWidgets(
    'desktop collection searches its full list without dropping focus',
    (tester) async {
      const preview = Track(
        id: '1',
        title: 'Preview',
        artist: 'Fixture',
        album: '',
        duration: Duration.zero,
        audioAsset: '',
        coverAsset: '',
        lyricsAsset: '',
      );
      const lateTrack = Track(
        id: '2',
        title: 'Rare song',
        artist: 'Fixture',
        album: '',
        duration: Duration.zero,
        audioAsset: '',
        coverAsset: '',
        lyricsAsset: '',
      );
      final pages = Completer<List<Track>>();
      var opens = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: InlineCollectionSearch(
              tracks: const [preview],
              loadAll: () {
                opens++;
                return pages.future;
              },
              builder:
                  (context, field, matches, searching, pending, error, retry) =>
                      Column(
                        children: [
                          field,
                          for (final item in matches) Text(item.title),
                        ],
                      ),
            ),
          ),
        ),
      );
      final field = find.byType(TextField);
      await tester.tap(field);
      await tester.enterText(field, 'rar');
      await tester.pump();
      expect(tester.widget<TextField>(field).focusNode?.hasFocus, isTrue);
      expect(
        tester.widget<TextField>(field).decoration?.focusedBorder,
        InputBorder.none,
      );
      await tester.enterText(field, 'rare');
      pages.complete(const [preview, lateTrack]);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).focusNode?.hasFocus, isTrue);
      expect(find.text('Rare song'), findsOneWidget);
      expect(find.text('Preview'), findsNothing);
      expect(opens, 1);
      await tester.tap(find.byTooltip('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('Preview'), findsOneWidget);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('integrated window controls leave the content viewport intact', (
    tester,
  ) async {
    const channel = MethodChannel('com.mesting.music/window_chrome');
    final messenger = tester.binding.defaultBinaryMessenger;
    final commands = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      commands.add(call.method);
      return call.method == 'toggleMaximize';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    const content = ValueKey('window-contents');
    await tester.pumpWidget(
      const MaterialApp(
        home: DesktopWindowChrome(
          integrated: true,
          child: SizedBox.expand(key: content),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.byKey(content)), Offset.zero);
    final controls = find.byKey(const ValueKey('desktop-window-controls'));
    expect(tester.getTopLeft(controls), const Offset(16, 14));
    final glyphs = find.descendant(of: controls, matching: find.byType(Icon));
    expect(glyphs, findsNothing);
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final maximize = find.bySemanticsLabel('最大化');
    await pointer.addPointer(location: tester.getCenter(maximize));
    await tester.pump(const Duration(seconds: 1));
    expect(glyphs, findsOneWidget);
    expect(find.byIcon(Icons.open_in_full_rounded), findsOneWidget);
    final minimize = find.bySemanticsLabel('最小化');
    await pointer.moveTo(tester.getCenter(minimize));
    await tester.pump();
    expect(glyphs, findsOneWidget);
    expect(find.byIcon(Icons.remove_rounded), findsOneWidget);
    final close = find.bySemanticsLabel('关闭窗口');
    await pointer.moveTo(tester.getCenter(close));
    await tester.pump();
    expect(glyphs, findsOneWidget);
    expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    expect(find.byTooltip('最大化'), findsNothing);
    await tester.tap(maximize);
    await tester.pumpAndSettle();
    expect(commands, contains('toggleMaximize'));
    expect(find.bySemanticsLabel('还原窗口'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('最小化'));
    await tester.tap(find.bySemanticsLabel('关闭窗口'));
    expect(commands, containsAll(['minimize', 'close']));
    await pointer.removePointer();
    await tester.pump();
    expect(glyphs, findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'desktop search uses the full width and keeps a visible caret',
    (tester) async {
      final input = TextEditingController();
      final focus = FocusNode();
      addTearDown(input.dispose);
      addTearDown(focus.dispose);
      String? submitted;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 770,
              child: DesktopSearchField(
                controller: input,
                focus: focus,
                hint: '搜索歌曲、歌手或专辑',
                expanded: true,
                showShortcut: true,
                onSubmitted: (value) => submitted = value,
              ),
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(DesktopSearchField)).width, 770);
      await tester.tap(find.byType(TextField));
      await tester.enterText(find.byType(TextField), '方大同');
      await tester.pump();
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(focus.hasFocus, isTrue);
      expect(field.showCursor, isTrue);
      expect(field.cursorColor.a, 1);
      await tester.tap(find.widgetWithText(FilledButton, '搜索'));
      expect(submitted, '方大同');
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop search preserves warm contents across reentry and refresh',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 760);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      Completer<List<PlatformHotSearchBoard>>? refresh;
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          platformAccountProvider.overrideWith(_NoMusicAccount.new),
          platformHotSearchProvider.overrideWith((ref) async {
            if (refresh case final pending?) return pending.future;
            return [
              PlatformHotSearchBoard('热搜', [
                for (var i = 1; i <= 11; i++) '热搜词 $i',
              ]),
            ];
          }),
          for (final kind in PlatformExploreKind.values)
            platformExploreProvider(kind).overrideWith((ref) async => []),
        ],
      );
      addTearDown(container.dispose);
      final search = container.read(musicSearchControllerProvider.notifier);
      Widget page() => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: PlatformSearchLanding(onSearch: search.rememberRecentSearch),
          ),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      final title = find.text('热门搜索');
      final fullWidthTop = tester.getTopLeft(title);
      expect(find.text('搜索历史'), findsNothing);
      expect(find.text('暂无搜索记录'), findsNothing);
      expect(
        tester.getTopLeft(find.text('热搜词 1')).dy,
        tester.getTopLeft(find.text('热搜词 5')).dy,
      );
      expect(
        tester.getCenter(find.text('换一页')).dy,
        closeTo(tester.getCenter(title).dy, 1),
      );
      await tester.tap(find.text('热搜词 1'));
      await tester.pumpAndSettle();
      expect(find.text('搜索历史'), findsOneWidget);
      expect(tester.getTopLeft(title).dy, greaterThan(fullWidthTop.dy));
      expect(tester.getTopLeft(title).dx, fullWidthTop.dx);
      await tester.tap(find.text('清空'));
      await tester.pumpAndSettle();
      expect(find.text('搜索历史'), findsNothing);
      expect(tester.getTopLeft(title), fullWidthTop);

      await tester.pumpWidget(const SizedBox());
      final empty = refresh = Completer<List<PlatformHotSearchBoard>>();
      await tester.pumpWidget(page());
      await tester.pump();
      expect(find.text('热搜词 1'), findsOneWidget);
      empty.complete([]);
      await tester.pumpAndSettle();
      expect(find.text('热搜词 1'), findsOneWidget);

      final updated = refresh = Completer<List<PlatformHotSearchBoard>>();
      container.invalidate(platformHotSearchProvider);
      await tester.pump();
      expect(find.text('热搜词 1'), findsOneWidget);
      updated.complete([
        PlatformHotSearchBoard('热搜', ['新热搜词']),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('新热搜词'), findsOneWidget);
      expect(find.text('热搜词 1'), findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop tab motion keeps pane state and retargets without moving chrome',
    (tester) async {
      final tab = ValueNotifier(0);
      addTearDown(tab.dispose);
      const sidebar = ValueKey('test-sidebar');
      const dock = ValueKey('test-dock');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                const SizedBox(key: sidebar, width: 150),
                Expanded(
                  child: Column(
                    children: [
                      Expanded(
                        child: ValueListenableBuilder<int>(
                          valueListenable: tab,
                          builder: (context, index, child) =>
                              BetaRootTabViewport(
                                index: index,
                                children: const [
                                  Text('发现内容'),
                                  Text('音乐内容'),
                                  Text('我的内容'),
                                ],
                              ),
                        ),
                      ),
                      const SizedBox(key: dock, height: 44),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      final first = find.text('发现内容', skipOffstage: false);
      final original = tester.element(first);
      final viewport = find.byKey(const ValueKey('desktop-root-tab-viewport'));
      final state = tester.state<BetaRootTabViewportState>(
        find.byType(BetaRootTabViewport),
      );
      final sidebarBounds = tester.getRect(find.byKey(sidebar));
      final dockBounds = tester.getRect(find.byKey(dock));
      tab.value = 1;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      final second = find.text('音乐内容');
      final delta = tester.getTopLeft(second) - tester.getTopLeft(viewport);
      expect(delta.dx, 0);
      expect(delta.dy, allOf(greaterThan(0), lessThan(desktopPageLift)));
      expect(find.text('发现内容'), findsNothing);
      expect(state.paintedIndices, {1});
      tab.value = 2;
      await tester.pump();
      expect(second, findsNothing);
      expect(state.paintedIndices, {2});
      expect(tester.getRect(find.byKey(sidebar)), sidebarBounds);
      expect(tester.getRect(find.byKey(dock)), dockBounds);
      await tester.pumpAndSettle();
      expect(find.text('我的内容'), findsOneWidget);
      expect(find.text('音乐内容'), findsNothing);
      expect(tester.element(first), same(original));
      tab.value = 0;
      await tester.pumpAndSettle();
      expect(tester.element(find.text('发现内容')), same(original));
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop detail transitions cover the previous route until the handoff',
    (tester) async {
      const boundary = ValueKey('desktop-detail-frame');
      const surface = Color(0xff0b1220);
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            theme: ThemeData(
              colorScheme: const ColorScheme.dark(surface: surface),
            ),
            home: Scaffold(
              backgroundColor: const Color(0xfffc1729),
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(
                      context,
                    ).push(betaContentRoute(const Center(child: Text('详情内容')))),
                    child: const Text('打开详情'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final frame = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundary),
      );
      Future<int?> topPixel() => tester.runAsync(() async {
        final image = await frame.toImage();
        try {
          final bytes = await image.toByteData(format: ImageByteFormat.rawRgba);
          return bytes!.getUint32(0);
        } finally {
          image.dispose();
        }
      });
      expect(await topPixel(), 0xfc1729ff);
      await tester.tap(find.text('打开详情'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      expect(await topPixel(), 0x0b1220ff);
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.text('详情内容'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      expect(await topPixel(), 0x0b1220ff);
      await tester.pumpAndSettle();
      expect(await topPixel(), 0xfc1729ff);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop song menu keeps a small text-like target without a circular surface',
    (tester) async {
      const track = Track(
        id: 'desktop-menu-test',
        title: '菜单歌曲',
        artist: '',
        album: '',
        duration: Duration.zero,
        audioAsset: '',
        coverAsset: '',
        lyricsAsset: '',
      );
      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(body: SongActionsButton(track: track)),
          ),
        ),
      );
      final target = find.byTooltip('歌曲操作');
      expect(tester.getSize(target), const Size.square(32));
      final control = tester.widget<IconButton>(
        find.byKey(const ValueKey('song-actions-desktop-menu-test')),
      );
      expect((control.icon as Icon).icon, CupertinoIcons.ellipsis);
      expect(control.style!.backgroundColor!.resolve({}), Colors.transparent);
      expect(
        control.style!.overlayColor!.resolve({WidgetState.hovered}),
        Colors.transparent,
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop artist portrait stays square and reflows at narrow widths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(965, 665);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DesktopArtistMasthead(
              name: '测试歌手',
              portrait: '',
              subtitle: '歌手',
              biography: '这是一段歌手简介。',
              actions: [Text('关注')],
            ),
          ),
        ),
      );
      final portrait = find.byType(ClipRRect);
      final name = find.text('测试歌手');
      expect(tester.getSize(portrait), const Size.square(234));
      expect(
        tester.getTopLeft(name).dx,
        greaterThan(tester.getTopRight(portrait).dx),
      );
      tester.view.physicalSize = const Size(410, 665);
      await tester.pump();
      expect(
        tester.getTopLeft(name).dy,
        greaterThan(tester.getBottomLeft(portrait).dy),
      );
      expect(find.text('关注'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets(
      'Windows profile reflows and retains its actions in ${brightness.name} mode',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1180, 850);
        addTearDown(tester.view.reset);
        const identity = ValueKey('identity');
        const library = ValueKey('library');
        var opens = 0;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: CustomScrollView(
                slivers: [
                  const SliverToBoxAdapter(
                    child: DesktopProfileHeading(actions: []),
                  ),
                  DesktopProfileColumns(
                    identity: QishuiMineHeader(
                      key: identity,
                      nickname: '测试歌手',
                      avatar: '',
                      playlists: const [],
                      following: 12,
                      followers: 8,
                      onAccount: () => opens++,
                      onMembership: () {},
                      onEffects: () {},
                      onSwitchPlatform: () {},
                      onSettings: () {},
                    ),
                    content: const [
                      SliverToBoxAdapter(
                        child: SizedBox(
                          height: 160,
                          child: Align(
                            alignment: Alignment.topLeft,
                            child: Text('我的音乐', key: library),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
        expect(
          tester.getTopLeft(find.byKey(library)).dx,
          greaterThan(tester.getTopRight(find.byKey(identity)).dx),
        );
        final action = find.widgetWithText(TextButton, '账户管理');
        await tester.tap(action);
        expect(opens, 1);
        tester.view.physicalSize = const Size(590, 770);
        await tester.pump();
        expect(
          tester.getTopLeft(find.byKey(library)).dy,
          greaterThan(tester.getBottomLeft(find.byKey(identity)).dy),
        );
        expect(find.text('测试歌手'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
  }

  testWidgets(
    'Windows settings uses one scroll and applies full glass over old preferences',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 680);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        glassRenderingModePreferenceKey: GlassRenderingMode.adaptive.id,
      });
      final prefs = await SharedPreferences.getInstance();
      final audio = _IdleAudioHandler();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          platformAccountProvider.overrideWith(_NoMusicAccount.new),
          audioHandlerProvider.overrideWithValue(audio),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: Scaffold(body: SettingsPage())),
        ),
      );
      await tester.pumpAndSettle();
      for (final (mode, preset) in [
        ('dark', 'classic-dark'),
        ('light', 'classic'),
        ('system', 'classic-system'),
      ]) {
        final choice = find.byKey(ValueKey('desktop-theme-$mode'));
        await tester.tap(choice);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<CupertinoSlidingSegmentedControl<ThemeMode>>(
                find.byType(CupertinoSlidingSegmentedControl<ThemeMode>),
              )
              .groupValue
              ?.name,
          mode,
        );
        expect(prefs.getString(musicThemePreferenceKey), preset);
      }
      for (final label in ['性能版', '动态性能模式', '完整玻璃效果版']) {
        expect(find.text(label), findsNothing);
      }
      for (final hidden in [
        'settings-haptics',
        'settings-notifications',
        'settings-release-history',
        'settings-back',
        'desktop-shell-back',
      ]) {
        expect(find.byKey(ValueKey(hidden)), findsNothing);
      }
      expect(
        container.read(glassRenderingModeProvider),
        GlassRenderingMode.fullGlass,
      );
      await container
          .read(glassRenderingModeProvider.notifier)
          .select(GlassRenderingMode.performance);
      expect(
        container.read(glassRenderingModeProvider),
        GlassRenderingMode.fullGlass,
      );
      final scroll = find.byType(Scrollable);
      expect(scroll, findsOneWidget);
      final position = tester.state<ScrollableState>(scroll).position;
      final platformChoice = find.byKey(const ValueKey('playback-choice-音乐平台'));
      for (final (size, current, next) in [
        (const Size(1080, 680), '酷狗', '网易云'),
        (const Size(500, 570), '网易云', '酷狗'),
      ]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          platformChoice,
          100,
          scrollable: scroll,
        );
        await tester.ensureVisible(platformChoice);
        await tester.pumpAndSettle();
        final field = tester.widget<TextButton>(platformChoice);
        expect(
          field.style!.backgroundColor?.resolve({}),
          isA<Color>().having((color) => color.a, 'opacity', greaterThan(0)),
        );
        await tester.tap(platformChoice);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 40));
        final options = find.byKey(const ValueKey('playback-choice-menu-音乐平台'));
        final panel = find.byKey(const ValueKey('beta13-glass-menu-surface'));
        final triggerOpacity = find
            .ancestor(of: platformChoice, matching: find.byType(Opacity))
            .first;
        expect(tester.widget<Opacity>(triggerOpacity).opacity, 0);
        final startingHeight = tester.getSize(panel).height;
        await tester.pumpAndSettle();
        final fieldBounds = tester.getRect(platformChoice);
        final optionsBounds = tester.getRect(options);
        expect(tester.getSize(panel).height, greaterThan(startingHeight));
        expect(optionsBounds.width, closeTo(fieldBounds.width, 1));
        expect(optionsBounds.left, closeTo(fieldBounds.left, 1));
        expect(
          optionsBounds.top,
          closeTo(fieldBounds.top.clamp(12, size.height), 1),
        );
        final selected = find.widgetWithText(ListTile, current);
        expect(selected, findsOneWidget);
        expect(tester.widget<ListTile>(selected).selected, isTrue);
        expect(
          find.descendant(
            of: selected,
            matching: find.byIcon(Icons.check_rounded),
          ),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(ListTile, next).hitTestable());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 80));
        expect(panel, findsOneWidget);
        expect(tester.widget<Opacity>(triggerOpacity).opacity, 0);
        await tester.pumpAndSettle();
        expect(options, findsNothing);
        expect(tester.widget<Opacity>(triggerOpacity).opacity, 1);
        expect(
          find.descendant(of: platformChoice, matching: find.text(next)),
          findsOneWidget,
        );
      }
      tester.view.physicalSize = const Size(1080, 680);
      await tester.pumpAndSettle();
      final shuffle = find.widgetWithText(BetaSwitchTile, '随机播放');
      final shuffleSwitch = find.descendant(
        of: shuffle,
        matching: find.byType(MusicSwitch),
      );
      await tester.scrollUntilVisible(shuffleSwitch, 240, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: shuffleSwitch,
          matching: find.byType(LiquidGlassSwitch),
        ),
        findsOneWidget,
      );
      await tester.tap(shuffleSwitch);
      await tester.pumpAndSettle();
      expect(audio.playbackOrder.shuffle, isTrue);
      final prepare = find.byKey(const ValueKey('prepareNext'));
      await tester.scrollUntilVisible(prepare, 300, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: prepare, matching: find.byType(LiquidGlassSwitch)),
        findsOneWidget,
      );
      await tester.tap(prepare);
      await tester.pumpAndSettle();
      expect(container.read(playbackPreferencesProvider).prepareNext, isFalse);
      final balance = find.byKey(const ValueKey('balance'));
      await tester.scrollUntilVisible(balance, 240, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: balance, matching: find.byType(LiquidGlassSwitch)),
        findsOneWidget,
      );
      await tester.tap(balance);
      await tester.pumpAndSettle();
      expect(container.read(playbackPreferencesProvider).balance, isTrue);
      expect(
        prefs.getString(PlaybackPreferencesController.key),
        allOf(contains('"prepareNext":false'), contains('"balance":true')),
      );
      tester.view.physicalSize = const Size(500, 570);
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(scroll).position, same(position));
      final account = find.text('账号管理');
      await tester.scrollUntilVisible(account, 240, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(account.hitTestable(), findsOneWidget);
      final download = find.widgetWithText(BetaSwitchTile, '下载歌词');
      await tester.scrollUntilVisible(download, 240, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: download, matching: find.byType(LiquidGlassSwitch)),
        findsOneWidget,
      );
      await tester.tap(
        find.descendant(of: download, matching: find.byType(MusicSwitch)),
      );
      await tester.pumpAndSettle();
      expect(
        container.read(playbackDiskStorageProvider).downloadLyrics,
        isFalse,
      );
      final updates = find.text('关于与更新');
      await tester.scrollUntilVisible(updates, 240, scrollable: scroll);
      await tester.pumpAndSettle();
      expect(updates.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'full-width Windows settings keep Back below the window buttons',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1266, 714);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(
        initialLocation: '/music/settings',
        routes: [
          ShellRoute(
            builder: (context, state, child) =>
                WindowsMusicShell(location: state.uri.path, child: child),
            routes: [
              GoRoute(
                path: '/music/settings',
                builder: (context, state) => const SettingsPage(),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_NoMusicAccount.new),
            audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: buildMestingTheme(musicThemePresetById('classic')),
            builder: (context, child) => Consumer(
              builder: (context, ref, _) => DesktopWindowChrome(
                style: ref.watch(desktopCaptionStyleProvider),
                integrated: true,
                child: child!,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final controls = find.byKey(const ValueKey('desktop-window-controls'));
      final originalControls = tester.getRect(controls);
      final brand = find.text('Mesting Music').first;
      final originalBrandY = tester.getTopLeft(brand).dy;
      final heading = find.descendant(
        of: find.byType(SettingsPage),
        matching: find.text('设置'),
      );
      final originalHeadingY = tester.getTopLeft(heading).dy;
      Finder style(String name) => find.descendant(
        of: find.byKey(const ValueKey('settings-desktop-caption-style')),
        matching: find.text(name),
      );

      await tester.tap(style('Windows'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(controls).right,
        closeTo(tester.view.physicalSize.width - 12, 1),
      );
      expect(tester.getTopLeft(brand).dy, originalBrandY - 34);
      expect(tester.getTopLeft(heading).dy, originalHeadingY);
      final captionButtons = tester.widgetList<IconButton>(
        find.descendant(of: controls, matching: find.byType(IconButton)),
      );
      expect(captionButtons, hasLength(3));
      for (final button in captionButtons) {
        expect(button.style?.backgroundColor?.resolve({}), Colors.transparent);
      }
      expect(prefs.getString('desktop.window.captionStyle'), 'windows');

      await tester.tap(style('macOS'));
      await tester.pumpAndSettle();
      expect(tester.getRect(controls), originalControls);
      expect(tester.getTopLeft(brand).dy, originalBrandY);
      final back = find.byTooltip('返回');
      final dressUp = find.byKey(const ValueKey('theme-gallery-page'));
      final settingsBack = find.byKey(const ValueKey('desktop-shell-back'));
      expect(settingsBack.hitTestable(), findsOneWidget);

      void expectClearHeader() {
        expect(tester.getRect(controls), originalControls);
        expect(back.hitTestable(), findsOneWidget);
        expect(
          tester.getTopLeft(back).dy,
          greaterThan(originalControls.bottom),
        );
      }

      await tester.tap(find.byKey(const ValueKey('settings-theme')));
      await tester.pumpAndSettle();
      expect(dressUp, findsOneWidget);
      expectClearHeader();

      // A second page pushed on the same root navigator needs the same inset.
      await tester.tap(find.byKey(const ValueKey('theme-pack-entry')));
      await tester.pumpAndSettle();
      expectClearHeader();
      tester.view.physicalSize = const Size(500, 405);
      await tester.pumpAndSettle();
      expectClearHeader();
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(dressUp, findsOneWidget);
      expectClearHeader();

      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(dressUp, findsNothing);
      expect(tester.getRect(controls), originalControls);
      final settings = tester.element(find.byType(SettingsPage));
      final root = Navigator.of(settings, rootNavigator: true);
      for (final fromPlayer in [false, true]) {
        root.push(
          songCommentsRoute<void>(
            settings,
            fromPlayer: fromPlayer,
            builder: (_) =>
                const DesktopPageFrame(title: '歌曲评论', child: SizedBox.expand()),
          ),
        );
        await tester.pumpAndSettle();
        expectClearHeader();
        expect(
          tester.getTopLeft(find.text('歌曲评论')).dy,
          greaterThan(originalControls.bottom),
        );
        await tester.tap(back);
        await tester.pumpAndSettle();
      }
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop playback mode applies only the confirmed draft',
    (tester) async {
      final played = <PlaybackOrder>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlaylistSongToolbar(onPlayWithOrder: played.add),
          ),
        ),
      );
      final open = find.byKey(const ValueKey('playlist-play-order'));
      final dialog = find.byKey(const ValueKey('desktop-playback-mode'));
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(dialog, findsOneWidget);
      await tester.tap(find.text('随机播放'));
      await tester.tap(find.text('单曲循环'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      await tester.tap(find.text('播放全部'));
      expect(played, [const PlaybackOrder()]);
      await tester.tap(open);
      await tester.pumpAndSettle();
      await tester.tap(find.text('随机播放'));
      await tester.tap(find.text('列表循环'));
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      expect(played, hasLength(1));
      await tester.tap(find.text('播放全部'));
      expect(
        played.last,
        const PlaybackOrder(shuffle: true, repeat: PlaybackRepeat.all),
      );
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop shell and collection masthead expose one back button',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(
        initialLocation: '/music',
        routes: [
          ShellRoute(
            builder: (_, state, child) =>
                WindowsMusicShell(location: state.uri.toString(), child: child),
            routes: [
              GoRoute(
                path: '/music',
                builder: (context, _) => Center(
                  child: TextButton(
                    onPressed: () => context.push('/music/cloud'),
                    child: const Text('打开云盘'),
                  ),
                ),
              ),
              GoRoute(
                path: '/music/cloud',
                builder: (_, _) => const DesktopPageFrame(
                  title: '音乐云盘',
                  showHeader: false,
                  child: SingleChildScrollView(
                    child: LibraryCollectionMasthead(
                      title: '音乐云盘',
                      cover: '',
                      total: 0,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_NoMusicAccount.new),
            audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();
      final dockMaterial = find.byType(WindowsPlaybackDockMaterial);
      expect(
        tester.widget<WindowsPlaybackDockMaterial>(dockMaterial).sampleBackdrop,
        isTrue,
      );
      await tester.tap(find.text('打开云盘'));
      await tester.pumpAndSettle();
      final back = find.byKey(const ValueKey('desktop-shell-back'));
      expect(find.text('音乐云盘'), findsOneWidget);
      expect(
        tester.widget<WindowsPlaybackDockMaterial>(dockMaterial).sampleBackdrop,
        isFalse,
      );
      expect(
        tester.getBottomLeft(find.byType(DesktopPageFrame)).dy,
        lessThan(tester.getTopLeft(find.byType(WindowsPlaybackBar)).dy),
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1000, 740);
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();
      expect(back, findsOneWidget);
      expect(find.byTooltip('返回'), findsOneWidget);
      expect(
        find.descendant(of: back, matching: find.byTooltip('返回')),
        findsOneWidget,
      );
      await tester.tap(back);
      await tester.pumpAndSettle();
      expect(find.text('打开云盘').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows sidebar retains the library gap and keeps the footer outside the scroll',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1100, 580);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'windows.sidebar.items.v1.netease': [
          'discover',
          'favorites',
          'recent',
          'local',
          'downloads',
          'cloud',
          'fm',
          'daily',
          'charts',
          'premium',
          'newReleases',
          'podcasts',
        ],
      });
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_NoMusicAccount.new),
            activeGuestPlatformProvider.overrideWithValue(
              MusicPlatform.netease,
            ),
            audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
            currentMediaItemProvider.overrideWith((_) => Stream.value(null)),
          ],
          child: const MaterialApp(
            home: WindowsMusicShell(
              location: '/music/settings/sidebar',
              child: SizedBox.expand(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final list = find.byKey(
        const PageStorageKey('windows-sidebar-destinations'),
      );
      final group = find.byKey(
        const ValueKey('windows-sidebar-library-section'),
      );
      final favorites = find.widgetWithText(ListTile, '收藏歌曲');
      final discover = find.widgetWithText(ListTile, '发现');
      final settings = find.widgetWithText(ListTile, '设置');
      expect(settings, findsNothing);
      final account = find.widgetWithText(ListTile, '账户');
      expect(find.widgetWithText(ListTile, '音乐库'), findsNothing);
      expect(tester.getTopLeft(group).dy, tester.getBottomLeft(discover).dy);
      expect(
        tester.getTopLeft(favorites).dy - tester.getBottomLeft(discover).dy,
        greaterThanOrEqualTo(20),
      );
      final footerPosition = tester.getTopLeft(account);
      expect(tester.getBottomLeft(list).dy, lessThan(footerPosition.dy));
      await tester.drag(list, const Offset(0, -410));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(ListTile, '播客热榜').hitTestable(),
        findsOneWidget,
      );
      expect(tester.getTopLeft(account), footerPosition);
      expect(account.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows keeps playback panels reachable at desktop and compact widths',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final audio = _IdleAudioHandler();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_NoMusicAccount.new),
            audioHandlerProvider.overrideWithValue(audio),
            playbackStateProvider.overrideWith((ref) => const Stream.empty()),
            currentMediaItemProvider.overrideWith(
              (ref) => Stream.value(
                const MediaItem(
                  id: 'test-track',
                  title: '测试歌曲 Test Track',
                  artist: 'Mesting 乐队',
                ),
              ),
            ),
            currentMediaRevisionProvider.overrideWith((ref) => Stream.value(0)),
            positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
            durationProvider.overrideWith(
              (ref) => Stream.value(const Duration(minutes: 4)),
            ),
            upcomingQueueProvider.overrideWith((ref) => Stream.value(const [])),
            playbackModeProvider.overrideWith((ref) => const Stream.empty()),
            currentTimedLyricsProvider.overrideWith(
              (ref) async => const LyricsDocument(lines: [], isSynced: false),
            ),
          ],
          child: MaterialApp(
            theme: buildMestingTheme(musicThemePresetById('classic-dark')),
            home: const MusicShell(
              location: '/music/library/view?view=favorites',
              child: _DiscoveryScrollFixture(),
            ),
          ),
        ),
      );

      // The public v1.1.86 Android APK is built with the internal beta UI.
      expect(DistributionChannel.isBeta, isTrue);
      expect(DistributionChannel.packageName, 'com.mesting.music.windows');
      expect(find.byType(WindowsMusicShell), findsOneWidget);
      expect(find.text('Mesting Music'), findsOneWidget);
      expect(find.text('发现'), findsOneWidget);
      expect(find.text('功能'), findsOneWidget);
      expect(
        tester.widget<ListTile>(find.widgetWithText(ListTile, '收藏歌曲')).selected,
        isTrue,
      );
      await tester.pumpAndSettle();
      final songTitle = find.text('测试歌曲 Test Track');
      final artist = find.text('Mesting 乐队');
      final titleStyle = tester
          .renderObject<RenderParagraph>(songTitle)
          .text
          .style!;
      final artistStyle = tester
          .renderObject<RenderParagraph>(artist)
          .text
          .style!;
      expect(titleStyle.fontFamily, 'StageInter');
      expect(titleStyle.fontFamilyFallback, contains('StageSansSC'));
      expect(titleStyle.fontSize, 12.5);
      expect(titleStyle.fontWeight, FontWeight.w600);
      expect(artistStyle.fontSize, 11.5);
      expect(artistStyle.fontWeight, FontWeight.w400);
      final selectedStyle = tester
          .renderObject<RenderParagraph>(find.text('收藏歌曲'))
          .text
          .style!;
      expect(selectedStyle.color, Colors.white);
      expect(selectedStyle.fontSize, 13);
      final playback = find.widgetWithIcon(
        IconButton,
        CupertinoIcons.play_fill,
      );
      expect(
        find.descendant(
          of: find.byType(WindowsPlaybackBar),
          matching: find.byType(WindowsPlaybackDockMaterial),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<IconButton>(playback).style!.backgroundColor!.resolve({}),
        Colors.transparent,
      );
      final progress = find.descendant(
        of: find.byType(WindowsSeekBar),
        matching: find.byType(Slider),
      );
      final progressTheme = tester.widget<SliderTheme>(
        find.ancestor(of: progress, matching: find.byType(SliderTheme)).first,
      );
      expect(progressTheme.data.thumbShape, SliderComponentShape.noThumb);
      expect(progressTheme.data.overlayShape, SliderComponentShape.noOverlay);
      final progressBounds = tester.getRect(progress);
      expect(
        tester.getTopLeft(find.byTooltip('更多歌曲操作')).dx - progressBounds.right,
        closeTo(9, .01),
      );
      await tester.tapAt(progressBounds.center);
      await tester.pumpAndSettle();
      expect(audio.lastSeek?.inSeconds, closeTo(120, 1));
      await tester.tap(playback);
      expect(audio.playToggles, 1);
      expect(find.byTooltip('开启随机播放'), findsNothing);
      await tester.tap(find.byTooltip('播放模式 · 顺序播放'));
      await tester.pumpAndSettle();
      expect(audio.playbackOrder.legacy, PlaybackMode.list);
      expect(find.text('列表循环'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithIcon(IconButton, CupertinoIcons.speaker_3_fill),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('音量'));
      await tester.pumpAndSettle();
      final volume = find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is Semantics && widget.properties.label == '应用音量',
        ),
        matching: find.byType(Slider),
      );
      expect(volume, findsOneWidget);
      final volumeTheme = tester
          .widget<SliderTheme>(
            find.ancestor(of: volume, matching: find.byType(SliderTheme)).first,
          )
          .data;
      expect(volumeTheme.thumbShape, SliderComponentShape.noThumb);
      expect(volumeTheme.overlayShape, SliderComponentShape.noOverlay);
      for (final (level, glyph) in [
        (.34, CupertinoIcons.speaker_1_fill),
        (.35, CupertinoIcons.speaker_2_fill),
        (.70, CupertinoIcons.speaker_3_fill),
      ]) {
        tester.widget<Slider>(volume).onChanged!(level);
        await tester.pumpAndSettle();
        expect(find.widgetWithIcon(IconButton, glyph), findsOneWidget);
      }
      await tester.tap(find.byTooltip('静音'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithIcon(IconButton, CupertinoIcons.speaker_slash_fill),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('取消静音'));
      await tester.pumpAndSettle();
      expect(audio.desktopPlaybackVolume, .70);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      final dock = tester.getRect(find.byType(WindowsPlaybackBar));
      final discovery = find.byKey(const ValueKey('discovery-scroll-fixture'));
      expect(tester.getRect(discovery).bottom, greaterThan(dock.bottom));
      await tester.drag(discovery, const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(find.text('最后一张歌单')).dy, lessThan(dock.top));
      await tester.tap(find.byTooltip('播放列表'));
      await tester.pumpAndSettle();
      expect(find.byType(BetaPlaybackQueue), findsOneWidget);
      await tester.tap(find.byTooltip('歌词'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭歌词'), findsOneWidget);
      expect(find.byType(BetaPlaybackQueue), findsNothing);

      tester.view.physicalSize = const Size(640, 570);
      await tester.pump();
      expect(find.byTooltip('关闭歌词'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byTooltip('关闭歌词'), findsNothing);
      expect(prefs.getString('windows.desktop.inspector'), '');
      expect(discovery, findsOneWidget);
      tester.platformDispatcher.textScaleFactorTestValue = 1.4;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await tester.pumpAndSettle();
      expect(songTitle, findsOneWidget);
      expect(tester.widget<Text>(songTitle).overflow, TextOverflow.ellipsis);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows Qishui uses green selection and independent dock icon states',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);

      for (final (theme, selection, green, neutral) in [
        (
          ThemeData.dark(useMaterial3: true),
          const Color(0xFF103C29),
          const Color(0xFF75EEA0),
          Colors.white,
        ),
        (
          ThemeData.light(useMaterial3: true),
          const Color(0xFFD8F2E3),
          const Color(0xFF18653D),
          ThemeData.light(useMaterial3: true).colorScheme.onSurface,
        ),
      ]) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(theme.brightness),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              platformAccountProvider.overrideWith(_NoMusicAccount.new),
              activeGuestPlatformProvider.overrideWithValue(
                MusicPlatform.qishui,
              ),
              audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
              playbackStateProvider.overrideWith((ref) => const Stream.empty()),
              currentMediaItemProvider.overrideWith(
                (ref) =>
                    Stream.value(const MediaItem(id: 'track', title: '曲目')),
              ),
              currentMediaRevisionProvider.overrideWith(
                (ref) => Stream.value(0),
              ),
              upcomingQueueProvider.overrideWith(
                (ref) => Stream.value(const []),
              ),
              playbackModeProvider.overrideWith((ref) => const Stream.empty()),
              currentTimedLyricsProvider.overrideWith(
                (ref) async => const LyricsDocument(lines: [], isSynced: false),
              ),
            ],
            child: MaterialApp(
              theme: theme,
              home: const WindowsMusicShell(
                location: '/music/recommend',
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final selectedTab = find.widgetWithText(ListTile, '发现');
        expect(tester.widget<ListTile>(selectedTab).selected, isTrue);
        final tileTheme = ListTileTheme.of(tester.element(selectedTab));
        expect(tileTheme.selectedTileColor, selection);
        expect(tileTheme.selectedColor, green);

        IconButton dockButton(IconData icon) => tester.widget<IconButton>(
          find.descendant(
            of: find.byType(WindowsPlaybackBar),
            matching: find.widgetWithIcon(IconButton, icon),
          ),
        );
        Color? foreground(IconData icon) =>
            dockButton(icon).style!.foregroundColor!.resolve({});

        for (final icon in [CupertinoIcons.repeat, CupertinoIcons.ellipsis]) {
          final button = dockButton(icon);
          expect(button.icon, isA<Icon>());
          expect(
            button.style!.backgroundColor!.resolve({}),
            Colors.transparent,
          );
          expect(foreground(icon), green);
        }
        expect(foreground(CupertinoIcons.quote_bubble), neutral);
        expect(foreground(CupertinoIcons.list_bullet), neutral);

        await tester.tap(find.byTooltip('歌词'));
        await tester.pumpAndSettle();
        expect(foreground(CupertinoIcons.quote_bubble), green);
        expect(foreground(CupertinoIcons.list_bullet), neutral);

        await tester.tap(find.byTooltip('播放列表'));
        await tester.pumpAndSettle();
        expect(foreground(CupertinoIcons.quote_bubble), neutral);
        expect(foreground(CupertinoIcons.list_bullet), green);
        expect(tester.takeException(), isNull);
      }
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows compact sidebar keeps a round, centered account avatar',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1080, 650);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final router = GoRouter(
        initialLocation: '/music',
        routes: [
          ShellRoute(
            builder: (_, state, child) =>
                WindowsMusicShell(location: state.uri.path, child: child),
            routes: [
              GoRoute(
                path: '/music',
                builder: (_, _) => const SizedBox.expand(),
              ),
              GoRoute(
                path: '/profile',
                builder: (_, _) => const Center(child: Text('测试个人主页')),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_SidebarAvatarAccount.new),
            audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
          ],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pumpAndSettle();

      final avatar = find.byType(PlatformAvatar);
      final image = find.descendant(
        of: avatar,
        matching: find.byType(ArtworkImage),
      );
      final oval = find.descendant(of: avatar, matching: find.byType(ClipOval));
      expect(tester.widget<ArtworkImage>(image).fit, BoxFit.cover);
      expect(oval, findsOneWidget);

      tester.view.physicalSize = const Size(640, 570);
      await tester.pumpAndSettle();
      final tile = find.ancestor(of: avatar, matching: find.byType(ListTile));
      final compactImage = tester.widget<ArtworkImage>(image);
      expect(tester.getSize(avatar), const Size.square(25));
      expect(tester.getCenter(avatar), tester.getCenter(tile));
      expect(compactImage.fit, BoxFit.cover);
      expect(compactImage.decodeWidth, 25);
      expect(compactImage.decodeHeight, isNull);
      expect(tester.getSize(oval), const Size.square(25));
      expect(tester.widget<ListTile>(tile).onTap, isNotNull);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(router.routeInformationProvider.value.uri.path, '/profile');
      expect(find.text('测试个人主页'), findsOneWidget);
      expect(find.text('切换音乐平台'), findsNothing);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  for (final (platform, color) in [
    (MusicPlatform.netease, const Color(0xFFD90000)),
    (MusicPlatform.kugou, const Color(0xFF0067C7)),
    (MusicPlatform.qishui, const Color(0xFFD8F2E3)),
  ]) {
    testWidgets(
      'Windows sidebar uses the ${platform.name} guest selection color',
      (tester) async {
        tester.view.devicePixelRatio = 1.25;
        tester.view.physicalSize = const Size(1500, 900);
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({
          BetaAccountChoiceController.preferenceKey:
              BetaAccountChoice.guest.name,
          'guest_catalogue_platform': platform.name,
        });
        final prefs = await SharedPreferences.getInstance();
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              platformAccountProvider.overrideWith(_NoMusicAccount.new),
              audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
              playbackStateProvider.overrideWith((ref) => const Stream.empty()),
              currentMediaItemProvider.overrideWith(
                (ref) => Stream.value(null),
              ),
              currentMediaRevisionProvider.overrideWith(
                (ref) => Stream.value(0),
              ),
              positionProvider.overrideWith(
                (ref) => Stream.value(Duration.zero),
              ),
              durationProvider.overrideWith((ref) => Stream.value(null)),
            ],
            child: const MaterialApp(
              home: WindowsMusicShell(
                location: '/music/recommend',
                child: SizedBox.expand(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final selected = find.widgetWithText(ListTile, '发现');
        expect(tester.widget<ListTile>(selected).selected, isTrue);
        final tileTheme = ListTileTheme.of(tester.element(selected));
        expect(tileTheme.selectedTileColor, color);
        expect(
          tileTheme.selectedColor,
          platform == MusicPlatform.qishui
              ? const Color(0xFF18653D)
              : Colors.white,
        );
      },
      variant: const TargetPlatformVariant({TargetPlatform.windows}),
    );
  }

  testWidgets(
    'Windows discovery keeps return to top after all song rows leave view',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(960, 590);
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({});
      final memory = SongListMemory(await SharedPreferences.getInstance());
      addTearDown(memory.dispose);
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      const mv = ValueKey('discovery-mv-fixture');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SongListOwnerScope(
              owner: 'test:discovery',
              memory: memory,
              child: EditorialScroll(
                discovery: true,
                controller: scroll,
                children: const [
                  SizedBox(height: 760, child: Text('推荐歌曲')),
                  SizedBox(height: 380, child: Text('歌手榜')),
                  SizedBox(key: mv, height: 420, child: Text('MV')),
                ],
              ),
            ),
          ),
        ),
      );
      final top = find.byKey(const ValueKey('song-list-top'));
      await tester.pumpAndSettle();
      expect(top, findsNothing);
      scroll.jumpTo(1140);
      await tester.pumpAndSettle();
      expect(find.byKey(mv).hitTestable(), findsOneWidget);
      expect(top.hitTestable(), findsOneWidget);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(top.hitTestable(), findsOneWidget);
      await tester.tap(top);
      await tester.pumpAndSettle();
      expect(scroll.offset, closeTo(0, .01));
      expect(top, findsNothing);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'Windows discovery fills equal square MV covers with proportional crops',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      const cover = 'assets/images/theme_gallery/kuromi-midnight-stage.webp';
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_NoMusicAccount.new),
            neteaseFeedPreviewProvider(NeteaseFeed.mvs).overrideWith(
              (ref) async => const NeteaseBatch([
                NeteaseItem(
                  id: 'nv',
                  name: '测试 MV',
                  kind: NeteaseEntity.mv,
                  cover: cover,
                ),
              ]),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Column(children: [NeteaseHomeShelf(feed: NeteaseFeed.mvs)]),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final image = find.byType(ArtworkImage);
      final artwork = tester.widget<ArtworkImage>(image);
      expect(artwork.fit, BoxFit.cover);
      expect(artwork.decodeWidth, 170);
      expect(artwork.decodeHeight, isNull);
      final bounds = tester.getSize(image);
      expect(bounds, const Size.square(170));
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'standing progress outfit fits below quality and follows seek endpoints',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'music_progress_style': 'shinchan',
        'music_progress_character': 'shinchan',
      });
      final prefs = await SharedPreferences.getInstance();
      final updates = StreamController<Duration>();
      addTearDown(updates.close);
      const track = Track(
        id: 'fixture',
        title: '歌曲',
        artist: '歌手',
        album: '',
        duration: Duration(seconds: 100),
        audioAsset: '',
        coverAsset: '',
        lyricsAsset: '',
      );
      const quality = ValueKey('outfit-quality');
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            positionProvider.overrideWith((_) => updates.stream),
            durationProvider.overrideWith((_) => Stream.value(track.duration)),
            currentTrackProvider.overrideWithValue(track),
            currentMediaItemProvider.overrideWith(
              (_) => Stream.value(track.toMediaItem()),
            ),
            playbackStateProvider.overrideWith(
              (_) => const Stream<PlaybackState>.empty(),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 420,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SizedBox(key: quality, width: 110, height: 32),
                      SizedBox(height: 8),
                      WindowsSeekBar(ink: Colors.white),
                      SizedBox(height: 24),
                      WindowsSeekBar(ink: Colors.black, compact: true),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final sprites = find.byType(ShinchanProgressWalker);
      final positions = <Rect>[];
      final dock = find.byType(WindowsSeekBar).last;
      for (final seconds in [0, 50, 100]) {
        updates.add(Duration(seconds: seconds));
        await tester.pumpAndSettle();
        expect(sprites, findsOneWidget);
        expect(find.descendant(of: dock, matching: sprites), findsNothing);
        expect(
          find.descendant(
            of: dock,
            matching: find.byType(IpProgressSliderTheme),
          ),
          findsOneWidget,
        );
        positions.add(tester.getRect(sprites));
      }
      expect(
        positions[1].top,
        greaterThan(tester.getRect(find.byKey(quality)).bottom),
      );
      expect(positions[0].center.dx, lessThan(positions[1].center.dx));
      expect(positions[1].center.dx, lessThan(positions[2].center.dx));
      expect(positions[0].top, positions[2].top);
      expect(tester.getSize(dock).height, 20);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop lyrics keep transport under artwork and expose it when snapped',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1440, 850);
      addTearDown(tester.view.reset);
      const transport = ValueKey('transport-fixture');
      const detail = ValueKey('lyrics-fixture');
      const artwork = ValueKey('artwork-fixture');
      const seek = ValueKey('seek-fixture');
      const quality = ValueKey('quality-fixture');
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DesktopPlayerLayout(
              toolbar: Text('播放设置'),
              artwork: ColoredBox(key: artwork, color: Colors.blue),
              metadata: Text('歌曲名'),
              quality: SizedBox(key: quality, width: 105, height: 32),
              seekBar: SizedBox(key: seek, height: 32),
              transport: SizedBox(key: transport, height: 52),
              detail: ColoredBox(key: detail, color: Colors.indigo),
              detailSwitch: Text('切换面板'),
              showCompactDetail: true,
            ),
          ),
        ),
      );
      final artBounds = tester.getRect(find.byKey(artwork));
      final transportBounds = tester.getRect(find.byKey(transport));
      final detailBounds = tester.getRect(find.byKey(detail));
      expect(artBounds.width, greaterThanOrEqualTo(390));
      expect(artBounds.width, closeTo(artBounds.height, .01));
      expect(find.byType(Scrollbar), findsNothing);
      expect(transportBounds.top, greaterThan(artBounds.bottom));
      expect(transportBounds.top - artBounds.bottom, lessThan(180));
      expect(transportBounds.right, lessThan(detailBounds.left));
      expect(
        tester.getCenter(find.byKey(quality)).dx,
        tester.getCenter(find.byKey(seek)).dx,
      );
      expect(
        tester.getBottomLeft(find.byKey(quality)).dy,
        lessThan(tester.getTopLeft(find.byKey(seek)).dy),
      );
      tester.view.physicalSize = const Size(1000, 440);
      await tester.pump();
      expect(
        tester.getSize(find.byKey(artwork)).width,
        lessThan(artBounds.width),
      );
      expect(
        tester.getRect(find.byKey(transport)).bottom,
        lessThanOrEqualTo(tester.getTopLeft(find.text('切换面板')).dy),
      );
      tester.view.physicalSize = const Size(640, 500);
      await tester.pump();
      expect(find.byKey(artwork), findsNothing);
      expect(
        tester.getRect(find.byKey(transport)).top,
        greaterThanOrEqualTo(tester.getRect(find.byKey(detail)).bottom),
      );
      expect(find.text('切换面板'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'profile centers its status above equally filled service groups',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(2200, 1000);
      addTearDown(tester.view.reset);
      final fixture = await PersonalProfileFixture.create(
        audioHandler: _IdleAudioHandler(),
        extraOverrides: [
          playbackStateProvider.overrideWith((ref) => const Stream.empty()),
          currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
          currentMediaRevisionProvider.overrideWith((ref) => Stream.value(0)),
          neteaseCatalogProvider.overrideWith(
            (ref) async => [
              for (final (index, category) in const [
                '账号与安全',
                '消息中心',
                '会员与云贝',
                '播放与同步',
                '音乐人中心',
                '兼容信息',
              ].indexed)
                NeteaseEndpoint(
                  route: '/profile/$index',
                  title: category,
                  tab: '我的',
                  category: category,
                  description: '',
                  parameters: const [],
                  write: false,
                ),
            ],
          ),
        ],
      );
      addTearDown(fixture.dispose);
      await fixture.container
          .read(profileEffectProvider.notifier)
          .select(ProfileEffectStyle.orbit);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const Scaffold(body: BetaPersonalProfile()),
          ),
        ),
      );
      // The fixture retains a live profile ticker, so advance a bounded
      // number of frames while its layout and asynchronous rows settle.
      for (var frame = 0; frame < 12; frame++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      final status = find.byKey(const ValueKey('netease-own-status'));
      final heading = find.byType(DesktopProfileHeading);
      expect(
        tester.getCenter(status).dx,
        closeTo(tester.getCenter(heading).dx, 2),
      );
      expect(
        tester.getBottomLeft(status).dy,
        lessThan(tester.getTopLeft(find.byType(DesktopProfileIdentity)).dy),
      );
      final effect = find.byKey(
        const ValueKey('desktop-profile-effect-bounds'),
      );
      final card = tester.getRect(find.byType(DesktopProfileIdentity));
      expect(card.contains(tester.getCenter(effect)), isTrue);
      expect(tester.getSize(effect).width, lessThan(200));
      final metrics = find.byKey(const ValueKey('netease-personal-statistics'));
      final following = find.byKey(
        const ValueKey('netease-personal-following'),
      );
      expect(
        find.descendant(of: following, matching: find.text('9')),
        findsOneWidget,
      );
      for (final label in ['关注', '粉丝', '等级', '听歌小时']) {
        expect(
          find.descendant(of: metrics, matching: find.text(label)),
          findsOneWidget,
        );
      }
      final edit = find.widgetWithText(DesktopProfileAction, '编辑资料');
      expect(
        tester.getCenter(metrics).dy,
        closeTo(tester.getCenter(edit).dy, .1),
      );
      expect(
        tester.getRect(metrics).right,
        lessThan(tester.getRect(edit).left),
      );
      final corners = find.descendant(
        of: find.byType(ProfilePlaylistCard),
        matching: find.byType(AspectRatio),
      );
      expect(corners, findsWidgets);
      for (final widget in tester.widgetList<AspectRatio>(corners)) {
        final size = tester.getSize(find.byWidget(widget));
        expect(size.width, closeTo(size.height, .01));
        expect(size.width, lessThanOrEqualTo(280));
      }
      final columns = find.byKey(
        const ValueKey('desktop-profile-service-columns'),
      );
      await tester.ensureVisible(columns);
      await tester.pump();
      final groups = find.descendant(
        of: columns,
        matching: find.byType(DesktopGlass),
      );
      expect(groups, findsNWidgets(2));
      expect(
        tester.getTopLeft(groups.first).dy,
        tester.getTopLeft(groups.last).dy,
      );
      expect(
        tester.getSize(groups.first).height,
        closeTo(tester.getSize(groups.last).height, .1),
      );
      expect(find.text('兼容信息'), findsNothing);
      expect(find.text('新建歌单'), findsNothing);
      for (final group in [groups.first, groups.last]) {
        final rows = tester.widgetList<DesktopProfileServiceRow>(
          find.descendant(
            of: group,
            matching: find.byType(DesktopProfileServiceRow),
          ),
        );
        final leading = [
          for (final row in rows)
            find
                .descendant(
                  of: find.byWidget(row),
                  matching: find.byIcon(row.icon),
                )
                .first,
        ];
        final rowBounds = [
          for (final row in rows) tester.getRect(find.byWidget(row)),
        ];
        expect(
          rowBounds.last.bottom,
          closeTo(tester.getRect(group).bottom, .1),
        );
        for (var index = 1; index < rowBounds.length; index++) {
          expect(
            rowBounds[index].top,
            closeTo(rowBounds[index - 1].bottom, .1),
          );
        }
        expect(leading.length, greaterThanOrEqualTo(2));
        for (final icon in leading) {
          expect(
            tester.getCenter(icon).dx,
            closeTo(tester.getCenter(leading.first).dx, .1),
          );
          final color = BetaAppearance.accent(
            Theme.of(tester.element(icon)).brightness,
          );
          expect(tester.widget<Icon>(icon).color, color);
        }
      }
      tester.view.physicalSize = const Size(540, 1000);
      await tester.pump();
      await tester.ensureVisible(status);
      await tester.pump();
      expect(
        tester.getCenter(status).dx,
        closeTo(tester.getCenter(heading).dx, 2),
      );
      expect(columns, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'desktop detail actions reflow below their title in a narrow window',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(920, 620);
      addTearDown(tester.view.reset);
      const title = '下载管理';
      const action = '批量管理';
      await tester.pumpWidget(
        MaterialApp(
          home: DesktopPageFrame(
            title: title,
            actions: [TextButton(onPressed: () {}, child: const Text(action))],
            child: const Center(child: Text('下载任务')),
          ),
        ),
      );
      expect(
        tester.getCenter(find.text(title)).dy,
        closeTo(tester.getCenter(find.text(action)).dy, 4),
      );
      tester.view.physicalSize = const Size(480, 620);
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text(action)).dy,
        greaterThan(tester.getBottomLeft(find.text(title)).dy),
      );
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets(
    'discovery fills its shelves inside the centered desktop content width',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(2200, 1100);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(_NoMusicAccount.new),
            audioHandlerProvider.overrideWithValue(_IdleAudioHandler()),
            playbackStateProvider.overrideWith((ref) => const Stream.empty()),
            currentMediaItemProvider.overrideWith((ref) => Stream.value(null)),
            currentMediaRevisionProvider.overrideWith((ref) => Stream.value(0)),
            positionProvider.overrideWith((ref) => Stream.value(Duration.zero)),
            durationProvider.overrideWith((ref) => Stream.value(null)),
            platformFmProvider.overrideWith(
              (ref) async => const [
                Track(
                  id: 'fm-art',
                  title: 'FM',
                  artist: '',
                  album: '',
                  duration: Duration.zero,
                  audioAsset: '',
                  lyricsAsset: '',
                  coverAsset: 'assets/branding/mesting-app-icon.png',
                ),
              ],
            ),
            platformExploreProvider(PlatformExploreKind.album).overrideWith(
              (ref) async => const [
                PlatformExploreItem(
                  id: 'album-art',
                  title: '新专辑',
                  cover: 'assets/branding/mesting-windows-icon.png',
                  kind: PlatformExploreKind.album,
                ),
              ],
            ),
          ],
          child: MaterialApp(
            home: WindowsMusicShell(
              location: '/music/recommend',
              child: SingleChildScrollView(
                child: DiscoveryPlaylistShowcase(
                  playlists: [
                    for (var index = 0; index < 11; index++)
                      DiscoveryPlaylistCard(
                        title: '歌单 $index',
                        cover: '',
                        open: () {},
                      ),
                  ],
                  openPlaylists: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final featured = find.descendant(
        of: find.byKey(const ValueKey('desktop-discovery-feature')),
        matching: find.byType(DiscoveryCoverCard),
      );
      expect(featured, findsOneWidget);
      expect(find.text('私人 FM'), findsOneWidget);
      expect(find.text('新碟上架'), findsOneWidget);
      expect(find.text('歌单 1'), findsOneWidget);
      expect(tester.getSize(featured.first).height, lessThanOrEqualTo(282));
      final row = find.byKey(const ValueKey('desktop-discovery-feature'));
      final covers = tester
          .widgetList<ArtworkImage>(
            find.descendant(of: row, matching: find.byType(ArtworkImage)),
          )
          .toList();
      expect(
        covers.map((image) => image.uri),
        containsAll([
          'assets/branding/mesting-app-icon.png',
          'assets/branding/mesting-windows-icon.png',
        ]),
      );
      for (final cover in covers) {
        expect(cover.fit, BoxFit.contain);
        expect(cover.featherContainedEdges, isTrue);
      }
      expect(
        tester.getTopRight(find.text('新碟上架')).dx,
        greaterThan(
          tester.getTopLeft(row).dx + tester.getSize(row).width * .66,
        ),
      );
      final recommendations = find.byKey(
        const ValueKey('desktop-recommended-playlists'),
      );
      expect(recommendations, findsOneWidget);
      final featuredCards = tester.widget<Wrap>(row).children;
      final playlistCards = tester.widget<Wrap>(recommendations).children;
      expect(tester.getSize(row).width, closeTo(1580 - 44, 1));
      expect(tester.getTopLeft(row).dx, tester.getTopLeft(recommendations).dx);
      expect(
        tester.getTopRight(find.byWidget(featuredCards.last)).dx,
        closeTo(tester.getTopRight(find.byWidget(playlistCards[4])).dx, 1),
      );
      expect(
        tester.getTopLeft(find.text('歌单 1')).dy,
        tester.getTopLeft(find.text('歌单 5')).dy,
      );
      expect(
        tester.getTopLeft(find.text('歌单 6')).dy,
        greaterThan(tester.getTopLeft(find.text('歌单 1')).dy),
      );
      expect(
        tester.getTopLeft(find.text('歌单 6')).dy,
        tester.getTopLeft(find.text('歌单 10')).dy,
      );
      tester.view.physicalSize = const Size(500, 580);
      await tester.pump();
      expect(featured, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}

class _IdleAudioHandler extends Fake implements MestingAudioHandler {
  Duration? lastSeek;
  int playToggles = 0;
  double _volume = 1;
  PlaybackOrder _order = const PlaybackOrder();

  @override
  Future<void> seek(Duration position, {bool Function()? togetherGuard}) async {
    lastSeek = position;
  }

  @override
  Future<void> togglePlayPause() async {
    playToggles++;
  }

  @override
  double get desktopPlaybackVolume => _volume;

  @override
  Future<void> setDesktopPlaybackVolume(double value) async => _volume = value;

  @override
  Track? trackForId(String id) => null;

  @override
  List<MediaItem> get upcomingQueue => const [];

  @override
  PlaybackOrder get playbackOrder => _order;

  @override
  Future<void> setPlaybackMode(PlaybackMode mode) async {
    _order = PlaybackOrder.fromLegacy(mode);
  }

  @override
  Future<void> setShuffleEnabled(bool enabled) async {
    _order = _order.copyWith(shuffle: enabled);
  }

  @override
  Stream<PlaybackOrder> get playbackOrderStream => Stream.value(playbackOrder);
}

class _DiscoveryScrollFixture extends StatelessWidget {
  const _DiscoveryScrollFixture();

  @override
  Widget build(BuildContext context) => ListView(
    key: const ValueKey('discovery-scroll-fixture'),
    padding: EdgeInsets.only(bottom: BetaContentInsets.musicBottomOf(context)),
    children: const [Text('音乐页面'), SizedBox(height: 1400), Text('最后一张歌单')],
  );
}

class _NoMusicAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => null;
}

class _SidebarAvatarAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => const PlatformSession(
    userId: 'sidebar-avatar-test',
    token: 'test',
    nickname: '测试账号',
    avatarUrl: 'assets/images/theme_gallery/kuromi-midnight-stage.webp',
  );
}
