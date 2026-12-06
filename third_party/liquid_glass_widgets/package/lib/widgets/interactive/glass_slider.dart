import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import '../../src/easy/easy_glass_bridge.dart';
import '../../src/renderer/liquid_glass_renderer.dart';
import '../../types/glass_quality.dart';
import '../shared/glass_focus_region.dart';
import '../../src/types/glass_interaction_behavior.dart';

class GlassSlider extends StatefulWidget {
  /// Creates a glass slider.
  const GlassSlider({
    required this.value,
    required this.onChanged,
    super.key,
    this.onChangeStart,
    this.onChangeEnd,
    this.absoluteScrub = false,
    this.keepGlassWhenDisabled = false,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.semanticFormatterCallback,
    this.activeColor,
    this.inactiveColor,
    this.thumbColor = CupertinoColors.white,
    this.thumbShadow,
    this.trackHeight = 4.0,
    this.thumbRadius = 15.0,
    this.settings,
    this.useOwnLayer = false,
    this.quality,
    this.style,
    // ── iOS 26 interaction ──────────────────────────────────────────────────────
    this.interactionBehavior = GlassInteractionBehavior.full,
    this.glowColor,
    this.glowRadius = 1.5,
    this.focusNode,
    this.autofocus = false,
  });

  // ===========================================================================
  // Slider Properties
  // ===========================================================================

  /// The current value of the slider.
  ///
  /// Must be between [min] and [max].
  final double value;

  /// Called when the user is selecting a new value.
  final ValueChanged<double>? onChanged;

  /// Called when the user starts dragging the slider.
  final ValueChanged<double>? onChangeStart;

  /// Called when the user finishes dragging the slider.
  final ValueChanged<double>? onChangeEnd;
  final bool absoluteScrub;

  /// Keeps the resting glass track and thumb when input is unavailable.
  final bool keepGlassWhenDisabled;

  /// The minimum value of the slider.
  ///
  /// Defaults to 0.0.
  final double min;

  /// The maximum value of the slider.
  ///
  /// Defaults to 1.0.
  final double max;

  /// The number of discrete divisions.
  ///
  /// If null, the slider is continuous. If provided, the slider will snap
  /// to discrete values.
  final int? divisions;

  /// Optional label shown above the thumb.
  final String? label;
  final String Function(double)? semanticFormatterCallback;

  // ===========================================================================
  // Style Properties
  // ===========================================================================

  /// Color of the active track (left of thumb).
  ///
  /// If null, defaults to white with 80% opacity.
  final Color? activeColor;

  /// Color of the inactive track (right of thumb).
  ///
  /// If null, defaults to white with 20% opacity.
  final Color? inactiveColor;

  /// Color of the thumb.
  ///
  /// Defaults to white.
  final Color thumbColor;

  /// Shadows cast by the resting thumb, painted outside the glass clip.
  ///
  /// When null, uses a soft black shadow at 15% opacity with an 8 logical-pixel
  /// blur and a 2 logical-pixel downward offset. An empty list disables it.
  /// Each shadow's color alpha is multiplied by the interaction/material fade;
  /// its blur, spread and offset remain unchanged while pressing and releasing.
  /// This controls the thumb only, independently of glass surface elevation.
  ///
  /// To restore the stronger default used before this option was introduced:
  /// ```dart
  /// thumbShadow: const [
  ///   BoxShadow(
  ///     color: Color.from(alpha: 0.25, red: 0, green: 0, blue: 0),
  ///     blurRadius: 8,
  ///     offset: Offset(0, 2),
  ///   ),
  /// ],
  /// ```
  final List<BoxShadow>? thumbShadow;

  /// Height of the track.
  ///
  /// Defaults to 4.0.
  final double trackHeight;

  /// Radius of the thumb.
  ///
  /// Defaults to 14.0 (iOS standard).
  final double thumbRadius;

  // ===========================================================================
  // Glass Effect Properties
  // ===========================================================================

  /// Glass effect settings (only used when [useOwnLayer] is true).
  final LiquidGlassSettings? settings;

  /// Whether to create its own layer or use grouped glass.
  ///
  /// Defaults to false (grouped mode).
  final bool useOwnLayer;

  /// Rendering quality for the glass effect.
  ///
  /// Defaults to [GlassQuality.standard], which uses the lightweight fragment
  /// shader. This works reliably in all contexts, including scrollable lists.
  ///
  /// Use [GlassQuality.premium] for full-pipeline shader with texture capture
  /// and chromatic aberration (Impeller only) in static layouts.
  /// Defaults to [GlassQuality.standard].
  final GlassQuality? quality;

  /// Optional Easy style override for callers that need a stable slider thumb
  /// without a strong lens distortion. The renderer still applies its normal
  /// performance and accessibility switches to this base style.
  final easy.LiquidGlassStyle? style;

  // ── iOS 26 interaction ────────────────────────────────────────────────────

