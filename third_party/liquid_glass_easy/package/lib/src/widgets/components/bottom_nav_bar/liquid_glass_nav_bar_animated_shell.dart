import 'package:flutter/material.dart';

import '../liquid_glass_tab_item.dart' show LiquidGlassTabBarItem;
import 'liquid_glass_nav_bar_icon_row.dart';
import 'liquid_glass_nav_bar_layout.dart';
import 'liquid_glass_nav_bar_pill_clippers.dart';
import 'liquid_glass_nav_bar_style.dart';

/// Animated bottom nav shell — renders the "icon highlights
/// through the moving glass pill" effect.
///
/// **Not exported yet.** The animation polish for the liquid-glass
/// components is still in progress, so this variant is kept internal
/// and is only consumed by the package's own example/showcase. Once
/// the motion work is complete it can be promoted to the public API.
///
/// ## "Icon highlights through the pill"
///
/// When the moving glass pill passes over an icon, the
/// part of that icon *under* the pill renders in its selected
/// (filled / bright) state, while the part *outside* the pill stays
/// in its unselected (outlined / dim) state. The pill behaves like a
/// clipping window that reveals the selected icon underneath.
///
/// To get the same effect, pass [highlightFrac], [highlightWidth],
/// and [highlightHeight] from the same animation/deformation state you use
/// for [buildLiquidGlassBottomNavPill]. The shell will then render
/// each icon twice:
///   • An unselected layer clipped to "outside the pill"
///   • A selected layer clipped to "inside the pill"
///
/// Both layers share the exact same row layout, so they line up
/// perfectly — the pill-shaped boundary cuts cleanly between filled
/// and outlined as the pill slides.
///
/// When [highlightFrac] is `null` the shell falls back to a single
/// pass driven by [selectedIndex] (the legacy behaviour).
class LiquidGlassAnimatedBottomNavBarShell extends StatefulWidget {
  final List<LiquidGlassTabBarItem> items;
  final int selectedIndex;
  final LiquidGlassTabBarLayout layout;

  /// Icon + label styling for every cell.
  final LiquidGlassTabItemStyle itemStyle;

  /// Fractional index (`0..itemCount-1`) of the moving glass pill's
  /// center. Pass the same value you use for
  /// [buildLiquidGlassBottomNavPill]'s `animatedIndex` so the icon
  /// highlight tracks the pill exactly.
  ///
  /// `null` disables the dual-layer rendering and the shell
  /// falls back to highlighting only [selectedIndex].
  final double? highlightFrac;

  /// Current width of the moving glass pill (after any morph-grow
  /// and squash/stretch). Pass `layout.pillWidth + extraWidth` from
  /// [buildLiquidGlassBottomNavPill]'s caller.
  final double? highlightWidth;

  /// Current height of the moving glass pill (after any morph-grow
  /// and squash/stretch). Pass `layout.cellHeight + extraHeight`.
  final double? highlightHeight;

  /// Absolute left of the bar in the parent. When non-null the shell is
  /// placed at this `left` (bottom-left anchored) instead of
  /// bottom-center — used to honor a custom bar position.
  final double? left;

  /// Absolute bottom inset of the bar. Defaults to `layout.bottomMargin`.
  final double? bottom;

  /// Unselected cells follow the ambient adaptive content color
  /// (installed by the animated bar around this shell) instead of the
  /// style's fixed color; the selected cell keeps
  /// `itemStyle.selectedColor`. Set when the bar's `style.adaptivity`
  /// is enabled.
  final bool adaptive;

  /// How much of the moving pill currently reads as **glass**, `0`–`1`
  /// — the bar's shed/return signal. The under-glass sizes on the
  /// inside-the-pill layer lerp on this, so the enlargement rides the
  /// glass through travel and glides back out through the landing
  /// handover instead of popping when the static pill takes over.
  final double underGlass;

  const LiquidGlassAnimatedBottomNavBarShell({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.layout,
    this.itemStyle = const LiquidGlassTabItemStyle(),
    this.highlightFrac,
    this.highlightWidth,
    this.highlightHeight,
    this.left,
    this.bottom,
    this.underGlass = 1,
    this.adaptive = false,
  });

  @override
  State<LiquidGlassAnimatedBottomNavBarShell> createState() =>
      _LiquidGlassAnimatedBottomNavBarShellState();
}

