import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../shared/widgets/music_glass_material.dart';
import '../domain/kugou_chat_content.dart';

/// Uses the shipped table's original order and wire tokens on every page.
/// The panel is bounded so the message list remains scrollable on phones.
class KugouChatEmojiPanel extends StatefulWidget {
  const KugouChatEmojiPanel({required this.onSelected, super.key});

  final ValueChanged<String>? onSelected;

  @override
  State<KugouChatEmojiPanel> createState() => _KugouChatEmojiPanelState();
}

class _KugouChatEmojiPanelState extends State<KugouChatEmojiPanel> {
  int _page = 0;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: math.min(210, MediaQuery.sizeOf(context).height * .3),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / 44).floor().clamp(4, 9);
        final rows = ((constraints.maxHeight - 28) / 44).floor().clamp(1, 4);
        final perPage = rows * columns;
        final names = KugouChatContent.emojiNames;
        final pages = (names.length / perPage).ceil();
        return Column(
          children: [
            Expanded(
              child: PageView.builder(
                key: ValueKey(perPage),
                itemCount: pages,
                onPageChanged: (value) => setState(() => _page = value),
                itemBuilder: (context, page) {
                  final start = page * perPage;
                  final count = math.min(perPage, names.length - start);
                  return GridView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisExtent: 44,
                    ),
                    itemCount: count,
                    itemBuilder: (context, index) {
                      final name = names[start + index];
                      return IconButton(
                        tooltip: name,
                        style: IconButton.styleFrom(
                          backgroundColor: Colors.transparent,
                        ),
                        onPressed: widget.onSelected == null
                            ? null
                            : () => widget.onSelected!('[/$name]'),
                        icon: Image.asset(
                          KugouChatContent.emojiAsset(name)!,
                          width: 30,
                          height: 30,
                          excludeFromSemantics: true,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            SizedBox(
              height: 28,
              child: Center(
                child: Semantics(
                  label: '表情第${_page.clamp(0, pages - 1) + 1}页，共$pages页',
                  liveRegion: true,
                  excludeSemantics: true,
                  child: MusicGlassMaterial(
                    radius: 10,
                    blurSigma: 6,
                    tint: Theme.of(
                      context,
                    ).colorScheme.surface.withValues(alpha: .16),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (var page = 0; page < pages; page++)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 3,
                              ),
                              child: AnimatedContainer(
                                key: ValueKey('kugou-emoji-page-$page'),
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 180),
                                curve: Curves.easeInOutCubic,
                                width: page == _page ? 6 : 5,
                                height: page == _page ? 6 : 5,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Theme.of(context).colorScheme.onSurface
                                      .withValues(
                                        alpha: page == _page ? .78 : .22,
                                      ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}
