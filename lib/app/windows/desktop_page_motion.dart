import 'package:flutter/material.dart';

const desktopPageEntrance = Duration(milliseconds: 175);
const desktopPageExit = Duration(milliseconds: 150);
const desktopPageLift = 9.0;
const desktopPageCurve = Curves.easeOutCubic;

/// Motion belongs to the destination pane. A fixed logical-pixel offset keeps
/// it subtle on maximized windows and identical on monitors with different DPI.
class DesktopPageMotion extends StatelessWidget {
  const DesktopPageMotion({
    required this.animation,
    required this.child,
    this.backdrop,
    this.lift = desktopPageLift,
    super.key,
  });

  final Animation<double> animation;
  final Widget child;
  final double lift;

  /// Navigator routes cover the previous route with a stationary surface.
  /// Retained tabs already put their previous pane offstage.
  final Color? backdrop;

  @override
  Widget build(BuildContext context) {
    final color = backdrop?.withValues(alpha: 1);
    if (MediaQuery.disableAnimationsOf(context)) {
      return color == null ? child : ColoredBox(color: color, child: child);
    }
    final progress = animation.drive(CurveTween(curve: desktopPageCurve));
    final content = AnimatedBuilder(
      animation: progress,
      child: FadeTransition(
        opacity: progress.drive(Tween(begin: .55, end: 1.0)),
        child: child,
      ),
      builder: (context, child) => Transform.translate(
        key: const ValueKey('desktop-page-motion'),
        offset: Offset(0, (1 - progress.value) * lift),
        child: child,
      ),
    );
    return ClipRect(
      child: color == null
          ? content
          : AnimatedBuilder(
              animation: animation,
              child: ColoredBox(
                key: const ValueKey('desktop-route-backdrop'),
                color: color,
                child: content,
              ),
              // On the exact handoff frame the old route owns the screen.
              // Once this route paints, its matte stays opaque across the
              // complete viewport, including above the translated content.
              builder: (context, child) =>
                  Offstage(offstage: animation.value == 0, child: child),
            ),
    );
  }
}