class _LiquidGlassAnimatedBottomNavBarShellState
    extends State<LiquidGlassAnimatedBottomNavBarShell> {
  Object? _unselectedInputs;
  Widget? _unselectedRow;
  Object? _selectedInputs;
  Widget? _selectedRow;
  Object? _singleRowInputs;
  Widget? _singleRow;

  Widget _singleRowIcons() {
    final layout = widget.layout;
    final inputs = (
      widget.items,
      widget.itemStyle,
      widget.adaptive,
      widget.selectedIndex,
      layout.padding,
      layout.pillWidth,
      layout.itemStep,
    );
    if (_singleRowInputs == inputs) return _singleRow!;

    // The moving pill lives above this row. Position and deformation ticks
    // should not rebuild the glyphs or reshape their labels.
    _singleRowInputs = inputs;
    return _singleRow = NavBarIconRow(
      items: widget.items,
      layout: layout,
      itemStyle: widget.itemStyle,
      selectedIndex: widget.selectedIndex,
      adaptive: widget.adaptive,
    );
  }

  Widget _clippedIcons({required bool selected}) {
    final layout = widget.layout;
    final underGlass = selected ? widget.underGlass : 0.0;
    final inputs = (
      widget.items,
      widget.itemStyle,
      widget.adaptive,
      layout.padding,
      layout.pillWidth,
      layout.itemStep,
      underGlass,
    );
    if (selected && _selectedInputs == inputs) return _selectedRow!;
    if (!selected && _unselectedInputs == inputs) return _unselectedRow!;

    // The pill's position changes the clip, while the glyphs change only
    // when their geometry, style or under-glass enlargement changes.
    final row = NavBarIconRow(
      items: widget.items,
      layout: layout,
      itemStyle: widget.itemStyle,
      forceSelected: selected,
      forceUnselected: !selected,
      adaptive: widget.adaptive,
      selectedUnderGlass: underGlass,
    );
    if (selected) {
      _selectedInputs = inputs;
      _selectedRow = row;
    } else {
      _unselectedInputs = inputs;
      // The reveal moves over the unselected glyphs without changing them.
      // Keep their paint commands beneath the changing clip.
      _unselectedRow = RepaintBoundary(child: row);
    }
    return selected ? _selectedRow! : _unselectedRow!;
  }

  @override
  Widget build(BuildContext context) {
    final layout = widget.layout;
    final highlightFrac = widget.highlightFrac;
    final highlightWidth = widget.highlightWidth;
    final highlightHeight = widget.highlightHeight;
    final pillRect = highlightFrac != null &&
            highlightWidth != null &&
            highlightHeight != null
        ? Rect.fromCenter(
            center: Offset(
              layout.padding +
                  layout.pillOffset(highlightFrac) +
                  layout.pillWidth / 2,
              layout.height / 2,
            ),
            width: highlightWidth,
            height: highlightHeight,
          )
        : null;

    final Widget innerStack = SizedBox(
      width: layout.width,
      height: layout.height,
      child: Stack(
        children: [
          // ── Layer 1: unselected icons + labels ────────────
          // When no highlight is supplied, this is the only
          // layer and the selected tab is colored normally.
          // When highlight IS supplied we clip it to "outside
          // the pill" so the pill window can reveal the
          // selected layer behind it.
          if (pillRect != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ClipPath(
                  clipper: NavBarOutsidePillClipper(
                    pillRect: pillRect,
                    pillRadius: pillRect.height / 2,
                  ),
                  child: _clippedIcons(selected: false),
                ),
              ),
            )
          else
            Positioned.fill(
              child: IgnorePointer(child: _singleRowIcons()),
            ),
          // ── Layer 2: selected icons + labels ──────────────
          // Only painted when a highlight is active. Clipped
          // to the pill rect so each icon "fills in" behind
          // the moving glass.
          if (pillRect != null)
            Positioned.fill(
              child: IgnorePointer(
                child: ClipPath(
                  clipper: NavBarInsidePillClipper(
                    pillRect: pillRect,
                    pillRadius: pillRect.height / 2,
                  ),
                  child: _clippedIcons(selected: true),
                ),
              ),
            ),
          // Note: this shell carries no tap layer. The glass tier
          // (LiquidGlassAnimatedNavBar) wraps it in an IgnorePointer and
          // owns all gestures through its own RawGestureDetector overlay.
        ],
      ),
    );

    final double effBottom = widget.bottom ?? layout.bottomMargin;
    final left = widget.left;
    if (left != null) {
      // Absolute bottom-left placement (honors a custom bar position).
      return Align(
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: EdgeInsets.only(left: left, bottom: effBottom),
          child: innerStack,
        ),
      );
    }
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: EdgeInsets.only(bottom: effBottom),
        child: innerStack,
      ),
    );
  }
}
