import 'package:flutter/material.dart';

/// A popover borrows its trigger's foreground and temporarily owns the visible
/// lens. No raster snapshot, extra player, background capture or empty seed is
/// needed. The original keeps its layout/state while the one morph is visible.
class BetaPopoverAnchor extends StatefulWidget {
  const BetaPopoverAnchor({
    required this.foreground,
    required this.child,
    this.radius = 24,
    this.surfaceTint,
    super.key,
  });
  final Widget foreground, child;
  final double radius;
  final Color? surfaceTint;

  static BetaPopoverLease? claim(Rect rect) {
    for (final state in _anchors.toList().reversed) {
      // Retained routes can contain another button at these coordinates.
      // Only the visible route may lend a source to the root overlay.
      if (!state.mounted ||
          !TickerMode.valuesOf(state.context).enabled ||
          ModalRoute.of(state.context)?.isCurrent == false) {
        continue;
      }
      final box = state.context.findRenderObject();
      if (!state.mounted ||
          box is! RenderBox ||
          !box.attached ||
          !box.hasSize) {
        continue;
      }
      final bounds = box.localToGlobal(Offset.zero) & box.size;
      if ((bounds.topLeft - rect.topLeft).distance < 6 &&
          (bounds.bottomRight - rect.bottomRight).distance < 6) {
        return BetaPopoverLease._(state);
      }
    }
    return null;
  }

  static final _anchors = <_BetaPopoverAnchorState>{};
  @override
  State<BetaPopoverAnchor> createState() => _BetaPopoverAnchorState();
}

class BetaPopoverLease {
  BetaPopoverLease._(this._owner)
    : textStyle =
          (Material.maybeOf(_owner.context) == null
                  ? Theme.of(_owner.context).textTheme.bodyMedium!
                  : DefaultTextStyle.of(_owner.context).style)
              .copyWith(decoration: TextDecoration.none);
  final _BetaPopoverAnchorState _owner;
  final TextStyle textStyle;
  Widget get foreground => _owner.widget.foreground;
  double get radius => _owner.widget.radius;
  Color? get surfaceTint => _owner.widget.surfaceTint;
  void activate() => _owner.setBorrowed(true);
  void release() => _owner.setBorrowed(false);
}

class _BetaPopoverAnchorState extends State<BetaPopoverAnchor> {
  bool _borrowed = false;
  @override
  void initState() {
    super.initState();
    BetaPopoverAnchor._anchors.add(this);
  }

  @override
  void dispose() {
    BetaPopoverAnchor._anchors.remove(this);
    super.dispose();
  }

  void setBorrowed(bool value) {
    if (mounted && value != _borrowed) setState(() => _borrowed = value);
  }

  @override
  Widget build(BuildContext context) => IgnorePointer(
    ignoring: _borrowed,
    child: ExcludeSemantics(
      excluding: _borrowed,
      child: Opacity(opacity: _borrowed ? 0 : 1, child: widget.child),
    ),
  );
}
