import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/player_glass_button.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_ranking_header.dart';
import 'package:mesting_music/features/player/sharing/song_share_sheet.dart';
import 'package:mesting_music/features/themes/glass_interaction.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/collection_header_chrome.dart';
import 'package:mesting_music/shared/widgets/beta_popup_menu_button.dart';
import 'package:mesting_music/shared/widgets/collection_track_search.dart';
import 'package:mesting_music/shared/widgets/playlist_loading.dart';
import 'package:mesting_music/shared/widgets/beta_entrance_readiness.dart';
import 'package:mesting_music/shared/widgets/artwork_loading_motion.dart';

import 'support/personal_profile_fixture.dart';

const _track = Track(
  id: 'netease_77',
  title: '合成分享歌曲',
  artist: '合成歌手',
  album: '',
  duration: Duration(minutes: 2),
  audioAsset: 'mesting-platform://netease/77',
  coverAsset: profileFixtureCover,
  lyricsAsset: '',
  source: TrackSource.netease,
  platformSongId: '77',
);

class _ShareRepository extends NeteaseMessagesRepository {
  _ShareRepository(super.music);
  final calls = <(String, String, String)>[];
  final kinds = <String>[];

  @override
  Future<List<NeteasePerson>> friends([int offset = 0]) async => [
    const NeteasePerson('80912372', '合成收件人', '', '测试简介'),
  ];

