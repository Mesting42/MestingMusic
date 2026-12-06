import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_session_state.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_lyric_particles.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_layout.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_chat_message_body.dart';

void main() {
  testWidgets('long wrapped lyrics cannot push the transport dock offscreen', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var previous = 0, next = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 780),
            padding: EdgeInsets.only(bottom: 24),
            textScaler: TextScaler.linear(1.6),
          ),
          child: Scaffold(
            body: KugouFriendRoomLayout(
              content: ListView(
                key: const ValueKey('long-room-content'),
                children: [
                  Text(
                    List.filled(
                      80,
                      'A long lyric still wraps completely.',
                    ).join(' '),
                    style: const TextStyle(fontSize: 24),
                  ),
                ],
              ),
              playbackDock: SizedBox(
                key: const ValueKey('fixed-room-dock'),
                height: 120,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      tooltip: '上一首',
                      onPressed: () => previous++,
                      icon: const Icon(Icons.skip_previous),
                    ),
                    IconButton(
                      tooltip: '播放',
                      onPressed: () {},
                      icon: const Icon(Icons.play_arrow),
                    ),
                    IconButton(
                      tooltip: '下一首',
                      onPressed: () => next++,
                      icon: const Icon(Icons.skip_next),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final before = tester.getRect(
      find.byKey(const ValueKey('fixed-room-dock')),
    );
    expect(before.bottom, lessThanOrEqualTo(756));
    await tester.drag(
      find.byKey(const ValueKey('long-room-content')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byKey(const ValueKey('fixed-room-dock'))),
      before,
    );
    await tester.tap(find.byTooltip('上一首'));
    await tester.tap(find.byTooltip('下一首'));
    expect([previous, next], [1, 1]);
    expect(tester.takeException(), isNull);
  });
  test('native together counter is seconds and differs from duration', () {
    final pulse = KugouFriendHeartbeat.decode({
      'listen_with_ts': 18420,
      'duration': 36,
      'dress_id': 2,
    });
    expect(pulse.togetherTime, const Duration(hours: 5, minutes: 7));
    expect(pulse.dressId, 2);
    expect(formatKugouTogetherTime(pulse.togetherTime!), '5小时7分钟');
    expect(KugouFriendHeartbeat.decode({'duration': 36}).togetherTime, isNull);
    expect(
      KugouFriendHeartbeat.decode({'listen_with_ts': -1}).togetherTime,
      isNull,
    );
    expect(formatKugouTogetherTime(Duration.zero), '不到1分钟');
    expect(formatKugouTogetherTime(const Duration(minutes: 3)), '3分钟');
  });

  testWidgets('system text does not create an editable scroll focus', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: KugouChatMessageBody(text: 'Mesting邀请你一起听', selectable: false),
        ),
      ),
    );
    expect(find.text('Mesting邀请你一起听'), findsOneWidget);
    expect(find.byType(EditableText), findsNothing);
    expect(find.byType(SelectableText), findsNothing);
    await tester.drag(find.text('Mesting邀请你一起听'), const Offset(-80, 0));
    expect(
      FocusManager.instance.primaryFocus?.context?.widget is EditableText,
      isFalse,
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: KugouChatMessageBody(text: '普通私信仍可复制')),
      ),
    );
    expect(find.byType(SelectableText), findsOneWidget);
  });

  Widget lyric({
    required int index,
    bool seeking = false,
    bool reduced = false,
    String track = 'same-track',
  }) => MaterialApp(
    home: Scaffold(
      body: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Center(
          child: SizedBox(
            width: 320,
            child: KugouFriendLyricLine(
              trackId: track,
              index: index,
              position: Duration(milliseconds: index * 200),
              playing: true,
              seeking: seeking,
              text: index == 0 ? 'The first lyric line' : 'The next lyric line',
              style: const TextStyle(fontSize: 24, color: Colors.white),
            ),
          ),
        ),
      ),
    ),
  );

  Future<void> warm(WidgetTester tester, {bool reduced = false}) async {
    await tester.pumpWidget(lyric(index: 0, reduced: reduced));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 80)),
    );
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }

  testWidgets('natural lyric advance scatters once and releases the old line', (
    tester,
  ) async {
    await warm(tester);
    await tester.pumpWidget(lyric(index: 1));
    expect(
      find.byKey(const ValueKey('kugou-room-lyric-particles')),
      findsOneWidget,
    );
    expect(find.text('The first lyric line'), findsNothing);
    await tester.pump(const Duration(milliseconds: 600));
    expect(
      find.byKey(const ValueKey('kugou-room-lyric-particles')),
      findsNothing,
    );
    expect(find.text('The next lyric line'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final scenario in ['seek', 'track-change', 'reduced-motion']) {
    testWidgets('lyric $scenario does not animate stale text', (tester) async {
      await warm(tester, reduced: scenario == 'reduced-motion');
      await tester.pumpWidget(
        lyric(
          index: 1,
          seeking: scenario == 'seek',
          track: scenario == 'track-change' ? 'different-track' : 'same-track',
          reduced: scenario == 'reduced-motion',
        ),
      );
      expect(
        find.byKey(const ValueKey('kugou-room-lyric-particles')),
        findsNothing,
      );
      expect(find.text('The next lyric line'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
