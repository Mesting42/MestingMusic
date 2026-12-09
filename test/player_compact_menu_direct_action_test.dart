import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/shared/widgets/beta_glass_menu_item.dart';
import 'package:mesting_music/features/experience/presentation/player_compact_menu.dart';
import 'package:mesting_music/features/experience/presentation/player_menu_model.dart';

void main() {
  const groups = [
    [
      PlayerMenuAction('mode', '待播列表', Icons.queue_music),
      PlayerMenuAction('queue', '待播列表', Icons.queue_music),
      PlayerMenuAction('kugou-friend-listen', '一起听', Icons.people_outline),
      PlayerMenuAction('mv', '观看 MV', Icons.video_library_outlined),
      PlayerMenuAction('lyric-timing', '歌词时间调整', Icons.timer_outlined),
      PlayerMenuAction(
        'player-orientation',
        '横屏播放器',
        Icons.stay_current_landscape_rounded,
      ),
      PlayerMenuAction('fullscreen-cover', '全屏封面', Icons.wallpaper_rounded),
      PlayerMenuAction('choose-source', '选择音乐来源', Icons.cell_tower),
    ],
  ];

  testWidgets('landscape shortcuts are centered at an asymmetric cutout', (
    tester,
  ) async {
    const menu = ValueKey('landscape-player-menu');
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(
              size: Size(800, 400),
              padding: EdgeInsets.only(left: 58, right: 8),
            ),
            child: Center(
              child: SizedBox(
                width: 368,
                child: CompactPlayerMenuContent(
                  key: menu,
                  groups: groups,
                  landscapeGrid: true,
                  showHandle: false,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final grid = find.byKey(const ValueKey('compact-player-menu-grid'));
    final outer = tester.getRect(find.byKey(menu));
    final inner = tester.getRect(grid);
    expect(inner.left - outer.left, outer.right - inner.right);
  });

  testWidgets('appearance opens at the first action in a short menu', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 420,
            height: 205,
            child: CompactPlayerMenuContent(groups: groups),
          ),
        ),
      ),
    );
    final group = find.text('歌词与外观').hitTestable();
    final scroll = find.byType(Scrollable);
    await tester.scrollUntilVisible(group, 110, scrollable: scroll);
    expect(
      tester.state<ScrollableState>(scroll).position.pixels,
      greaterThan(0),
    );
    await tester.tap(group);
    await tester.pumpAndSettle();
    expect(tester.state<ScrollableState>(scroll).position.pixels, 0);
    expect(find.text('横屏播放器').hitTestable(), findsOneWidget);
  });

  for (final (label, action) in [
    ('横屏播放器', 'player-orientation'),
    ('全屏封面', 'fullscreen-cover'),
    ('一起听', 'kugou-friend-listen'),
    ('观看 MV', 'mv'),
    ('选择音乐来源', 'choose-source'),
  ]) {
    testWidgets('$label 直接返回歌曲操作', (tester) async {
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await Navigator.of(context).push<String>(
                    MaterialPageRoute(
                      builder: (_) => const Scaffold(
                        body: CompactPlayerMenuContent(groups: groups),
                      ),
                    ),
                  );
                },
                child: const Text('打开'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      expect(find.text('待播列表'), findsNothing);
      expect(find.text('更多功能'), findsNothing);
      expect(find.text('歌词与外观').hitTestable(), findsOneWidget);
      if (action == 'fullscreen-cover' || action == 'player-orientation') {
        expect(find.text(label), findsNothing);
        await tester.tap(find.text('歌词与外观').hitTestable());
        await tester.pumpAndSettle();
      }
      final pressable = find.ancestor(
        of: find.text(label),
        matching: find.byType(BetaGlassMenuItem),
      );
      expect(pressable, findsOneWidget);
      final scale = find.descendant(
        of: pressable,
        matching: find.byType(AnimatedScale),
      );
      final press = await tester.startGesture(tester.getCenter(pressable));
      await tester.pump(const Duration(milliseconds: 180));
      expect(tester.widget<AnimatedScale>(scale).scale, lessThan(1));
      await press.cancel();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(scale).scale, 1);
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(selected, action);
    });
  }
}
