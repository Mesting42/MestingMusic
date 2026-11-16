import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/shared/widgets/artwork_reveal_boundary.dart';
import 'package:mesting_music/shared/widgets/artwork_scroll_frontier.dart';

void main() {
  testWidgets(
    'unresolved artwork cannot fence fast scrolling or hide song titles',
    (tester) async {
      final scroll = ScrollController();
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ArtworkRevealBoundary(
              child: ListView.builder(
                controller: scroll,
                itemCount: 1000,
                itemExtent: 72,
                itemBuilder: (_, index) => ArtworkPendingContent(
                  child: ListTile(
                    leading: const SizedBox.square(
                      dimension: 48,
                      child: ColoredBox(color: Colors.grey),
                    ),
                    title: Text('song $index'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('song 0'), findsOneWidget);
      expect(ArtworkScrollFrontier.of(scroll.position), isNull);
      await tester.fling(find.byType(ListView), const Offset(0, -1600), 6000);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(scroll.offset, greaterThan(1600));
      expect(tester.takeException(), isNull);
      scroll.jumpTo(72 * 900);
      await tester.pump();
      expect(find.text('song 900'), findsOneWidget);
      expect(ArtworkScrollFrontier.of(scroll.position), isNull);
    },
  );
}
