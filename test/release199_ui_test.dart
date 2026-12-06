import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/discovery_playlist_showcase.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_song.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_message_body.dart';
import 'package:mesting_music/features/music_platform/presentation/shared_playlist_chat_card.dart';
import 'package:mesting_music/features/player/sharing/song_share_recipients.dart';
import 'package:mesting_music/shared/models/playlist_play_count.dart';
import 'package:mesting_music/shared/widgets/artwork_image.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/music_glass_inputs.dart';

import 'support/personal_profile_fixture.dart';

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  test(
    'real play counts preserve zero and never derive from size or likes',
    () {
      expect(playlistPlayCount({'playCount': 0, 'song_count': 199}), 0);
      expect(playlistPlayCount({'play_count': '18000'}), 18000);
      expect(playlistPlayCount({'PlayCount': 100}), 100);
      expect(
        playlistPlayCount({'song_count': 99, 'count': 1, 'collect_count': 2}),
        isNull,
      );
      expect(playlistPlayCount({'playCount': -1}), isNull);
    },
  );

  test('existing chat wire accepts acknowledged and embedded playlist art', () {
    final sent = NeteaseChatMessage.parse(
      {
        'msg': {'type': 'playlist'},
      },
      sentShare: const NeteaseChatShare(
        'playlist',
        '84',
        '合成歌单',
        cover: 'https://p1.music.126.net/cover.jpg',
      ),
    );
    expect(sent.sharedPlaylist?.cover, 'https://p1.music.126.net/cover.jpg');
    final song = KugouChatSong.fromPayload(251, {
      'data': {
        'songid': '12345678901234567890123456789012',
        'songname': '合成歌曲',
        'imgurl': 'https://imge.kugou.com/cover.jpg',
      },
    });
    expect(song?.track.coverAsset, 'https://imge.kugou.com/cover.jpg');
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'private share header remains centered while sending in $brightness',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(320, 700));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        var sending = false;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) => SongShareHeader(
                  title: '网易云私信',
                  showSend: true,
                  sending: sending,
                  onBack: sending ? null : () {},
                  onSend: sending ? null : () => setState(() => sending = true),
                  onOtherShares: sending ? null : () {},
                ),
              ),
            ),
          ),
        );
        final title = find.text('网易云私信');
        expect(tester.getCenter(title).dx, closeTo(160, .01));
        final send = find
            .ancestor(
              of: find.text('发送'),
              matching: find.byType(BetaGlassButton),
            )
            .first;
        final width = tester.getSize(send).width;
        await tester.tap(find.text('发送'));
        await tester.pump();
        expect(tester.getCenter(title).dx, closeTo(160, .01));
        expect(find.byType(LinearProgressIndicator), findsNothing);
        final pending = find.byType(CupertinoActivityIndicator);
        expect(pending, findsOneWidget);
        final containingButton = find
            .ancestor(of: pending, matching: find.byType(BetaGlassButton))
            .first;
        expect(tester.getSize(containingButton).width, width);
        expect(
          tester.widget<BetaGlassButton>(containingButton).onPressed,
          isNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'discovery contains the full hero image and one equal-width pair',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 867));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              children: [
                DiscoveryPlaylistShowcase(
                  playlists: [
                    DiscoveryPlaylistCard(
                      title: '合成横幅',
                      cover: profileFixtureCover,
                      playCount: 0,
                      open: () {},
                    ),
                    DiscoveryPlaylistCard(
                      title: '合成次选',
                      cover: '',
                      open: () {},
                    ),
                  ],
                  openPlaylists: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final covers = tester.widgetList<ArtworkImage>(find.byType(ArtworkImage));
      expect(
        covers.any(
          (image) =>
              image.uri == profileFixtureCover &&
              image.fit == BoxFit.contain &&
              image.decodeWidth != null &&
              image.decodeHeight == null,
        ),
        isTrue,
      );
      // Allow the real fixture's first decoded frame to reach the banner.
      for (
        var tick = 0;
        tick < 40 && !tester.any(find.byType(ShaderMask));
        tick++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(find.byType(ImageFiltered), findsOneWidget);
      expect(
        tester.widget<ShaderMask>(find.byType(ShaderMask)).blendMode,
        BlendMode.dstIn,
      );
      expect(find.text('今日推荐'), findsOneWidget);
      expect(find.byKey(const ValueKey('playlist-play-count')), findsOneWidget);
      expect(find.text('0次播放'), findsOneWidget);
      final daily = find.text('每日推荐');
      final newSongs = find.text('新歌速递');
      expect(daily, findsOneWidget);
      expect(newSongs, findsOneWidget);
      Finder button(Finder text) =>
          find.ancestor(of: text, matching: find.byType(BetaGlassButton)).first;
      expect(
        tester.getSize(button(daily)).width,
        closeTo(tester.getSize(button(newSongs)).width, .01),
      );
      expect(tester.getTopLeft(button(daily)).dx, closeTo(22, .01));
      expect(tester.getTopRight(button(newSongs)).dx, closeTo(368, .01));
    },
  );

  testWidgets(
    'a historical Kugou link renders its cover card and preserves the note',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPlaylistCoverProvider.overrideWith((ref, resource) async {
              expect(resource, (
                platform: MusicPlatform.kugou,
                id: 'collection_3_123_56_0',
              ));
              return profileFixtureCover;
            }),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: KugouChatMessageBody(
                text:
                    '合成歌单\nhttps://www.kugou.com/songlist/gcid_collection_3_123_56_0/\n听听看',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('shared-playlist-card')),
        findsOneWidget,
      );
      final art = tester.widget<ArtworkImage>(
        find.byKey(const ValueKey('shared-playlist-cover')),
      );
      expect(art.uri, profileFixtureCover);
      expect(find.text('听听看'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'generic sliders use glass while custom rails retain their painter',
    (tester) async {
      var custom = false;
      late StateSetter update;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                update = setState;
                return MusicSlider(
                  value: .5,
                  onChanged: (_) {},
                  preserveCustomTrack: custom,
                );
              },
            ),
          ),
        ),
      );
      expect(find.byType(GlassSlider), findsOneWidget);
      update(() => custom = true);
      await tester.pump();
      expect(find.byType(GlassSlider), findsNothing);
      expect(find.byType(Slider), findsOneWidget);
      update(() => custom = false);
      await tester.pump();
      expect(find.byType(GlassSlider), findsOneWidget);
    },
  );
}
