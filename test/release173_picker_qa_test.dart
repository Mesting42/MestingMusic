import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/player/sharing/song_share_sheet.dart';
import 'package:mesting_music/features/playlists/presentation/add_to_playlist_sheet.dart';

import 'support/personal_profile_fixture.dart';
import 'support/release_151_qa.dart';

Future<void> _capture(WidgetTester tester, String name) async {
  if (!capture151) return;
  final providers = tester
      .widgetList<Image>(find.byType(Image))
      .map((image) => image.image)
      .toSet();
  await tester.runAsync(() async {
    final context = tester.element(find.byType(MaterialApp));
    await Future.wait([
      for (final provider in providers) precacheImage(provider, context),
    ]);
  });
  await tester.pump(const Duration(milliseconds: 350));
  await shot151(tester, name);
}

class _ShareRepository extends NeteaseMessagesRepository {
  _ShareRepository(super.music);

  @override
  Future<List<NeteasePerson>> friends([int offset = 0]) async => const [
    NeteasePerson('111', '月下听歌', profileFixtureCover, '最近喜欢现场录音'),
    NeteasePerson('222', '晚风电台', '', '收藏一些独立音乐'),
    NeteasePerson('333', '留声机', '', ''),
  ];

  @override
  Future<List<NeteaseChatMessage>> sendResource(
    String peer,
    NeteaseChatShare share,
    String text,
  ) async => [];
}

void main() {
  setUpAll(initialize151QA);
  for (final dark in [false, true]) {
    final mode = dark ? 'dark' : 'light';
    testWidgets(
      'playlist picker owns its search and opens the existing create sheet in $mode',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(390, 867));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final fixture = (await tester.runAsync(PersonalProfileFixture.create))!;
        addTearDown(fixture.dispose);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: fixture.container,
            child: MaterialApp(
              theme: theme151(dark),
              debugShowCheckedModeBanner: false,
              builder: (_, child) => capture151Builder(child!),
              home: Scaffold(
                body: Consumer(
                  builder: (context, ref, _) => Center(
                    child: TextButton(
                      onPressed: () => showAddToPlaylistSheet(
                        context,
                        ref,
                        fixture.tracks.first,
                      ),
                      child: const Text('打开歌单选择'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          await tester.tap(find.text('打开歌单选择'));
          await Future<void>.delayed(const Duration(milliseconds: 25));
        });
        await tester.pumpAndSettle();
        expect(
          find.text('加入歌单'),
          findsOneWidget,
          reason: tester
              .widgetList<Text>(find.byType(Text))
              .map((text) => text.data)
              .join(' | '),
        );
        expect(find.text('测试歌单 400'), findsNothing);
        expect(find.byType(CupertinoSearchTextField), findsOneWidget);
        expect(find.text('测试歌单 200'), findsOneWidget);
        await _capture(tester, 'playlist-picker-$mode');
        await tester.enterText(find.byType(EditableText), '200');
        await tester.pumpAndSettle();
        expect(find.text('测试歌单 100'), findsNothing);
        expect(find.text('测试歌单 200'), findsOneWidget);
        await tester.tap(find.text('创建歌单'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('playlist-editor-name-field')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );

    testWidgets('private share shows the submitted recipient in $mode', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 867));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final fixture = (await tester.runAsync(
        () => PersonalProfileFixture.create(
          extraOverrides: [
            neteaseMessagesRepositoryProvider.overrideWith(
              (ref) =>
                  _ShareRepository(ref.read(neteaseMusicRepositoryProvider)),
            ),
          ],
        ),
      ))!;
      addTearDown(fixture.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: fixture.container,
          child: MaterialApp(
            theme: theme151(dark),
            debugShowCheckedModeBanner: false,
            builder: (_, child) => capture151Builder(child!),
            home: Scaffold(
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showPlaylistShareSheet(
                      context,
                      platform: MusicPlatform.netease,
                      playlistId: '82',
                      title: '晚风里的歌',
                      cover: profileFixtureCover,
                    ),
                    child: const Text('分享歌单'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('分享歌单'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('月下听歌'));
      await tester.pump();
      await tester.tap(find.text('发送'));
      await tester.pumpAndSettle();
      expect(find.text('已提交'), findsOneWidget);
      expect(find.byTooltip('其他分享'), findsOneWidget);
      await _capture(tester, 'private-share-submitted-$mode');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
