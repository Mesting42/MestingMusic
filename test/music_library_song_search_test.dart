import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/music_library_page.dart';
import 'package:mesting_music/features/library/data/favorite_track_window.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/music_platform/data/track_page_utils.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/song_actions_sheet.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/models/track_page.dart';
import 'package:mesting_music/shared/widgets/beta_music_chrome_scope.dart';
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';
import 'package:mesting_music/features/player/presentation/now_playing_route.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';

import 'support/personal_profile_fixture.dart';

class _Account extends PlatformAccountController {
  _Account(this.platform);

  final MusicPlatform platform;

  @override
  Future<PlatformSession?> build() async => PlatformSession(
    userId: '7001',
    token: 'fixture-only',
    platform: platform,
  );
}

class _Collection extends FavoriteTrackWindow {
  _Collection(super.repository, this.catalogue)
    : super(preview: Stream.value(sliceTrackPage(catalogue.take(30).toList())));

  final List<Track> catalogue;

  @override
  Future<TrackPage> search(String query, {int offset = 0}) async =>
      sliceTrackPage(catalogue, offset: offset, query: query);
}

void main() {
  setUpAll(() => LiquidGlassWidgets.initialize());

  for (final (target, platform, searchable, mode) in [
    for (final platform in [MusicPlatform.netease, MusicPlatform.kugou])
      for (final mode in GlassRenderingMode.values)
        (TargetPlatform.android, platform, true, mode),
    (
      TargetPlatform.android,
      MusicPlatform.qishui,
      false,
      GlassRenderingMode.performance,
    ),
    (
      TargetPlatform.windows,
      MusicPlatform.netease,
      false,
      GlassRenderingMode.performance,
    ),
  ]) {
    testWidgets(
      'library song search on $target / $platform / ${mode.name}',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        addTearDown(tester.view.reset);

        final source = TrackSource.values.byName(platform.name);
        final catalogue = [
          for (var i = 1; i <= 35; i++)
            Track(
              id: '${source.name}_$i',
              title: i == 35 ? '曲尾样本' : '预览歌曲 $i',
              artist: i == 35 ? 'Late Artist' : 'Fixture Artist',
              album: i == 35 ? 'Needle Album' : 'Fixture Album',
              coverAsset: '',
              audioAsset: '',
              lyricsAsset: '',
              duration: const Duration(minutes: 4),
              source: source,
            ),
        ];
        final fixture = await PersonalProfileFixture.create(
          accountFactory: () => _Account(platform),
          extraOverrides: [
            favoriteTrackWindowProvider.overrideWith((ref) {
              final window = _Collection(
                ref.read(libraryRepositoryProvider),
                catalogue,
              );
              ref.onDispose(window.dispose);
              return window;
            }),
          ],
        );
        addTearDown(fixture.dispose);
        fixture.tracks = catalogue.take(30).toList();
        await fixture.container.read(platformAccountProvider.future);
        fixture.container.read(favoriteTrackWindowProvider);
        final chrome = BetaMusicChromeController();
        addTearDown(chrome.dispose);
        final activeTab = ValueNotifier(0);
        addTearDown(activeTab.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              builder: (context, child) =>
                  GlassRenderingModeScope(mode: mode, child: child!),
              home: Scaffold(
                resizeToAvoidBottomInset: false,
                body: BetaMusicChromeScope(
                  controller: chrome,
                  child: ValueListenableBuilder<int>(
                    valueListenable: activeTab,
                    builder: (context, index, _) => BetaRootTabViewport(
                      index: index,
                      children: const [
                        MusicLibraryPage(),
                        Center(child: Text('发现页测试')),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        expect(find.text('预览歌曲 1'), findsOneWidget);
        expect(field, searchable ? findsOneWidget : findsNothing);

        if (searchable) {
          final surfaceFinder = find.byKey(
            const ValueKey('collection-search-glass'),
          );
          final surface = tester.widget<GlassContainer>(surfaceFinder);
          expect(surface.settings!.effectiveShadow, isEmpty);
          final shadow =
              tester
                      .widget<DecoratedBox>(
                        find.byKey(
                          const ValueKey('collection-inline-search-shadow'),
                        ),
                      )
                      .decoration
                  as BoxDecoration;
          expect(shadow.border, isNull);
          expect(shadow.boxShadow, hasLength(1));
          expect(shadow.boxShadow!.single.blurRadius, greaterThan(0));
          // Full glass paints its contact shadow outside the search pill.
          final outline = tester.widget<ClipRRect>(
            find
                .ancestor(of: surfaceFinder, matching: find.byType(ClipRRect))
                .first,
          );
          expect(
            outline.borderRadius,
            BorderRadius.circular(surface.shape.effectiveRadius),
          );
          // The outgoing songs tab paints after focus has moved away. The
          // editor should slide with its rows, then become usable on return.
          final firstRow = find.text('预览歌曲 1');
          final fieldStart = tester.getTopLeft(field);
          final shadowWidget = find.byKey(
            const ValueKey('collection-inline-search-shadow'),
          );
          final topSpacing = tester.widget<Padding>(
            find
                .ancestor(of: shadowWidget, matching: find.byType(Padding))
                .first,
          );
          expect(topSpacing.padding.resolve(TextDirection.ltr).top, 8);

          final rowStart = tester.getTopLeft(firstRow);
          activeTab.value = 1;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 110));
          expect(field, findsOneWidget);
          final fieldDelta = tester.getTopLeft(field).dx - fieldStart.dx;
          expect(fieldDelta, lessThan(-1));
          expect(
            fieldDelta,
            closeTo(tester.getTopLeft(firstRow).dx - rowStart.dx, .01),
          );
          expect(field.hitTestable(), findsNothing);
          await tester.pumpAndSettle();
          expect(find.text('发现页测试'), findsOneWidget);
          expect(field, findsNothing);

          activeTab.value = 0;
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 110));
          expect(field, findsOneWidget);
          expect(tester.getTopLeft(field).dx, lessThan(fieldStart.dx));
          await tester.pumpAndSettle();
          expect(field.hitTestable(), findsOneWidget);
          expect(tester.getTopLeft(field), fieldStart);

          // The capsule retains this exact songs tab below its player route.
          // Rebuilding the keyboard layout during that transition must not
          // publish an invalid inset or lose the collection on return.
          final navigator = tester.state<NavigatorState>(
            find.byType(Navigator),
          );
          navigator.push(
            NowPlayingTransitionPage(
              child: const Scaffold(body: Text('route playback fixture')),
            ).createRoute(tester.element(find.byType(MusicLibraryPage).first)),
          );
          await tester.pumpAndSettle();
          navigator.pop();
          await tester.pumpAndSettle();
          expect(find.text('预览歌曲 1'), findsOneWidget);
          expect(tester.takeException(), isNull);

          // Match a track beyond the initially loaded window by artist and album.
          await tester.enterText(field, 'needle ARTIST');
          tester.view.viewInsets = const FakeViewPadding(bottom: 310);
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(chrome.covered, isTrue);
          expect(find.text('曲尾样本'), findsOneWidget);
          expect(find.text('预览歌曲 1'), findsNothing);
          expect(
            find.byWidgetPredicate(
              (widget) =>
                  widget is SongActionsButton &&
                  widget.track.id == catalogue.last.id,
            ),
            findsOneWidget,
          );

          // System Back closes the IME without clearing the inline filter.
          tester.view.resetViewInsets();
          await tester.pumpAndSettle();
          expect(chrome.covered, isFalse);
          expect(find.text('曲尾样本'), findsOneWidget);

          await tester.enterText(field, '没有这首');
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pumpAndSettle();
          expect(find.text('未找到包含「没有这首」的收藏歌曲'), findsOneWidget);
          await tester.tap(find.byTooltip('清空搜索'));
          await tester.pumpAndSettle();
          expect(find.text('预览歌曲 1'), findsOneWidget);
          expect(find.text('曲尾样本'), findsNothing);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant({target}),
    );
  }
}
