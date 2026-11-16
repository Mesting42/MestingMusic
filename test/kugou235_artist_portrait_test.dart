import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/data/platform_artwork.dart';
import 'package:mesting_music/features/music_platform/data/platform_category_search.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_artist_portrait.dart';
import 'package:mesting_music/features/music_platform/platform_category_search_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_artist_portrait.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_catalog_detail_page.dart';
import 'package:mesting_music/features/search/presentation/beta_category_search_results.dart';
import 'package:mesting_music/features/search/search_providers.dart';
import 'package:mesting_music/shared/widgets/artwork_image.dart';
import 'package:mesting_music/shared/widgets/beta_bottom_search.dart';

import 'support/pump_artwork_ready.dart';
import 'support/release_132_qa.dart';

const _avatar =
    'https://singerimg.kugou.com/uploadpic/softhead/400/fixture.jpg';

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:12345');
}

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async =>
      const PlatformSession(userId: 'listener', token: 'fixture');
}

class _Search extends MusicSearchController {
  @override
  MusicSearchState build() => const MusicSearchState(query: '潮汐');
}

http.Response _reply(Object data) => http.Response(
  jsonEncode({'status': 1, 'error_code': 0, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

MusicPlatformApi _api(Future<http.Response> Function(http.Request) respond) =>
    MusicPlatformApi(server: _Server(), client: MockClient(respond));

void main() {
  setUpAll(initialize132QA);

  test(
    'search reads official artist fields without using song artwork',
    () async {
      final api = _api(
        (_) async => _reply({
          'total': 2,
          'lists': [
            {
              'AuthorId': 11,
              'AuthorName': '潮汐歌手',
              'Avatar': _avatar.replaceFirst('/400/', '/{size}/'),
              'FirstFrameImage': 'https://image.test/dynamic-poster.jpg',
            },
            {
              'singerid': 12,
              'singername': '没有头像的歌手',
              'songs': [
                {'cover': 'https://image.test/song.jpg'},
              ],
            },
          ],
        }),
      );
      final page = await PlatformCategorySearchRepository(
        api,
      ).search('潮汐', PlatformSearchKind.artists);
      expect(page.items.map((artist) => artist.id), ['11', '12']);
      expect(page.items.first.title, '潮汐歌手');
      expect(page.items.first.cover, _avatar);
      expect(page.items.last.cover, isEmpty);
      expect(
        PlatformArtwork.artistPortrait({
          'Avatar': '',
          'sizable_avatar': _avatar,
        }),
        _avatar,
      );
    },
  );

  test('visible lookups coalesce and run at most three at a time', () async {
    var active = 0, peak = 0, calls = 0;
    final gate = Completer<void>();
    final api = _api((request) async {
      calls++;
      active++;
      if (active > peak) peak = active;
      await gate.future;
      active--;
      return _reply({
        'author_id': request.url.queryParameters['id'],
        'sizable_avatar': _avatar,
      });
    });
    final container = ProviderContainer(
      overrides: [musicPlatformApiProvider.overrideWithValue(api)],
    );
    addTearDown(container.dispose);
    for (var id = 11; id < 18; id++) {
      container.listen(artistPortraitProvider('$id'), (_, _) {});
    }
    final first = container.read(artistPortraitProvider('11').future);
    final duplicate = container.read(artistPortraitProvider('11').future);
    final pending = [
      for (var id = 12; id < 18; id++)
        container.read(artistPortraitProvider('$id').future),
    ];
    await Future<void>.delayed(Duration.zero);
    expect(calls, 3);
    expect(peak, 3);
    gate.complete();
    expect(
      await Future.wait([first, duplicate, ...pending]).timeout(
        const Duration(seconds: 3),
        onTimeout: () => throw StateError(
          'Portrait requests stalled: active=$active, calls=$calls, state='
          '${container.read(artistPortraitProvider('11'))}',
        ),
      ),
      everyElement(_avatar),
    );
    expect(calls, 7);
    expect(peak, 3);
  });

  test(
    'a mismatched identity cannot provide another artist portrait',
    () async {
      final container = ProviderContainer(
        overrides: [
          musicPlatformApiProvider.overrideWithValue(
            _api(
              (_) async =>
                  _reply({'author_id': '99', 'sizable_avatar': _avatar}),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      container.listen(artistPortraitProvider('11'), (_, _) {});
      expect(
        await container
            .read(artistPortraitProvider('11').future)
            .timeout(const Duration(seconds: 3)),
        isEmpty,
      );
    },
  );

  testWidgets('search and opened artist page display the same resolved portrait', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // Real image transport is checked by the anonymous metadata/CDN probe.
    // Seed a decoded fixture so this UI regression exercises route and binding.
    await tester.runAsync(() async {
      final codec = await ui.instantiateImageCodec(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
      final frame = await codec.getNextFrame();
      for (final size in [56, 80]) {
        final provider = ResizeImage.resizeIfNeeded(
          size,
          size,
          const NetworkImage(_avatar),
        );
        final key = await provider.obtainKey(ImageConfiguration.empty);
        PaintingBinding.instance.imageCache.putIfAbsent(
          key,
          () => OneFrameImageStreamCompleter(
            Future.value(ImageInfo(image: frame.image.clone())),
          ),
        );
      }
      frame.image.dispose();
      codec.dispose();
    });
    var portraits = 0;
    final api = _api((request) async {
      if (request.url.path == '/search/artist') {
        return _reply([
          {'singerid': 11, 'singername': '潮汐歌手'},
        ]);
      }
      if (request.url.path == '/artist/detail') {
        portraits++;
        expect(request.url.queryParameters['id'], '11');
        return _reply({'author_id': '11', 'sizable_avatar': _avatar});
      }
      expect(request.url.path, '/artist/audios');
      return _reply([]);
    });
    final container = ProviderContainer(
      overrides: [
        platformAccountProvider.overrideWith(_Account.new),
        musicSearchControllerProvider.overrideWith(_Search.new),
        musicPlatformApiProvider.overrideWithValue(api),
      ],
    );
    final host = BetaBottomSearchHost(location: '/', openMusicSearch: () {});
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: BetaCategorySearchResults()),
        ),
        GoRoute(
          path: '/music/catalog/:kind/:id',
          builder: (_, state) =>
              PlatformCatalogDetailPage(hit: state.extra! as PlatformSearchHit),
        ),
      ],
    );
    try {
      await container.read(platformAccountProvider.future);
      await container
          .read(categorySearchProvider.notifier)
          .select(PlatformSearchKind.artists);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp.router(
            theme: theme132(false),
            routerConfig: router,
            builder: (_, child) =>
                BetaBottomSearchScope(host: host, child: child!),
          ),
        ),
      );
      await pumpArtworkReady(tester);
      await tester.pumpAndSettle();
      expect(portraits, 1);
      await tester.runAsync(
        () => container
            .read(artistPortraitProvider('11').future)
            .timeout(const Duration(seconds: 3)),
      );
      await tester.pump();
      expect(
        tester
            .widget<ArtworkImage>(
              find.descendant(
                of: find.byType(KugouArtistPortrait),
                matching: find.byType(ArtworkImage),
              ),
            )
            .uri,
        _avatar,
      );
      await tester.tap(find.text('潮汐歌手'));
      await tester.pumpAndSettle();
      await pumpArtworkReady(tester);
      expect(find.byType(PlatformCatalogDetailPage), findsOneWidget);
      final portrait = find.descendant(
        of: find.byType(KugouArtistPortrait).hitTestable(),
        matching: find.byType(ArtworkImage),
      );
      expect(tester.widget<ArtworkImage>(portrait).uri, _avatar);
      expect(
        find.descendant(of: portrait, matching: find.byType(RawImage)),
        findsWidgets,
      );
      expect(portraits, 1);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      router.dispose();
      host.dispose();
      container.dispose();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    }
  });
}
