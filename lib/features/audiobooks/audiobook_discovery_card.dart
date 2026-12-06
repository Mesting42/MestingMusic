import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// The discovery entry uses an illustrated library mark with no catalogue
/// request. Actual covers are shown on the listening page.
class AudiobookDiscoveryCard extends StatelessWidget {
  const AudiobookDiscoveryCard({required this.onOpen, super.key});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = Theme.of(context).colorScheme;
    final dark = palette.brightness == Brightness.dark;
    final ink = dark ? const Color(0xFFF3E6FF) : const Color(0xFF352548);
    final gradient = dark
        ? const [Color(0xFF302440), Color(0xFF492B54)]
        : const [Color(0xFFF0E9F7), Color(0xFFE1D2F1)];
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 5, 22, 8),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        clipBehavior: Clip.antiAlias,
        child: Ink(
          decoration: BoxDecoration(gradient: LinearGradient(colors: gradient)),
          child: InkWell(
            key: const ValueKey('discovery-audiobooks-card'),
            onTap: onOpen,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 108),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 11, 13, 11),
                child: LayoutBuilder(
                  builder: (context, box) => Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '听书',
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(
                                    color: ink,
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            const SizedBox(height: 5),
                            Text(
                              '有声书 · 免费书库',
                              style: TextStyle(
                                color: ink.withValues(alpha: .82),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (box.maxWidth >= 237 &&
                          MediaQuery.textScalerOf(context).scale(14) < 23)
                        const ExcludeSemantics(child: _BookStack()),
                      const SizedBox(width: 6),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          color: ink.withValues(alpha: .09),
                          shape: BoxShape.circle,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: Icon(
                            CupertinoIcons.chevron_right,
                            color: ink,
                            size: 15,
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
      ),
    );
  }
}

class _BookStack extends StatelessWidget {
  const _BookStack();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 112,
    height: 75,
    child: Stack(
      children: [
        _book(8, 14, -.24, const Color(0xFF507178), Icons.landscape_outlined),
        _book(54, 14, .23, const Color(0xFFA56B67), CupertinoIcons.sun_max),
        _book(31, 4, -.045, const Color(0xFF534371), CupertinoIcons.moon_stars),
      ],
    ),
  );

  Widget _book(double x, double y, double angle, Color color, IconData icon) =>
      Positioned(
        left: x,
        top: y,
        child: Transform.rotate(
          angle: angle * math.pi / 2,
          child: Container(
            width: 46,
            height: 61,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: Colors.white30),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x40000000),
                  blurRadius: 6,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Icon(icon, size: 24, color: const Color(0xFFFFE2BA)),
          ),
        ),
      );
}
