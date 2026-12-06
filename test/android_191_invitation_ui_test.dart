import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/presentation/together_invitation_card.dart';

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('invitation controls fit a narrow ${brightness.name} screen', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(285, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var joins = 0;
      var closed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(textScaler: TextScaler.linear(1.35)),
              child: Column(
                children: [
                  TogetherInvitationBanner(
                    platform: '网易云音乐',
                    title: '一位昵称比较长的好友邀请你一起听',
                    song: 'Tonight (Best You Ever Had)',
                    artist: 'Ludacris / John Legend',
                    cover: '',
                    onJoin: () => joins++,
                    onClose: () => closed = true,
                  ),
                  TogetherInvitationCard(
                    title: 'Tonight (Best You Ever Had)',
                    artist: 'Ludacris / John Legend',
                    cover: '',
                    onJoin: () => joins++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('加入'));
      await tester.tap(find.text('加入一起听'));
      await tester.tap(find.byTooltip('关闭邀请提示'));
      expect(joins, 2);
      expect(closed, isTrue);
    });
  }
}