  @override
  Future<List<NeteaseChatMessage>> sendResource(
    String peer,
    NeteaseChatShare share,
    String text,
  ) async {
    calls.add((peer, share.id, text));
    kinds.add(share.kind);
    return [];
  }
}

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  testWidgets('share composer keeps IDs private and sends without a note', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    late _ShareRepository fake;
    final fixture = await tester.runAsync(
      () => PersonalProfileFixture.create(
        extraOverrides: [
          neteaseMessagesRepositoryProvider.overrideWith(
            (ref) => fake = _ShareRepository(
              ref.read(neteaseMusicRepositoryProvider),
            ),
          ),
        ],
      ),
    );
    addTearDown(fixture!.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: fixture.container,
        child: MaterialApp(
          home: Scaffold(body: SongShareSheet(track: _track)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('网易云私信'), findsOneWidget);
    expect(find.text('80912372'), findsNothing);
    expect(find.text('测试简介'), findsOneWidget);
    expect(find.text('生成分享海报'), findsNothing);
    await tester.tap(find.byTooltip('其他分享'));
    await tester.pumpAndSettle();
    expect(find.text('生成分享海报'), findsOneWidget);
    expect(find.text('分享链接给微信好友'), findsOneWidget);
    await tester.tap(find.text('返回'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('合成收件人'));
    await tester.pump();
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);
    await tester.tap(find.text('发送'));
    await tester.pumpAndSettle();
    expect(fake.calls, [('80912372', '77', '')]);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'playlist shares to selected friends and keeps its status readable in $brightness',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 867));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        late _ShareRepository fake;
        final fixture = await tester.runAsync(
          () => PersonalProfileFixture.create(
            extraOverrides: [
              neteaseMessagesRepositoryProvider.overrideWith(
                (ref) => fake = _ShareRepository(
                  ref.read(neteaseMusicRepositoryProvider),
                ),
              ),
            ],
          ),
        );
        addTearDown(fixture!.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () => showPlaylistShareSheet(
                      context,
                      platform: MusicPlatform.netease,
                      playlistId: '82',
                      title: '合成歌单',
                      cover: profileFixtureCover,
                    ),
                    child: const Text('分享测试歌单'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('分享测试歌单'));
        await tester.pumpAndSettle();
        expect(find.text('合成歌单'), findsOneWidget);
        final search = find.byType(CupertinoSearchTextField);
        expect(
          tester.getBottomLeft(search).dy,
          lessThan(tester.getTopLeft(find.text('合成收件人')).dy),
        );
        expect(find.byTooltip('其他分享'), findsOneWidget);
        await tester.tap(find.text('合成收件人'));
        await tester.pump();
        await tester.tap(find.text('发送'));
        await tester.pumpAndSettle();
        expect(fake.calls, [('80912372', '82', '')]);
        expect(fake.kinds, ['playlist']);
        final status = tester.widget<Text>(find.text('已提交'));
        final rowTheme = Theme.of(tester.element(find.text('已提交')));
        expect(status.style?.color, rowTheme.colorScheme.onSurfaceVariant);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('collection capsule opens one continuous menu outline', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: CollectionToolbarCapsule(
              onShare: () {},
              menu: BetaPopupMenuButton<int>(
                embeddedInPill: true,
                onSelected: (_) {},
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 1, child: Text('评论')),
                  PopupMenuItem(value: 2, child: Text('下载')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('更多操作'));
    await tester.pumpAndSettle();
    final morph = tester.widget<easy.LiquidGlassMorph>(
      find.byType(easy.LiquidGlassMorph),
    );
    expect(morph.motion.blended, isFalse);
    expect(find.byTooltip('分享'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(easy.LiquidGlassMorph), findsNothing);
  });

  testWidgets('collection search displays results without pushing a route', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [platformAccountProvider.overrideWithBuild((_, _) => null)],
        child: const MaterialApp(
          home: Material(
            color: Color(0xFFFF00FF),
            child: Column(
              children: [
                Text('列表页'),
                CollectionTrackSearch(tracks: [_track], onSelected: _ignore),
                SizedBox(height: 180),
                Text('原歌单内容'),
              ],
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    final glass = find.byKey(const ValueKey('collection-search-glass'));
    final originalGlass = tester.getRect(glass);
    final editor = tester.element(field);
    final originalTop = tester.getTopLeft(field).dy;
    final originalContent = find.text('原歌单内容');
    final originalContentTop = tester.getTopLeft(originalContent).dy;
    await tester.tap(field);
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
    await tester.enterText(field, '分享');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final expandingHeight = tester.getSize(glass).height;
    expect(expandingHeight, greaterThan(originalGlass.height));
    await tester.pumpAndSettle();
    expect(tester.getSize(glass).height, greaterThan(expandingHeight));
    expect(tester.getTopLeft(glass), originalGlass.topLeft);
    expect(tester.element(field), same(editor));
    expect(find.text(_track.title), findsOneWidget);
    expect(tester.getTopLeft(field).dy, originalTop);
    expect(tester.getTopLeft(originalContent).dy, originalContentTop);
    expect(find.text('列表页'), findsOneWidget);
    expect(Navigator.of(tester.element(field)).canPop(), isFalse);
    await tester.tap(originalContent);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    expect(tester.getSize(glass).height, greaterThan(originalGlass.height));
    await tester.pumpAndSettle();
    expect(tester.getRect(glass), originalGlass);
    expect(find.text(_track.title), findsNothing);
    await tester.tap(field);
    await tester.pumpAndSettle();
    expect(find.text(_track.title), findsOneWidget);
    await tester.tap(find.byTooltip('清空搜索'));
    await tester.pumpAndSettle();
    expect(field, findsOneWidget);
    expect(find.text(_track.title), findsNothing);
  });

  testWidgets(
    'collection sweep reserves the same square artwork and action row',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlaylistLoading(
              loading: true,
              cover: true,
              mastheadActionCapsule: true,
              child: SizedBox.shrink(),
            ),
          ),
        ),
      );
      final cover = tester.getSize(
        find.byKey(const ValueKey('playlist-loading-square-cover')),
      );
      expect(cover.width, CollectionHeaderMetrics.artworkSize(390));
      expect(cover.height, cover.width);
      expect(
        find.byKey(const ValueKey('playlist-loading-search')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('playlist-loading-song-toolbar')),
        findsOneWidget,
      );
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: PlatformCollectionMasthead(
              title: '合成歌单',
              platform: MusicPlatform.netease,
              cover: profileFixtureCover,
              period: '',
              actions: [],
              search: CollectionSearchControl(onPressed: null),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('collection-square-cover'))),
        cover,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('playlist skeleton crossfades in place during route entrance', (
    tester,
  ) async {
    final loading = ValueNotifier(true);
    addTearDown(loading.dispose);
    const resultKey = ValueKey('loaded-playlist-content');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BetaEntranceReadiness(
            ready: false,
            child: ArtworkLoadingScope(
              child: ValueListenableBuilder<bool>(
                valueListenable: loading,
                builder: (context, value, _) => PlaylistLoading(
                  loading: value,
                  cover: true,
                  child: const Align(
                    key: resultKey,
                    alignment: Alignment.topLeft,
                    child: Text('已加载歌单'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final placeholder = find.byKey(
      const ValueKey('playlist-loading-square-cover'),
    );
    final original = tester.getRect(placeholder);
    loading.value = false;
    await tester.pump();
    final content = find.byKey(resultKey);
    final contentFade = find
        .ancestor(of: content, matching: find.byType(FadeTransition))
        .first;
    expect(tester.widget<FadeTransition>(contentFade).opacity.value, 0);
    await tester.pump(const Duration(milliseconds: 130));
    final element = tester.element(content);
    expect(
      tester.widget<FadeTransition>(contentFade).opacity.value,
      closeTo(.5, .02),
    );
    expect(tester.getRect(placeholder), original);
    await tester.pumpAndSettle();
    expect(placeholder, findsNothing);
    expect(tester.element(content), same(element));
  });

  testWidgets(
    'stationary landscape controls ignore the adaptive scroll lease',
    (tester) async {
      final activity = GlassInteraction();
      addTearDown(activity.dispose);
      final scroll = Object();
      await tester.pumpWidget(
        GlassRenderingModeScope(
          mode: GlassRenderingMode.adaptive,
          child: GlassRendererScope(
            performance: false,
            interaction: activity,
            child: MaterialApp(
              home: Scaffold(
                body: Row(
                  children: [
                    for (final icon in [
                      Icons.fullscreen,
                      Icons.favorite_border,
                      Icons.more_horiz,
                    ])
                      PlayerGlassButton(
                        icon: icon,
                        label: icon.codePoint.toString(),
                        onPressed: () {},
                        glassTint: PlayerGlassButton.landscapeGlassTint,
                        menuMaterial: true,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final before = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .map((button) => button.settings?.glassColor)
          .toList();
      activity.setMoving(scroll, true);
      await tester.pump(const Duration(milliseconds: 80));
      final after = tester
          .widgetList<GlassButton>(find.byType(GlassButton))
          .map((button) => button.settings?.glassColor)
          .toList();
      expect(before, List.filled(3, PlayerGlassButton.landscapeGlassTint));
      expect(after, before);
      for (final element in find.byType(GlassButton).evaluate()) {
        expect(
          element
              .dependOnInheritedWidgetOfExactType<GlassRendererScope>()
              ?.interaction,
          isNull,
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}

void _ignore(Track track) {}
