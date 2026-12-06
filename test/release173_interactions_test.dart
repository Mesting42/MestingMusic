import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/shared/widgets/collection_play_all_button.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/features/experience/presentation/discovery_playlist_showcase.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_collection_play.dart';
import 'package:mesting_music/shared/models/song_list_memory.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/song_list_tools.dart';
import 'package:shared_preferences/shared_preferences.dart';

const track = Track(
  id: 'netease_84',
  title: '歌单中的歌曲',
  artist: '测试歌手',
  album: '',
  duration: Duration.zero,
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
);
const unrelated = Track(
  id: 'netease_85',
  title: '喜欢列表中的歌曲',
  artist: '测试歌手',
  album: '',
  duration: Duration.zero,
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
);

void main() {
  testWidgets('playlist mode covers shell controls and applies on Play All', (
    tester,
  ) async {
    final played = <PlaybackOrder>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: PlaylistSongToolbar(
                  onPlayWithOrder: played.add,
                  playLeading: true,
                  total: 12,
                ),
              ),
            ),
          ),
          bottomNavigationBar: SizedBox(
            height: 144,
            child: TextButton(onPressed: () {}, child: const Text('底部控件')),
          ),
        ),
      ),
    );
    final shellControls = find.text('底部控件');
    expect(shellControls.hitTestable(), findsOneWidget);
    final chooser = find.byKey(const ValueKey('playlist-play-order'));
    await tester.tap(chooser);
    await tester.pumpAndSettle();
    expect(
      tester
          .getRect(find.byType(BottomSheet))
          .contains(tester.getCenter(shellControls)),
      isTrue,
    );
    expect(shellControls.hitTestable(), findsNothing);
    await tester.tap(find.text('随机播放'));
    await tester.tap(find.text('列表循环'));
    await tester.tap(find.text('完成'));
    await tester.pumpAndSettle();
    expect(shellControls.hitTestable(), findsOneWidget);
    expect(played, isEmpty);
    await tester.tap(find.text('播放全部'));
    expect(played, [
      const PlaybackOrder(shuffle: true, repeat: PlaybackRepeat.all),
    ]);
  });
  setUpAll(LiquidGlassWidgets.initialize);

  test(
    'NetEase playlist history and acknowledged sends retain the resource and note',
    () {
      final restored = NeteaseChatMessage.parse({
        'msg': {
          'type': 'playlist',
          'playlist': {'id': 82, 'name': '分享的歌单'},
          'msg': '听听看',
        },
      });
      expect(restored.sharedPlaylist?.id, '82');
      expect(restored.text, '[歌单] 分享的歌单');
      expect(restored.shareNote, '听听看');
      expect(restored.sharedSong, isNull);

      final submitted = NeteaseChatMessage.parse({
        'msg': {'type': 'playlist', 'msg': ''},
      }, sentShare: const NeteaseChatShare('playlist', '82', '分享的歌单'));
      expect(submitted.sharedPlaylist?.title, '分享的歌单');
      expect(submitted.shareNote, isEmpty);
    },
  );

  testWidgets('only a bookmark belonging to this playlist can appear', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final memory = SongListMemory(await SharedPreferences.getInstance());
    addTearDown(memory.dispose);
    memory.remember('owner', 'library:tab-songs', unrelated);
    memory.remember('owner', 'public-playlist:28', unrelated);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SongListOwnerScope(
            owner: 'owner',
            memory: memory,
            child: SongListTools(
              listId: 'public-playlist:28',
              requireBookmarkMembership: true,
              child: ListView(
                children: [
                  SongListEntry(
                    track: track,
                    tracks: const [track],
                    child: Builder(
                      builder: (context) => ListTile(
                        title: Text(track.title),
                        onTap: () => SongListTools.remember(context, track),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('上次播放到这首'), findsNothing);
    await tester.tap(find.text(track.title));
    await tester.pumpAndSettle();
    expect(find.text('上次播放到这首'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'Kugou discover fills the row and keeps the selected text white',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final selected = <int>[];
      const labels = ['推荐', '排行榜', '精选', '主题', '场景'];
      Future<void> showTabs(double scale) => tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: DiscoveryBrowseBar(
              labels: labels,
              selected: 0,
              onSelected: selected.add,
              fillWidth: true,
            ),
          ),
        ),
      );
      await showTabs(1);
      final active = find.widgetWithText(FilledButton, '推荐');
      final button = tester.widget<FilledButton>(active);
      expect(button.style!.foregroundColor!.resolve({}), Colors.white);
      expect(tester.getRect(active).left, 22);
      expect(tester.getSize(active).width, closeTo(62.8, .01));
      final inactive = find.byType(BetaGlassButton);
      for (final chip in inactive.evaluate()) {
        expect(
          (chip.renderObject! as RenderBox).size.width,
          closeTo(62.8, .01),
        );
      }
      expect(tester.getRect(inactive.last).right, 368);
      await tester.tap(find.text('场景'));
      expect(selected, [4]);

      await showTabs(2);
      final scroller = find.byType(SingleChildScrollView);
      expect(scroller, findsOneWidget);
      await tester.drag(scroller, const Offset(-400, 0));
      await tester.pumpAndSettle();
      expect(find.text('场景').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('discovery cards navigate and render in $brightness', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 867));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final opens = <String>[];
      final plays = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: ListView(
              children: [
                DiscoveryBrowseBar(
                  labels: const [
                    '推荐',
                    '排行榜',
                    '精品',
                    '全部',
                    '华语',
                    '欧美',
                    '流行',
                    '分类',
                  ],
                  primaryCount: 3,
                  selected: 0,
                  onSelected: (index) => opens.add('分类索引 $index'),
                ),
                DiscoveryPlaylistShowcase(
                  playlists: [
                    DiscoveryPlaylistCard(
                      title: '第一张歌单',
                      cover: '',
                      playCount: 20000,
                      playAction: PlatformCoverPlayControl(
                        label: '播放第一张歌单',
                        onPressed: () => plays.add('第一张歌单'),
                      ),
                      open: () => opens.add('第一张歌单'),
                    ),
                    DiscoveryPlaylistCard(
                      title: '第二张歌单',
                      cover: '',
                      playCount: 39_046_000,
                      playAction: PlatformCoverPlayControl(
                        label: '播放第二张歌单',
                        onPressed: () => plays.add('第二张歌单'),
                      ),
                      open: () => opens.add('第二张歌单'),
                    ),
                    DiscoveryPlaylistCard(
                      title: '第三张歌单',
                      cover: '',
                      open: () => opens.add('第三张歌单'),
                    ),
                    for (var index = 4; index <= 9; index++)
                      DiscoveryPlaylistCard(
                        title: '歌单 $index',
                        cover: '',
                        open: () => opens.add('歌单 $index'),
                      ),
                  ],
                  openPlaylists: () => opens.add('更多推荐'),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('2.0万次播放'), findsOneWidget);
      final smallCount = find.text('3904.6万次播放');
      expect(smallCount, findsOneWidget);
      expect(tester.widget<Text>(smallCount).style?.fontSize, 9.5);
      final countPadding = tester.widget<Padding>(
        find.ancestor(of: smallCount, matching: find.byType(Padding)).first,
      );
      expect(
        countPadding.padding,
        const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      );
      expect(tester.widget<Text>(find.text('2.0万次播放')).style?.fontSize, 11);
      expect(find.text('私人 FM'), findsOneWidget);
      expect(find.text('新碟上架'), findsOneWidget);
      expect(find.text('全部歌单'), findsOneWidget);
      expect(find.text('全部分类'), findsOneWidget);
      expect(find.text('歌单 7'), findsOneWidget);
      expect(find.text('歌单 8'), findsNothing);
      expect(find.text('第二张歌单').hitTestable(), findsOneWidget);
      expect(find.text('第三张歌单').hitTestable(), findsOneWidget);
      expect(find.text('歌单 4').hitTestable(), findsNothing);

      // The moved play target still owns its lower edge inside the cover clip.
      for (final (title, rightInset, bottomInset) in [
        ('第一张歌单', 9, 5),
        ('第二张歌单', 7, 3),
      ]) {
        final play = find.byWidgetPredicate(
          (widget) =>
              widget is PlatformCoverPlayControl && widget.label == '播放$title',
        );
        final cover = find.ancestor(
          of: play,
          matching: find.byType(AspectRatio),
        );
        final target = tester.getRect(play);
        final artwork = tester.getRect(cover);
        expect(target.size, const Size(48, 48));
        expect(artwork.right - target.right, closeTo(rightInset, .01));
        expect(artwork.bottom - target.bottom, closeTo(bottomInset, .01));
        await tester.tapAt(target.bottomCenter - const Offset(0, 2));
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(plays, ['第一张歌单', '第二张歌单']);
      expect(opens, isEmpty);
      await tester.tap(find.text('排行榜'));
      await tester.tap(find.text('华语'));
      await tester.tap(find.text('全部分类'));
      await tester.tap(find.text('第一张歌单'));
      expect(opens, ['分类索引 1', '分类索引 4', '分类索引 7', '第一张歌单']);
      await tester.drag(
        find.byKey(const ValueKey('discovery-more-recommendations')),
        const Offset(-320, 0),
      );
      await tester.pumpAndSettle();
      expect(find.text('歌单 4').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