  /// Controls which iOS 26 interaction effects are active on the thumb.
  ///
  /// | Value | Glow on drag |
  /// |---|---|
  /// | `none` | ✗ |
  /// | `glowOnly` | ✓ |
  /// | `scaleOnly` | ✗ |
  /// | `full` *(default)* | ✓ |
  ///
  /// Set to [GlassInteractionBehavior.none] to suppress the drag glow entirely.
  final GlassInteractionBehavior interactionBehavior;

  /// Colour of the drag glow on the thumb.
  ///
  /// Only active when [interactionBehavior] includes glow. Defaults to a
  /// soft white (~12% opacity) — same as [GlassTextField].
  final Color? glowColor;

  /// Spread radius of the drag glow relative to the thumb’s shorter dimension.
  ///
  /// Defaults to `1.5` (150% of thumb height), matching [GlassTextField].
  final double glowRadius;

  /// Externally provided focus node.
  final FocusNode? focusNode;

  /// Whether to request focus immediately.
  final bool autofocus;

  @override
  State<GlassSlider> createState() => _GlassSliderState();
}

/// Quantization, disabled state and accessibility remain in this small adapter;
/// the upstream control owns pointer tracking and its self-contained backdrop.
class _GlassSliderState extends State<GlassSlider> {
  double bounded(double value) {
    final v = value.clamp(widget.min, widget.max);
    final steps = widget.divisions;
    return steps == null || steps <= 0 || widget.max <= widget.min
        ? v
        : widget.min +
            ((v - widget.min) / (widget.max - widget.min) * steps).round() /
                steps *
                (widget.max - widget.min);
  }

  String describe(double value) =>
      widget.semanticFormatterCallback?.call(bounded(value)) ??
      bounded(value).toStringAsFixed(2);
  void change(double value) => widget.onChanged?.call(bounded(value));
  void adjust(double delta) {
    final value = bounded(widget.value + delta);
    widget.onChangeStart?.call(widget.value);
    change(value);
    widget.onChangeEnd?.call(value);
  }

  @override
  Widget build(BuildContext context) {
    EasyGlassMaterial.configureEngine(context);
    final enabled = widget.onChanged != null && widget.max > widget.min;
    final lite = GlassRendererScope.performanceOf(context) ||
        MediaQuery.highContrastOf(context);
    final step = (widget.max - widget.min) / (widget.divisions ?? 100);
    return GlassFocusRegion(
      enabled: enabled,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      isSlider: true,
      semanticLabel: widget.label,
      semanticValue: describe(widget.value),
      semanticIncreasedValue: describe(widget.value + step),
      semanticDecreasedValue: describe(widget.value - step),
      semanticOnIncrease: enabled ? () => adjust(step) : null,
      semanticOnDecrease: enabled ? () => adjust(-step) : null,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (!enabled || event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
              event.logicalKey == LogicalKeyboardKey.arrowUp) {
            adjust(step);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
              event.logicalKey == LogicalKeyboardKey.arrowDown) {
            adjust(-step);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: IgnorePointer(
          ignoring: !enabled,
          child:
              ExcludeSemantics(child: LayoutBuilder(builder: (context, bounds) {
            final width = bounds.hasBoundedWidth ? bounds.maxWidth : 300.0;
            final useCupertino = enabled
                ? MediaQuery.disableAnimationsOf(context)
                : !widget.keepGlassWhenDisabled;
            if (useCupertino) {
              return CupertinoSlider(
                  value: bounded(widget.value),
                  min: widget.min,
                  max: widget.max > widget.min ? widget.max : widget.min + 1,
                  onChanged: enabled ? change : null,
                  onChangeStart: widget.onChangeStart,
                  onChangeEnd: widget.onChangeEnd,
                  divisions: widget.divisions,
                  activeColor: widget.activeColor,
                  thumbColor: widget.thumbColor);
            }
            return easy.LiquidGlassSlider(
              value: bounded(widget.value),
              onChanged: change,
              onChangeStart: (v) => widget.onChangeStart?.call(bounded(v)),
              onChangeEnd: (v) => widget.onChangeEnd?.call(bounded(v)),
              minimumValue: widget.min,
              maximumValue: widget.max,
              width: width,
              height: widget.absoluteScrub && bounds.hasBoundedHeight
                  ? bounds.maxHeight.clamp(1.0, 48.0)
                  : 44,
              absoluteScrub: widget.absoluteScrub,
              activeColor: widget.activeColor ?? CupertinoColors.activeBlue,
              inactiveColor: widget.inactiveColor ?? const Color(0x33787880),
              thumbColor: widget.thumbColor,
              layout: easy.LiquidGlassSliderLayout(
                  trackHeight: widget.trackHeight,
                  thumbWidth: widget.thumbRadius * 1.8,
                  thumbHeight: widget.thumbRadius * 1.2,
                  liftedThumbWidth: widget.thumbRadius * 2.8,
                  liftedThumbHeight: widget.thumbRadius * 1.8),
              style: (widget.style ?? const easy.LiquidGlassStyle()).copyWith(
                liteGlass: lite,
                blur: 0,
              ),
              pixelRatio: .7,
            );
          })),
        ),
      ),
    );
  }
}
