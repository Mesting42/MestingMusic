import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/shared/media/persistent_network_image_cache.dart';
import 'package:mesting_music/shared/media/artwork_refresh_coordinator.dart';
import 'package:mesting_music/shared/widgets/artwork_image.dart';
import 'package:mesting_music/shared/widgets/beta_glass_controls.dart';
import 'package:mesting_music/shared/widgets/retained_artwork_frame.dart';

import 'release_130_artwork_reveal_test.dart' show bluePng, waitFor;

void main() {
  testWidgets(
    '674 covers load by paint viewport and decoded pixels survive a return',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(400, 400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final root = Directory.systemTemp.createTempSync('mesting-artwork244-');
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      final requests = <int>[];
      final release = <int, Completer<void>>{};
      var peak = 0;
      var active = 0;
      final png = (await tester.runAsync(bluePng))!;
      final cache = PersistentNetworkImageCache(
        directoryProvider: () async => root,
        client: MockClient((request) async {
          final index = int.parse(request.url.pathSegments.last);
          requests.add(index);
          active++;
          if (active > peak) peak = active;
          try {
            await release.putIfAbsent(index, Completer<void>.new).future;
            return http.Response.bytes(png, 200);
          } finally {
            active--;
          }
        }),
      );
      await tester.runAsync(cache.initialize);
      final built = <int>{};
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView.builder(
              controller: scroll,
              cacheExtent: 250,
              itemExtent: 80,
              itemCount: 674,
              itemBuilder: (_, index) {
                built.add(index);
                return Row(
                  children: [
                    ArtworkImage(
                      key: ValueKey(index),
                      uri: 'https://perf244.example/$index',
                      width: 52,
                      height: 52,
                      networkImageCache: cache,
                      persistentNetworkCacheKey: 'fixture-244',
                    ),
                    Text('row $index'),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await waitFor(tester, () => requests.length >= 3);
      expect(peak, 3);
      expect(built.length, greaterThan(5));
      expect(requests, everyElement(lessThan(5)));
      expect(find.byType(BetaActivityIndicator), findsNothing);
      final initial = requests.length;
      // Fast movement runs while the original HTTP jobs are still occupied.
      // Removing rows must drop their queued reads, including cache extent rows.
      final gesture = await tester.startGesture(const Offset(170, 320));
      for (var i = 0; i < 14; i++) {
        await gesture.moveBy(const Offset(0, -116));
        await tester.pump(const Duration(microseconds: 8333));
      }
      await gesture.up();
      for (final item in release.values.toList()) {
        item.complete();
      }
      await tester.pump(const Duration(milliseconds: 20));
      expect(requests.length, initial);
      scroll.jumpTo(4800);
      await waitFor(tester, () => requests.any((index) => index >= 60));
      final fresh = requests.skip(initial).toList();
      expect(fresh, everyElement(inInclusiveRange(60, 64)));
      expect(peak, lessThanOrEqualTo(3));

      // Cancel the destination while its files are still active. The original
      // first screen should decode normally on return and then paint warm.
      scroll.jumpTo(0);
      await tester.pump();
      final painted = find.descendant(
        of: find.byKey(const ValueKey(0)),
        matching: find.byType(RetainedArtworkFrame),
      );
      bool ready() =>
          painted.evaluate().isNotEmpty &&
          find
              .descendant(of: painted, matching: find.byType(RawImage))
              .evaluate()
              .isNotEmpty;
      for (var i = 0; i < 95 && !ready(); i++) {
        for (final item in release.values.toList()) {
          if (!item.isCompleted) item.complete();
        }
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 12)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(ready(), isTrue);
      final zeroReads = requests.where((index) => index == 0).length;
      scroll.jumpTo(4800);
      await tester.pump();
      // Exercise Flutter's warm cache independently of the prepared-frame LRU.
      artworkRefreshCoordinator.dispose();
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(ready(), isTrue);
      expect(requests.where((index) => index == 0).length, zeroReads);
      debugPrint(
        'PERF244_COVERS ${jsonEncode({'songs': 674, 'firstStartsWithHeldRequests': initial, 'peakRequests': peak, 'warmFirstCoverDownloads': zeroReads})}',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      for (final item in release.values) {
        if (!item.isCompleted) item.complete();
      }
      await waitFor(tester, () => active == 0);
      await tester.pump(const Duration(seconds: 1));
      expect(tester.takeException(), isNull);
    },
  );

  test('broken resized alias invalidates the displayed cache file', () async {
    final root = await Directory.systemTemp.createTemp(
      'mesting-artwork244-alias-',
    );
    final png = await bluePng();
    var reads = 0;
    final cache = PersistentNetworkImageCache(
      directoryProvider: () async => root,
      client: MockClient((_) async {
        reads++;
        return http.Response.bytes(png, 200);
      }),
    );
    const large = 'https://p1.music.126.net/perf244.jpg?param=768y768';
    const small = 'https://p1.music.126.net/perf244.jpg?param=192y192';
    final file = (await cache.resolve(cacheKey: 'fixture', url: large))!;
    expect(
      cache.peekForViewport(cacheKey: 'fixture', url: small).file?.path,
      file.path,
    );
    await cache.invalidate(
      cacheKey: 'fixture',
      url: small,
      displayedFile: file,
    );
    expect(cache.peekForViewport(cacheKey: 'fixture', url: small).file, isNull);
    expect(await file.exists(), isFalse);
    expect(await cache.resolve(cacheKey: 'fixture', url: small), isNotNull);
    expect(reads, 2);
  });
}
