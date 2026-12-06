import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../domain/kugou_chat_content.dart';

/// The room picker shows the first screen of faces, then a scrollable page
/// with the rest of the bundled table. The wire spelling remains unchanged.
class KugouRoomEmojiPanel extends StatefulWidget {
  const KugouRoomEmojiPanel({required this.onSelected, super.key});

  final ValueChanged<String>? onSelected;

  @override
  State<KugouRoomEmojiPanel> createState() => _KugouRoomEmojiPanelState();
}

class _KugouRoomEmojiPanelState extends State<KugouRoomEmojiPanel> {
  final _pages = PageController();
  int _page = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _turnTo(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _pages.jumpToPage(page);
    } else {
      _pages.animateToPage(
        page,
        duration: const Duration(milliseconds: 210),
        curve: Curves.easeOutCubic,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final names = KugouChatContent.emojiNames;
    const cellHeight = 42.0;
    final available = MediaQuery.sizeOf(context).height * .29;
    final rows = (available / cellHeight).floor().clamp(1, 4);
    final gridHeight = rows * cellHeight;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SizedBox(
          height: gridHeight + 36,
          child: LayoutBuilder(
            builder: (context, bounds) {
              final columns = ((bounds.maxWidth - 16) / 43).floor().clamp(
                1,
                bounds.maxWidth >= 390 ? 8 : 6,
              );
              final first = math.min(names.length, columns * rows);
              final pages = first == names.length ? 1 : 2;
              return Semantics(
                container: true,
                label: '聊天室表情',
                child: CustomPaint(
                  foregroundPainter: _EmojiOutline(
                    scheme.onSurface.withValues(alpha: .16),
                  ),
                  child: ClipPath(
                    clipper: const _EmojiClip(),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                      child: ColoredBox(
                        color: scheme.surface.withValues(alpha: .80),
                        child: Column(
                          children: [
                            const SizedBox(height: 8),
                            SizedBox(
                              height: gridHeight,
                              child: PageView.builder(
                                controller: _pages,
                                itemCount: pages,
                                onPageChanged: (value) =>
                                    setState(() => _page = value),
                                itemBuilder: (context, page) {
                                  final start = page == 0 ? 0 : first;
                                  final count = page == 0
                                      ? first
                                      : names.length - first;
                                  return GridView.builder(
                                    primary: false,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                    ),
                                    physics: page == 0
                                        ? const NeverScrollableScrollPhysics()
                                        : null,
                                    gridDelegate:
                                        SliverGridDelegateWithFixedCrossAxisCount(
                                          crossAxisCount: columns,
                                          mainAxisExtent: cellHeight,
                                        ),
                                    itemCount: count,
                                    itemBuilder: (context, index) {
                                      final name = names[start + index];
                                      return IconButton(
                                        tooltip: name,
                                        disabledColor: scheme.onSurfaceVariant,
                                        onPressed: widget.onSelected == null
                                            ? null
                                            : () => widget.onSelected!(
                                                '[/$name]',
                                              ),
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
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  for (var page = 0; page < pages; page++)
                                    Semantics(
                                      button: true,
                                      selected: _page == page,
                                      label: '表情第${page + 1}页',
                                      child: InkWell(
                                        key: ValueKey(
                                          'kugou-room-emoji-page-$page',
                                        ),
                                        onTap: () => _turnTo(page),
                                        child: SizedBox(
                                          width: 16,
                                          height: 28,
                                          child: Center(
                                            child: Container(
                                              width: 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: _page == page
                                                    ? scheme.onSurface
                                                    : null,
                                                border: Border.all(
                                                  color: scheme.onSurface
                                                      .withValues(alpha: .35),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// The glass fill and its hairline use one outline, including the pager tab.
Path _emojiShape(Size size) {
  final right = size.width - .5;
  final bottom = size.height - 10.5;
  final mid = size.width / 2;
  const radius = 16.0;
  return Path()
    ..moveTo(radius, .5)
    ..lineTo(right - radius, .5)
    ..quadraticBezierTo(right, .5, right, radius)
    ..lineTo(right, bottom - radius)
    ..quadraticBezierTo(right, bottom, right - radius, bottom)
    ..lineTo(mid + 25, bottom)
    ..cubicTo(mid + 16, bottom, mid + 20, bottom + 10, mid + 11, bottom + 10)
    ..lineTo(mid - 11, bottom + 10)
    ..cubicTo(mid - 20, bottom + 10, mid - 16, bottom, mid - 25, bottom)
    ..lineTo(radius, bottom)
    ..quadraticBezierTo(.5, bottom, .5, bottom - radius)
    ..lineTo(.5, radius)
    ..quadraticBezierTo(.5, .5, radius, .5)
    ..close();
}

class _EmojiClip extends CustomClipper<Path> {
  const _EmojiClip();
  @override
  Path getClip(Size size) => _emojiShape(size);

  @override
  bool shouldReclip(_EmojiClip oldClipper) => false;
}

class _EmojiOutline extends CustomPainter {
  const _EmojiOutline(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    _emojiShape(size),
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke,
  );

  @override
  bool shouldRepaint(_EmojiOutline oldDelegate) => oldDelegate.color != color;
}
