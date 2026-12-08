import 'package:flutter/widgets.dart';
import 'keyboard_visibility_builder.dart';

/// Measure against the physical window, not a possibly inset-consumed
/// MediaQuery. Both resizing Scaffolds and full-height glass shells can own a
/// local composer without applying the keyboard inset twice.
class KeyboardOverlayLayout extends StatelessWidget {
  const KeyboardOverlayLayout({required this.builder, super.key});
  final Widget Function(BuildContext, double lift, bool keyboard) builder;
  @override
  Widget build(BuildContext context) => KeyboardVisibilityBuilder(
    builder: (context, keyboard) => LayoutBuilder(
      builder: (context, constraints) {
        final view = View.of(context);
        final inset = view.viewInsets.bottom / view.devicePixelRatio;
        // Opening/returning from the capsule player can lay out this retained
        // tab before the route's fractional translation has a size. Without
        // an IME there is no overlap to measure, so never walk that transform.
        if (inset <= 0) return builder(context, 0, keyboard);
        final height = view.physicalSize.height / view.devicePixelRatio;
        final render = context.findRenderObject();
        var top = MediaQuery.paddingOf(context).top;
        // During an IME/route transition our own box can still have an old
        // size while a newly inserted ancestor does not. Check the complete
        // transform chain rather than treating render.hasSize as sufficient.
        if (render is RenderBox && _ancestorsHaveSize(render)) {
          final measured = render.localToGlobal(Offset.zero).dy;
          if (measured.isFinite) top = measured;
        }
        final lift = (top + constraints.maxHeight - (height - inset)).clamp(
          0.0,
          inset,
        );
        return builder(context, lift, keyboard);
      },
    ),
  );

  static bool _ancestorsHaveSize(RenderObject render) {
    RenderObject? current = render;
    while (current != null) {
      if (current is RenderBox && !current.hasSize) return false;
      current = current.parent;
    }
    return true;
  }
}
