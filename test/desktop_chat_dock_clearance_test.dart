import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_design.dart';
import 'package:mesting_music/shared/widgets/beta_content_insets.dart';

void main() {
  testWidgets(
    '私聊固定输入区为桌面浮动播放条预留空间',
    (tester) async {
      const composer = ValueKey('chat-composer');
      const dock = ValueKey('floating-dock');
      final taps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Stack(
            fit: StackFit.expand,
            children: [
              BetaContentInsets(
                bottom: 80,
                child: PlatformPageFrame(
                  title: '聊天',
                  musicChrome: false,
                  childOwnsSongList: true,
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    child: TextButton(
                      key: composer,
                      onPressed: () => taps.add('sent'),
                      child: const Text('发送'),
                    ),
                  ),
                ),
              ),
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: 80,
                child: ColoredBox(key: dock, color: Colors.black),
              ),
            ],
          ),
        ),
      );
      expect(
        tester.getRect(find.byKey(composer)).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(dock)).top),
      );
      await tester.tap(find.byKey(composer));
      expect(taps, ['sent']);
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}
