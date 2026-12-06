import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassMotionMaterial, GlassRendererScope;
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';
import 'package:mesting_music/shared/widgets/beta_tab_motion.dart';

/// Paint observations cover a real viewport rather than merely asserting its
/// selected index: a distant tab must never paint unrelated intermediate pages.
class _PaintProbe extends CustomPainter {
  _PaintProbe(this.index, this.painted);
  final int index;
  final Set<int> painted;
  @override
  void paint(Canvas canvas, Size size) {
    painted.add(index);
    canvas.drawRect(Offset.zero & size, Paint()..color = Colors.blue);
  }

  @override
  bool shouldRepaint(covariant _PaintProbe oldDelegate) => false;
}

void main() {
  testWidgets('retained tabs only react to glass motion when painted', (
    tester,
  ) async {
    final motion = ValueNotifier(false);
    final selection = ValueNotifier(0);
    final builds = [0, 0];
    final pages = List<Widget>.generate(
      2,
      (index) => GlassMotionMaterial(
        builder: (_, quality, _) {
          builds[index]++;
          return Text('$index: $quality');
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: GlassRendererScope(
          performance: false,
          interaction: motion,
          child: ValueListenableBuilder<int>(
            valueListenable: selection,
            builder: (_, index, _) =>
                BetaRootTabViewport(index: index, children: pages),
          ),
        ),
      ),
    );
    selection.value = 1;
    await tester.pumpAndSettle();
    final departingBuilds = builds.first;
    motion.value = true;
    await tester.pump();
    expect(builds.first, departingBuilds);
    expect(find.text('1: 0.0').hitTestable(), findsOneWidget);
    selection.value = 0;
    await tester.pumpAndSettle();
    expect(find.text('0: 0.0').hitTestable(), findsOneWidget);
    motion.value = false;
    await tester.pump();
    expect(find.text('0: 1.0').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    motion.dispose();
    selection.dispose();
  });

  test(
    'retarget preserves both positions on reversal and keeps the visible strip adjacent through bursts',
    () {
      final motion = BetaTabMotion(0);
      motion.retarget(3, 1);
      final before = motion.positions(.35);
      motion.retarget(0, .35);
      expect(motion.positions(0), before);
      for (final index in [2, 1, 3, 0, 3, 1, 0]) {
        motion.retarget(index, .25);
        final positions = motion.positions(.5).values.toList()..sort();
        expect(positions.length, lessThanOrEqualTo(3));
        expect(positions.last - positions.first, lessThanOrEqualTo(2.00001));
        expect(positions.first, lessThanOrEqualTo(0));
        expect(positions.last, greaterThanOrEqualTo(0));
      }
      motion.settle();
      expect(motion.positions(1), {0: 0});
    },
  );
  testWidgets('distant root selection paints only its two endpoints', (
    tester,
  ) async {
    final selected = ValueNotifier(0);
    final painted = <int>{};
    await tester.pumpWidget(
      MaterialApp(
        home: ValueListenableBuilder<int>(
          valueListenable: selected,
          builder: (_, index, _) => BetaRootTabViewport(
            index: index,
            children: [
              for (var i = 0; i < 4; i++)
                CustomPaint(
                  painter: _PaintProbe(i, painted),
                  child: Text('tab$i'),
                ),
            ],
          ),
        ),
      ),
    );
    painted.clear();
    selected.value = 3;
    await tester.pump();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(
      painted.difference({0, 3}),
      isEmpty,
      reason: 'Root shortcuts must not paint unrelated intermediate pages',
    );
    expect(find.text('tab3').hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    selected.dispose();
  });

  testWidgets('rapid selection only composites viewport intersections', (
    tester,
  ) async {
    const viewportKey = ValueKey('composited-tab-viewport');
    final selected = ValueNotifier(0);
    final children = List<Widget>.generate(
      4,
      (index) => RepaintBoundary(
        key: ValueKey('composited-tab-$index'),
        child: ColoredBox(color: Colors.blue, child: Text('page $index')),
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: RepaintBoundary(
          key: viewportKey,
          child: ValueListenableBuilder<int>(
            valueListenable: selected,
            builder: (_, index, _) =>
                BetaRootTabViewport(index: index, children: children),
          ),
        ),
      ),
    );
    final viewport = tester.state<BetaRootTabViewportState>(
      find.byType(BetaRootTabViewport),
    );
    final original = tester.element(
      find.byKey(const ValueKey('composited-tab-0')),
    );

    void expectOnlyVisibleLayers() {
      final composited = <int>{};
      final viewportFinder = find.byKey(viewportKey);
      final viewportLayer = tester
          .renderObject<RenderRepaintBoundary>(viewportFinder)
          .debugLayer;
      final viewportLeft = tester.getTopLeft(viewportFinder).dx;
      for (var i = 0; i < children.length; i++) {
        final nodes = find
            .byKey(ValueKey('composited-tab-$i'), skipOffstage: false)
            .evaluate();
        if (nodes.isEmpty) continue;
        final page = nodes.single.renderObject! as RenderBox;
        final pageLayer = page.debugLayer as OffsetLayer?;
        if (pageLayer == null || !pageLayer.attached) continue;
        composited.add(i);

        // Check what the engine receives separately from the render object's
        // hit-test transform. A composited update must keep both in sync.
        final path = <Layer>[pageLayer];
        while (path.last.parent != viewportLayer) {
          path.add(path.last.parent!);
        }
        if (viewport.motionSettled) {
          // The visible tab keeps its original retained paint boundary at
          // rest. Translation layers are needed only while it moves.
          expect(path.skip(1).whereType<OffsetLayer>(), hasLength(1));
        }
        final transform = Matrix4.identity();
        for (var j = path.length - 1; j > 0; j--) {
          (path[j] as ContainerLayer).applyTransform(path[j - 1], transform);
        }
        final paintedLeft = MatrixUtils.transformPoint(
          transform,
          pageLayer.offset,
        ).dx;
        expect(
          paintedLeft,
          closeTo(page.localToGlobal(Offset.zero).dx - viewportLeft, .001),
        );
      }
      expect(composited, viewport.paintedIndices);
    }

    for (final next in [1, 3, 2, 0]) {
      selected.value = next;
      await tester.pump();
      expectOnlyVisibleLayers();
      await tester.pump(const Duration(milliseconds: 140));
      expectOnlyVisibleLayers();
    }
    await tester.pumpAndSettle();
    expectOnlyVisibleLayers();
    expect(
      tester.element(find.byKey(const ValueKey('composited-tab-0'))),
      same(original),
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    selected.dispose();
  });

  testWidgets('settling a tab only updates consumers that observe settling', (
    tester,
  ) async {
    var visibleBuilds = 0;
    var selectedBuilds = 0;
    final settled = <bool>[];
    final child = Column(
      children: [
        Builder(
          builder: (context) {
            BetaTabVisibility.of(context);
            visibleBuilds++;
            return const SizedBox.shrink();
          },
        ),
        Builder(
          builder: (context) {
            BetaTabVisibility.selectedOf(context);
            selectedBuilds++;
            return const SizedBox.shrink();
          },
        ),
        Builder(
          builder: (context) {
            settled.add(BetaTabVisibility.settledOf(context));
            return const SizedBox.shrink();
          },
        ),
      ],
    );

    Future<void> show({required bool motionSettled}) => tester.pumpWidget(
      BetaTabVisibility(
        visible: true,
        motionSettled: motionSettled,
        child: child,
      ),
    );

    await show(motionSettled: false);
    await show(motionSettled: true);

    expect(settled, [false, true]);
    expect(visibleBuilds, 1);
    expect(selectedBuilds, 1);
  });

  testWidgets(
    'hidden visited tabs do not rebuild for another tabs settling or keep ticking',
    (tester) async {
      final selected = ValueNotifier(0);
      var hiddenBuilds = 0;
      final children = <Widget>[
        const Text('zero'),
        Builder(
          builder: (context) {
            BetaTabVisibility.of(context);
            BetaTabVisibility.settledOf(context);
            hiddenBuilds++;
            return const Text('one');
          },
        ),
        const Text('two'),
        const Text('three'),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<int>(
            valueListenable: selected,
            builder: (_, index, _) =>
                BetaRootTabViewport(index: index, children: children),
          ),
        ),
      );
      selected.value = 1;
      await tester.pumpAndSettle();
      selected.value = 0;
      await tester.pumpAndSettle();
      final before = hiddenBuilds;
      selected.value = 3;
      await tester.pumpAndSettle();
      expect(hiddenBuilds, before);
      expect(find.text('three').hitTestable(), findsOneWidget);
      expect(find.text('one').hitTestable(), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      selected.dispose();
    },
  );
}
