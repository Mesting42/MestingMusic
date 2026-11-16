import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/data/platform_library_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/shared/media/artwork_refresh_coordinator.dart';
import 'package:mesting_music/shared/widgets/artwork_loading_motion.dart';
import 'package:mesting_music/shared/widgets/beta_entrance_readiness.dart';
import 'package:mesting_music/shared/widgets/retained_artwork_frame.dart';

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:34567');
}

void main() {
  testWidgets(
    'one visible loading group sweeps once and stops while scrolling',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArtworkLoadingScope(
              child: ListView.builder(
                controller: scroll,
                itemCount: 60,
                itemExtent: 64,
                itemBuilder: (_, _) => const Align(
                  alignment: Alignment.centerLeft,
                  child: ArtworkLoadingSlot(width: 52, height: 52),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pump(const Duration(milliseconds: 281));
      expect(tester.hasRunningAnimations, isTrue);
      await tester.pump(const Duration(milliseconds: 1100));
      expect(tester.hasRunningAnimations, isFalse);
      await tester.pump(const Duration(seconds: 4));
      expect(tester.hasRunningAnimations, isFalse);
      final gesture = await tester.startGesture(const Offset(120, 400));
      await gesture.moveBy(const Offset(0, -100));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.hasRunningAnimations, isFalse);
      await gesture.up();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('covered entry has a static base and no loading ticker', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: BetaEntranceReadiness(
          ready: false,
          child: ArtworkLoadingScope(
            child: Center(
              child: ArtworkLoadingSlot(width: 42, height: 42, circular: true),
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 2));
    expect(find.byKey(const ValueKey('artwork-loading-base')), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('same account warm image paints immediately without a fade', (
    tester,
  ) async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
    final image = await tester.runAsync(
      () => recorder.endRecording().toImage(24, 24),
    );
    final info = ImageInfo(image: image!);
    addTearDown(info.dispose);
    const uri = 'https://fixture.example/avatar?id=1';
    artworkRefreshCoordinator.remember(uri, info, scope: 'account:1');
    addTearDown(artworkRefreshCoordinator.dispose);
    Widget app(String owner, String scope) => MaterialApp(
      home: RetainedArtworkFrame(
        uri: uri,
        scope: scope,
        owner: owner,
        image: null,
        fallback: const Text('waiting'),
        fit: BoxFit.cover,
        width: 42,
        height: 42,
        animateFirstFrame: true,
      ),
    );
    await tester.pumpWidget(app('1', 'account:1'));
    expect(find.byType(RawImage), findsOneWidget);
    expect(find.text('waiting'), findsNothing);
    expect(
      find.descendant(
        of: find.byType(RetainedArtworkFrame),
        matching: find.byType(FadeTransition),
      ),
      findsNothing,
    );
    // A second account cannot inherit the first account's retained pixels.
    await tester.pumpWidget(app('2', 'account:2'));
    expect(find.byType(RawImage), findsNothing);
    expect(find.text('waiting'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'liked cloud cover skips empty field and falls back to its own first track',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      const identity = PlatformSession(userId: '7', token: 'fixture');
      var omitOwnCover = false;
      final reads = <Uri>[];
      final api = MusicPlatformApi(
        server: _Server(),
        client: MockClient((request) async {
          reads.add(request.url);
          final data = request.url.path == '/user/playlist'
              ? {
                  'info': [
                    {
                      'listid': 11,
                      'name': '我喜欢',
                      'is_def': 2,
                      'type': 0,
                      'list_create_userid': 7,
                      'sizable_cover': '',
                      if (!omitOwnCover)
                        'imgurl': '//img.kugou.com/{size}/own.jpg',
                    },
                  ],
                }
              : {
                  'info': [
                    {
                      'hash': 'A',
                      'songname': 'Actual first song',
                      'albuminfo': {
                        'sizable_cover':
                            'https://img.kugou.com/{size}/first.jpg',
                      },
                    },
                  ],
                };
          return http.Response(
            jsonEncode({'status': 1, 'data': data}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      )..session = identity;
      PlatformLibraryRepository repository() =>
          PlatformLibraryRepository(database, api: api, identity: identity);
      final own = repository();
      expect(
        (await own.watchPlaylists().first).single.coverAsset,
        'https://img.kugou.com/400/own.jpg',
      );
      expect(reads, hasLength(1));
      own.dispose();
      omitOwnCover = true;
      final fallback = repository();
      final list = (await fallback.watchPlaylists().first).single;
      expect(list.coverAsset, 'https://img.kugou.com/400/first.jpg');
      expect(reads.last.queryParameters, containsPair('listid', '11'));
      expect(reads.last.queryParameters, containsPair('pagesize', '1'));
      expect(
        (await fallback.getPlaylist(list.id))!.coverAsset,
        list.coverAsset,
      );
      expect(reads, hasLength(3));
      fallback.dispose();
    },
  );

  test(
    'ordinary cloud playlists use their own first track when the list cover is absent',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      const identity = PlatformSession(userId: '7', token: 'fixture');
      var trackReads = 0;
      final api = MusicPlatformApi(
        server: _Server(),
        client: MockClient((request) async {
          if (request.url.path.contains('/track/')) trackReads++;
          final data = request.url.path == '/user/playlist'
              ? {
                  'info': [
                    {
                      'listid': 22,
                      'name': '我的2023年度歌单',
                      'type': 0,
                      'list_create_userid': 7,
                      'sizable_cover': '',
                    },
                  ],
                }
              : {
                  'info': [
                    {
                      'hash': 'B',
                      'songname': '年度歌曲',
                      'albuminfo': {
                        'sizable_cover': 'https://img.kugou.com/400/annual.jpg',
                      },
                    },
                  ],
                };
          return http.Response(
            jsonEncode({'status': 1, 'data': data}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      )..session = identity;
      final repository = PlatformLibraryRepository(
        database,
        api: api,
        identity: identity,
      );
      final playlist = (await repository.watchPlaylists().first).single;
      expect(playlist.coverAsset, isEmpty);
      expect(trackReads, 0);
      final covers = await Future.wait([
        repository.firstSongCover(playlist.id),
        repository.firstSongCover(playlist.id),
      ]);
      expect(covers, everyElement('https://img.kugou.com/400/annual.jpg'));
      expect(trackReads, 1);
      repository.dispose();
    },
  );

  test(
    'cover failures can be retried and retired account results stay empty',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      const identity = PlatformSession(userId: '7', token: 'fixture');
      const replacement = PlatformSession(userId: '8', token: 'other-fixture');
      var attempts = 0;
      final pending = Completer<http.Response>();
      final api = MusicPlatformApi(
        server: _Server(),
        client: MockClient((request) async {
          if (request.url.path == '/user/playlist') {
            return http.Response(
              jsonEncode({
                'status': 1,
                'data': {
                  'info': [
                    {'listid': 22, 'name': 'missing', 'sizable_cover': ''},
                  ],
                },
              }),
              200,
            );
          }
          attempts++;
          if (attempts == 1) throw const SocketException('fixture');
          return pending.future;
        }),
      )..session = identity;
      final repository = PlatformLibraryRepository(
        database,
        api: api,
        identity: identity,
      );
      final playlist = (await repository.watchPlaylists().first).single;
      expect(await repository.firstSongCover(playlist.id), isEmpty);
      final next = repository.firstSongCover(playlist.id);
      final joined = repository.firstSongCover(playlist.id);
      await Future<void>.delayed(Duration.zero);
      expect(
        attempts,
        2,
        reason: 'A temporary failure must not become a cached empty cover',
      );
      api.session = replacement;
      repository.dispose();
      pending.complete(
        http.Response(
          '{"status":1,"data":{"info":[{"sizable_cover":"https://img.kugou.com/old-owner.jpg"}]}}',
          200,
        ),
      );
      expect(await next, isEmpty);
      expect(await joined, isEmpty);
    },
  );
}
