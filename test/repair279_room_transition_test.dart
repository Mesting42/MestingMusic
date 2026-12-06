import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_motion.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_stage.dart';

class _PersistentPart extends StatefulWidget {
  const _PersistentPart({
    required this.onMount,
    required this.child,
    super.key,
  });
  final VoidCallback onMount;
  final Widget child;
  @override
  State<_PersistentPart> createState() => _PersistentPartState();
}

class _PersistentPartState extends State<_PersistentPart> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _RoomHarness extends StatefulWidget {
  const _RoomHarness({this.reduced = false, super.key});
  final bool reduced;
  @override
  State<_RoomHarness> createState() => _RoomHarnessState();
}

class _RoomHarnessState extends State<_RoomHarness> {
  final motion = KugouRoomMotion();
  int recordMounts = 0, lyricMounts = 0;
  final recordKey = GlobalKey();
  final lyricKey = GlobalKey();
  String _line =
      'A longer line\nWraps completely\nWithout scrolling\nNext lyric line';

  void changeLyric(String line) => setState(() => _line = line);

  @override
  void dispose() {
    motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: ThemeData.dark(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: widget.reduced),
      child: child!,
    ),
    home: Builder(
      builder: (context) => Scaffold(
        resizeToAvoidBottomInset: false,
        body: KugouFriendRoomStage(
          motion: motion,
          header: const Text('Mesting'),
          members: const Center(child: Text('Two listeners')),
          status: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Together for 12 minutes'),
              TextButton(
                onPressed: () => unawaited(
                  showKugouRoomChat(
                    context: context,
                    motion: motion,
                    builder: (context) => Column(
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Close chat'),
                        ),
                        Expanded(
                          child: ListView(
                            children: List.generate(
                              40,
                              (i) => Text('Room message $i'),
                            ),
                          ),
                        ),
                        const TextField(key: ValueKey('chat-composer')),
                      ],
                    ),
                  ),
                ),
                child: const Text('Open chat'),
              ),
            ],
          ),
          artwork: _PersistentPart(
            key: recordKey,
            onMount: () => recordMounts++,
            child: const ColoredBox(color: Colors.blue),
          ),
          lyrics: _PersistentPart(
            key: lyricKey,
            onMount: () => lyricMounts++,
            child: Text(
              _line,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 22),
            ),
          ),
          song: const SizedBox(
            height: 60,
            child: Text('Current song and artist'),
          ),
          compactSong: const SizedBox(
            height: 60,
            child: Text('Current song and artist'),
          ),
          playbackDock: const SizedBox(
            key: ValueKey('transport'),
            height: 168,
            child: Text('Previous / Pause / Next'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  Future<_RoomHarnessState> mount(
    WidgetTester tester, {
    double height = 868,
    bool reduced = false,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(411, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final key = GlobalKey<_RoomHarnessState>();
    await tester.pumpWidget(_RoomHarness(key: key, reduced: reduced));
    await tester.pump();
    return key.currentState!;
  }

  testWidgets('record frame stays fixed across lyric wrapping', (tester) async {
    final room = await mount(tester, height: 698);
    final record = find.byKey(room.recordKey);
    final before = tester.getRect(record);
    room.changeLyric('Short');
    await tester.pump();
    expect(tester.getRect(record), before);
    expect(find.byType(SingleChildScrollView), findsNothing);
  });

  testWidgets(
    'chat moves the original record and lyric, and back restores both',
    (tester) async {
      final room = await mount(tester);
      final recordState = tester.state(find.byKey(room.recordKey));
      final lyricState = tester.state(find.byKey(room.lyricKey));
      final record = tester.getRect(find.byKey(room.recordKey));
      final lyric = tester.getRect(find.byKey(room.lyricKey));
      await tester.tap(find.text('Open chat'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      final middle = tester.getRect(find.byKey(room.recordKey));
      expect(middle.top, lessThan(record.top));
      expect(middle.width, closeTo(record.width, .001));
      expect(middle.height, closeTo(record.height, .001));
      expect(room.motion.value, inExclusiveRange(0, 1));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(room.lyricKey)).top,
        lessThan(lyric.top),
      );
      expect(tester.state(find.byKey(room.recordKey)), same(recordState));
      expect(tester.state(find.byKey(room.lyricKey)), same(lyricState));
      expect([room.recordMounts, room.lyricMounts], [1, 1]);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(room.recordKey)), record);
      expect(tester.getRect(find.byKey(room.lyricKey)), lyric);
      expect([room.recordMounts, room.lyricMounts], [1, 1]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a cancelled drag returns the same stage to the open chat position',
    (tester) async {
      final room = await mount(tester);
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      final opened = tester.getRect(find.byKey(room.recordKey));
      final top = tester.getTopLeft(find.byType(BottomSheet));
      final gesture = await tester.startGesture(top + const Offset(140, 10));
      await gesture.moveBy(const Offset(0, 20));
      await gesture.moveBy(const Offset(0, 80));
      await tester.pump(const Duration(milliseconds: 200));
      expect(room.motion.value, inExclusiveRange(.5, 1));
      expect(
        tester.getRect(find.byKey(room.recordKey)).top,
        greaterThan(opened.top),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      expect(room.motion.value, 1);
      expect(tester.getRect(find.byKey(room.recordKey)), opened);
      await tester.tap(find.byKey(const ValueKey('kugou-room-chat-collapse')));
      await tester.pumpAndSettle();
      expect(room.motion.value, 0);
      expect([room.recordMounts, room.lyricMounts], [1, 1]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'keyboard keeps the composer visible without moving the compact stage',
    (tester) async {
      final room = await mount(tester);
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      final opened = tester.getRect(find.byKey(room.recordKey));
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(const ValueKey('chat-composer'))).bottom,
        lessThanOrEqualTo(568),
      );
      expect(tester.getRect(find.byKey(room.recordKey)), opened);
      expect(tester.takeException(), isNull);
    },
  );

  for (final height in [700.0, 868.0]) {
    testWidgets(
      'wrapped lyrics and all transport controls fit a $height viewport',
      (tester) async {
        final room = await mount(tester, height: height);
        final lyric = tester.getRect(find.byKey(room.lyricKey));
        final dock = tester.getRect(find.byKey(const ValueKey('transport')));
        final record = tester.getRect(find.byKey(room.recordKey));
        expect(record.bottom, lessThanOrEqualTo(lyric.top));
        expect(lyric.bottom, lessThanOrEqualTo(dock.top - 60));
        expect(dock.bottom, lessThanOrEqualTo(height));
        expect(find.byType(Scrollable), findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'reduced motion retains one record and restores the normal layout',
    (tester) async {
      final room = await mount(tester, reduced: true);
      final record = tester.getRect(find.byKey(room.recordKey));
      await tester.tap(find.text('Open chat'));
      await tester.pumpAndSettle();
      expect(
        tester.getRect(find.byKey(room.recordKey)).top,
        lessThan(record.top),
      );
      await tester.tap(find.byKey(const ValueKey('kugou-room-chat-collapse')));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byKey(room.recordKey)), record);
      expect([room.recordMounts, room.lyricMounts], [1, 1]);
      expect(tester.takeException(), isNull);
    },
  );
}
