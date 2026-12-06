import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_visuals.dart';

class _DeferredStore extends KugouRoomArtworkStore {
  final old = Completer<KugouRoomArtwork>();
  final fresh = Completer<KugouRoomArtwork>();
  @override
  Future<KugouRoomArtwork> resolve(String uri) =>
      uri == 'old' ? old.future : fresh.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'colored cover drives the background and disc, transparent text is ignored',
    () {
      final rgba = Uint8List.fromList([
        for (var i = 0; i < 200; i++) ...[30, 50, 180, 255],
        for (var i = 0; i < 80; i++) ...[250, 250, 250, 255],
        for (var i = 0; i < 400; i++) ...[255, 0, 0, 0],
      ]);
      final artwork = KugouRoomArtwork(color: kugouRoomArtworkColor(rgba));
      final hue = HSLColor.fromColor(artwork.color).hue;
      expect(hue, inInclusiveRange(220, 250));
      expect(HSLColor.fromColor(artwork.discColors[1]).hue, closeTo(hue, 1));
      expect(
        artwork.backgroundColor(Brightness.dark).computeLuminance(),
        lessThan(.1),
      );
      expect(
        artwork.backgroundColor(Brightness.light).computeLuminance(),
        greaterThan(.7),
      );
    },
  );

  test(
    'identical artwork shares one bounded decode and preserves cover hue',
    () async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(const Color(0xff284bb8), BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(16, 16);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      var reads = 0;
      final store = KugouRoomArtworkStore(
        readBytes: (_) async {
          reads++;
          return data!.buffer.asUint8List();
        },
      );
      final first = store.resolve('https://imge.kugou.com/test-cover.jpg');
      final again = store.resolve('https://imge.kugou.com/test-cover.jpg');
      expect(again, same(first));
      final artwork = await first;
      expect(reads, 1);
      expect(artwork.background, isNotNull);
      expect(HSLColor.fromColor(artwork.color).hue, inInclusiveRange(220, 240));
    },
  );

  testWidgets(
    'late old-cover results cannot overwrite the current room palette',
    (tester) async {
      final store = _DeferredStore();
      Widget frame(String uri) => MaterialApp(
        home: KugouRoomVisuals(
          uri: uri,
          store: store,
          builder: (context, artwork) =>
              ColoredBox(key: const ValueKey('palette'), color: artwork.color),
        ),
      );
      await tester.pumpWidget(frame('old'));
      await tester.pumpWidget(frame('new'));
      store.fresh.complete(const KugouRoomArtwork(color: Colors.blue));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ColoredBox>(find.byKey(const ValueKey('palette'))).color,
        Colors.blue,
      );
      store.old.complete(const KugouRoomArtwork(color: Colors.red));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ColoredBox>(find.byKey(const ValueKey('palette'))).color,
        Colors.blue,
      );
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
