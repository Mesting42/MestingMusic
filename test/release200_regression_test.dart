import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/music_discovery_sections.dart';
import 'package:mesting_music/features/music_platform/data/platform_artwork.dart';
import 'package:mesting_music/features/music_platform/data/platform_recommendations.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_recommendation_providers.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_song.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/player/sharing/song_share_sheet.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/beta_popup_menu_button.dart';

import 'release_148_data_test.dart' show Metadata148;
import 'release_157_ranking_test.dart' show api157, reply157, song157;
import 'support/personal_profile_fixture.dart';

class _Messages extends NeteaseMessagesRepository {
  _Messages() : super(Metadata148((route, query) async => {}));
  final submitted = <(String, String, String)>[];

  @override
  Future<List<NeteasePerson>> friends([int offset = 0]) async => const [
    NeteasePerson('301', '测试收件人'),
  ];

  @override
  Future<List<NeteaseChatMessage>> sendResource(
    String peer,
    NeteaseChatShare share,
    String text,
  ) async {
    submitted.add((peer, share.id, text));
    return const [];
  }
}

class _KugouAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => const PlatformSession(
    userId: '114',
    token: 'test-credential',
    platform: MusicPlatform.kugou,
  );
}

class _Niche extends Fake implements PlatformRecommendations {
  List<Track> tracks = [song157(1), song157(2), song157(3)];
  int calls = 0;
  @override
  Future<List<Track>> personalFm(
    PlatformFmStation station, {
    bool first = true,
    Track? anchor,
    String? action,
  }) async {
    expect(station, PlatformFmStation.niche);
    calls++;
    return tracks;
  }
}

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  test(
    'Kugou chat cover fallback checks the recording inside search groups',
    () async {
      const hash = 'ade0fbdaf57e8e2d6fb528a9d2e63117';
      final song = KugouChatSong.fromPayload(251, {
        'data': {'songid': hash, 'songname': '夹具歌曲', 'singername': '夹具歌手'},
      })!.track;
      final paths = <String>[];
      final repository = PlatformArtworkRepository(
        api157((request) async {
          paths.add(request.url.path);
          if (request.url.path == '/audio')
            return reply157({'status': 1, 'data': []});
          return reply157({
            'status': 1,
            'data': {
              'lists': [
                {
                  'FileHash': '00000000000000000000000000000000',
                  'Image': 'https://imge.kugou.com/unrelated.jpg',
                  'Grp': [
                    {
                      'SQFileHash': hash.toUpperCase(),
                      'Image': '//imge.kugou.com/%7Bsize%7D/exact.jpg',
                    },
                  ],
                },
              ],
            },
          });
        }),
      );
      expect(
        await repository.resolve(song),
        'https://imge.kugou.com/400/exact.jpg',
      );
      expect(
        await repository.resolve(song),
        'https://imge.kugou.com/400/exact.jpg',
      );
      expect(paths, ['/audio', '/search']);
    },
  );

  test('highlight replacements keep the existing rows on a short batch', () {
    final batch = DiscoveryHighlightBatch<String>();
    final first = batch.accept(['a', 'b', 'c'], (value) => value, 3);
    expect(batch.accept(['x', 'x', 'y'], (value) => value, 3), same(first));
    expect(batch.accept(['x', 'y', 'z', 'u'], (value) => value, 3), [
      'x',
      'y',
      'z',
    ]);
  });

  test(
    'lazy discover mounts keep the same highlights until an explicit refresh',
    () async {
      final niche = _Niche();
      final container = ProviderContainer(
        overrides: [
          platformAccountProvider.overrideWith(_KugouAccount.new),
          platformRecommendationsProvider.overrideWithValue(niche),
        ],
      );
      addTearDown(container.dispose);
      await container.read(platformAccountProvider.future);
      final firstListener = container.listen(
        kugouNicheDiscoveryProvider,
        (_, _) {},
      );
      final first = await container.read(kugouNicheDiscoveryProvider.future);
      firstListener.close();
      await container.pump();
      niche.tracks = [song157(4), song157(5)];
      final returningListener = container.listen(
        kugouNicheDiscoveryProvider,
        (_, _) {},
      );
      addTearDown(returningListener.close);
      expect(
        await container.read(kugouNicheDiscoveryProvider.future),
        same(first),
      );
      expect(niche.calls, 1);
      expect(
        await container.refresh(kugouNicheDiscoveryProvider.future),
        same(first),
      );
      niche.tracks = [song157(4), song157(5), song157(6)];
      expect(
        await container.refresh(kugouNicheDiscoveryProvider.future),
        niche.tracks,
      );
      expect(niche.calls, 3);
    },
  );

  testWidgets(
    'other sharing slides both ways and retains private draft and recipient',
    (tester) async {
      final messages = _Messages();
      final fixture = await PersonalProfileFixture.create(
        extraOverrides: [
          neteaseMessagesRepositoryProvider.overrideWithValue(messages),
        ],
      );
      addTearDown(messages.dispose);
      addTearDown(fixture.dispose);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const song = Track(
        id: 'netease_55',
        title: '合成可分享歌曲',
        artist: '夹具歌手',
        album: '',
        duration: Duration.zero,
        audioAsset: '',
        coverAsset: profileFixtureCover,
        lyricsAsset: '',
        platformSongId: '55',
        source: TrackSource.netease,
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showSongShareSheet(context, song),
                  child: const Text('打开分享'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开分享'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('测试收件人'));
      await tester.enterText(find.byType(TextField).first, '附言草稿');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('其他分享'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 85));
      final other = find.text('其他分享').first;
      final transitions = tester.widgetList<SlideTransition>(
        find.ancestor(of: other, matching: find.byType(SlideTransition)),
      );
      expect(
        transitions.any((transition) => transition.position.value.dx > 0),
        isTrue,
      );
      await tester.pumpAndSettle();
      expect(find.text('网易云私信'), findsNothing);
      await tester.tap(find.text('返回'));
      await tester.pumpAndSettle();
      expect(find.text('已选择 1 人'), findsOneWidget);
      expect(find.text('附言草稿'), findsOneWidget);
      await tester.tap(find.text('发送'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(messages.submitted, [('301', '55', '附言草稿')]);
      expect(find.text('歌曲分享成功'), findsOneWidget);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final embedded in [false, true]) {
    testWidgets(
      'menu gives back pointer input on the handoff frame ($embedded)',
      (tester) async {
        var hits = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  BetaPopupMenuButton<String>(
                    tooltip: '测试菜单',
                    embeddedInPill: embedded,
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: '1', child: Text('动作一')),
                      PopupMenuItem(value: '2', child: Text('动作二')),
                    ],
                    onSelected: (_) {},
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => hits++,
                    child: const Text('底层操作'),
                  ),
                ],
              ),
            ),
          ),
        );
        final trigger = find.byType(BetaPopupMenuButton<String>);
        await tester.tap(trigger);
        await tester.pumpAndSettle(const Duration(milliseconds: 16));
        final morph = find.byKey(const ValueKey('easy122-anchored-menu-morph'));
        expect(morph, findsOneWidget);
        await tester.binding.handlePopRoute();
        var frame = 0;
        while (tester.any(morph) && ++frame < 40) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(frame, lessThan(40));
        expect(morph, findsNothing);
        final background = find.text('底层操作').hitTestable();
        expect(background, findsOneWidget);
        expect(trigger.hitTestable(), findsOneWidget);
        await tester.tap(background);
        expect(hits, 1);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
