import 'support/ui_fix_capture.dart';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/features/experience/presentation/player_compact_menu.dart';
import 'package:mesting_music/features/experience/presentation/player_menu_model.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_conversation_visibility.dart';
import 'package:mesting_music/shared/widgets/chat_message_input.dart';
import 'package:mesting_music/shared/widgets/collection_track_search.dart';
import 'package:mesting_music/shared/widgets/scroll_viewport_edges.dart';

void main() {
  setUpAll(() async {
    LiquidGlassWidgets.initialize();
    await initializeUiFixCapture();
  });
  test(
    'removed conversations survive restore and return only for a newer message',
    () async {
      Map<String, int> saved = {};
      final visibility = NeteaseConversationVisibility(
        persist: (value) async {
          saved = value;
        },
      );
      await visibility.remove({'peer': 200});
      final restored = NeteaseConversationVisibility(restored: saved);
      expect(
        restored.hides('peer', DateTime.fromMillisecondsSinceEpoch(200)),
        isTrue,
      );
      expect(
        restored.hides('peer', DateTime.fromMillisecondsSinceEpoch(201)),
        isFalse,
      );
      expect(
        NeteaseConversationVisibility().hides(
          'peer',
          DateTime.fromMillisecondsSinceEpoch(100),
        ),
        isFalse,
      );
      await visibility.remove({'peer': 150});
      expect(
        visibility.hides('peer', DateTime.fromMillisecondsSinceEpoch(190)),
        isTrue,
      );
    },
  );
  test('failed persistence leaves inbox visible', () async {
    final visibility = NeteaseConversationVisibility(
      persist: (_) async =>
          throw const FileSystemException('fixture write failure'),
    );
    await expectLater(
      visibility.remove({'peer': 200}),
      throwsA(isA<FileSystemException>()),
    );
    expect(
      visibility.hides('peer', DateTime.fromMillisecondsSinceEpoch(100)),
      isFalse,
    );
  });

  testWidgets(
    'send cap touches the exact capsule boundary in light and dark themes',
    (tester) async {
      final controller = TextEditingController(text: '草稿');
      addTearDown(controller.dispose);
      for (final brightness in Brightness.values) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 320,
                  child: ChatMessageInput(
                    controller: controller,
                    hintText: '发送消息…',
                    disabled: false,
                    sending: false,
                    emojiButton: const Icon(CupertinoIcons.smiley),
                    onSend: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        final capsule = tester.getRect(
          find.byKey(const ValueKey('chat-message-input')),
        );
        final send = tester.getRect(
          find.byKey(const ValueKey('chat-message-send')),
        );
        expect(send.right, capsule.right);
        expect(send.top, capsule.top);
        expect(send.bottom, capsule.bottom);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'root-overlay collection search stays within its scrolling viewport',
    (tester) async {
      final scroll = ScrollController();
      final text = TextEditingController();
      addTearDown(scroll.dispose);
      addTearDown(text.dispose);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Column(
                children: [
                  const SizedBox(
                    height: 150,
                    child: Center(child: Text('固定标题')),
                  ),
                  Expanded(
                    child: ListView(
                      controller: scroll,
                      children: [
                        CollectionSearchField(
                          controller: text,
                          onChanged: (_) {},
                          onClear: text.clear,
                        ),
                        const SizedBox(height: 1600),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      scroll.jumpTo(24);
      await tester.pump();
      final glass = find.byKey(const ValueKey('collection-search-glass'));
      expect(glass.hitTestable(at: const Alignment(0, -.7)), findsNothing);
      expect(glass.hitTestable(at: const Alignment(0, .7)), findsOneWidget);
      scroll.jumpTo(90);
      await tester.pump();
      expect(glass.hitTestable(), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  final groups = [
    [
      const PlayerMenuAction('mode', '待播列表与播放模式', CupertinoIcons.list_bullet),
      const PlayerMenuAction('effects', '音效', CupertinoIcons.waveform),
      const PlayerMenuAction('fullscreen-lyrics', '全屏歌词', Icons.open_in_full),
      const PlayerMenuAction('comments', '歌曲评论', CupertinoIcons.chat_bubble),
      const PlayerMenuAction('share', '分享歌曲', CupertinoIcons.share),
      const PlayerMenuAction('download', '下载音乐', CupertinoIcons.arrow_down),
      const PlayerMenuAction(
        'playlist',
        '添加到歌单',
        CupertinoIcons.music_note_list,
      ),
      const PlayerMenuAction('sleep-timer', '定时关闭', CupertinoIcons.moon),
      const PlayerMenuAction('lyric-timing', '歌词时间调整', CupertinoIcons.time),
      const PlayerMenuAction(
        'player-orientation',
        '横屏播放器',
        CupertinoIcons.rectangle,
      ),
      const PlayerMenuAction('lyric-visuals', '歌词特效', CupertinoIcons.sparkles),
      const PlayerMenuAction(
        'netease-together-exit',
        '退出一起听',
        CupertinoIcons.arrow_right,
      ),
      const PlayerMenuAction(
        'choose-source',
        '选择音乐来源',
        CupertinoIcons.antenna_radiowaves_left_right,
      ),
      const PlayerMenuAction('mv', '观看 MV', CupertinoIcons.play),
    ],
  ];
  const disclosure = PlayerMenuDisclosure(
    title: '封面样式',
    current: '封面',
    actions: [PlayerMenuAction('cover', '封面', CupertinoIcons.photo)],
  );

  testWidgets(
    'compact menu keeps full actions reachable without a tall first-level list',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 560,
              child: CompactPlayerMenuContent(
                groups: groups,
                disclosure: disclosure,
                showHandle: false,
              ),
            ),
          ),
        ),
      );
      expect(find.text('歌词时间调整'), findsNothing);
      await tester.tap(find.text('歌词与外观'));
      await tester.pump();
      expect(find.text('歌词时间调整'), findsOneWidget);
      await tester.tap(find.text('封面样式'));
      await tester.pump();
      expect(find.text('封面'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上级'));
      await tester.pump();
      expect(find.text('歌词与外观'), findsOneWidget);
      await tester.tap(find.byTooltip('返回上级'));
      await tester.pump();
      await tester.tap(find.text('更多功能'));
      await tester.pump();
      expect(find.text('选择音乐来源'), findsOneWidget);
      expect(find.text('观看 MV'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'render approved controls and edge treatment for visual inspection',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final draft = TextEditingController();
      final scroll = ScrollController(initialScrollOffset: 60);
      addTearDown(draft.dispose);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RepaintBoundary(
              key: uiFixCaptureKey,
              child: ColoredBox(
                color: Colors.white,
                child: Column(
                  children: [
                    const SizedBox(
                      height: 48,
                      child: Center(child: Text('界面回归预览')),
                    ),
                    Expanded(
                      child: ScrollViewportEdges(
                        child: ListView.builder(
                          controller: scroll,
                          itemCount: 20,
                          itemBuilder: (_, i) => Material(
                            color: i.isEven
                                ? Colors.blueGrey.shade800
                                : Colors.blueGrey.shade900,
                            child: ListTile(
                              title: Text(
                                '邀请记录 $i',
                                style: const TextStyle(color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    ChatAttachmentPanel(
                      actions: [
                        ChatAttachmentAction('录制语音', CupertinoIcons.mic, () {}),
                        ChatAttachmentAction('图片', CupertinoIcons.photo, () {}),
                        ChatAttachmentAction(
                          '分享歌曲',
                          CupertinoIcons.music_note,
                          () {},
                        ),
                      ],
                    ),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ChatMessageInput(
                        controller: draft,
                        hintText: '发送消息…',
                        disabled: false,
                        sending: false,
                        emojiButton: const Icon(CupertinoIcons.smiley),
                        onSend: () {},
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      await captureUiFix(tester, 'chat-controls');
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: RepaintBoundary(
              key: uiFixCaptureKey,
              child: ColoredBox(
                color: const Color(0xff152c45),
                child: Column(
                  children: [
                    const Expanded(child: Center(child: Text('循迹 · 王子健'))),
                    SizedBox(
                      height: 520,
                      child: Material(
                        color: const Color(0xff253243),
                        child: CompactPlayerMenuContent(
                          groups: groups,
                          disclosure: disclosure,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await captureUiFix(tester, 'player-menu');
      expect(tester.takeException(), isNull);
    },
  );
}
