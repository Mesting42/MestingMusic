import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
      PlayerMenuAction('choose-source', '选择音乐来源', Icons.cell_tower),
    ],
  ];

  for (final (label, action) in [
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
      expect(find.text('歌词与外观'), findsOneWidget);
      if (action == 'choose-source' || action == 'kugou-friend-listen') {
        expect(find.text(label), findsOneWidget);
        expect(
          find.ancestor(
            of: find.text(label),
            matching: find.byType(TextButton),
          ),
          findsOneWidget,
        );
      }
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(selected, action);
    });
  }
}
