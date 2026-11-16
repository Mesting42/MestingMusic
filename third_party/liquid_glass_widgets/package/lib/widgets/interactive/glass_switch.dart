import 'package:liquid_glass_easy/liquid_glass_easy.dart' show LiquidGlassHaptics;
import 'package:flutter/cupertino.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import '../../src/easy/easy_glass_bridge.dart';
import '../../src/renderer/liquid_glass_renderer.dart';
import '../../types/glass_quality.dart';
import '../shared/glass_focus_region.dart';

class GlassSwitch extends StatefulWidget {
  /// Creates a glass switch.
  const GlassSwitch({
    required this.value,
    required this.onChanged,
    super.key,
    this.activeColor,
    this.inactiveColor,
    this.thumbColor = CupertinoColors.white,
    this.width = 58.0,
    this.height = 26.0,
    this.settings,
    this.useOwnLayer = false,
    this.quality,
    this.enableHaptics = true,
    this.focusNode,
    this.autofocus = false,
    this.semanticLabel,
  });

  // ===========================================================================
  // Switch Properties
  // ===========================================================================

  /// Whether the switch is on or off.
  final bool value;

  /// Called when the user toggles the switch.
  final ValueChanged<bool> onChanged;

  /// The color of the track when the switch is on.
  ///
  /// If null, defaults to system green (`CupertinoColors.systemGreen`).
  final Color? activeColor;

  /// The color of the track when the switch is off.
  ///
  /// If null, defaults to a semi-transparent white.
  final Color? inactiveColor;

  /// The color of the thumb (circular knob).
  ///
  /// Defaults to white.
  final Color thumbColor;

  // ===========================================================================
  // Sizing Properties
  // ===========================================================================

  /// Width of the switch.
  ///
  /// Defaults to 58.0.
  final double width;

  /// Height of the switch.
  ///
  /// Defaults to 26.0.
  final double height;

  // ===========================================================================
  // Glass Effect Properties
  // ===========================================================================

  /// Glass effect settings (only used when [useOwnLayer] is true).
  final LiquidGlassSettings? settings;

  /// Whether to create its own layer or use grouped glass.
  final bool useOwnLayer;

  /// Defaults to [GlassQuality.standard], which uses backdrop filter rendering.
  /// This works reliably in all contexts, including scrollable lists.
  ///
  /// Use [GlassQuality.premium] for shader-based glass in static layouts only.
  final GlassQuality? quality;

  /// Whether to emit haptic feedback on toggle.
  ///
  /// When `true` (the default), a [LiquidGlassHaptics.lightImpact] fires:
  /// - immediately when the switch is tapped,
  /// - when the thumb crosses the 50 % midpoint during a drag, and
  /// - on drag release if the thumb snaps to a new state and the midpoint
  ///   was never crossed (e.g. a fast flick).
  ///
  /// Set to `false` to suppress all haptics — useful when the parent widget
  /// already manages its own haptic layer.
  final bool enableHaptics;

  /// Externally provided focus node.
  final FocusNode? focusNode;

  /// Whether to request focus immediately.
  final bool autofocus;

  /// The semantic label for screen readers.
  final String? semanticLabel;

  @override
  State<GlassSwitch> createState() => _GlassSwitchState();
}

/// The host owns the value. Easy owns the track, lifted thumb and its release.
class _GlassSwitchState extends State<GlassSwitch> {
  @override
  Widget build(BuildContext context) {
    EasyGlassMaterial.configureEngine(context);
    final lite = GlassRendererScope.performanceOf(context) ||
        MediaQuery.highContrastOf(context);
    void select(bool value) => widget.onChanged(value);
    return GlassFocusRegion(
      enabled: true,
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      semanticLabel: widget.semanticLabel,
      toggled: widget.value,
      onKeyboardActivate: () => select(!widget.value),
      semanticOnTap: () => select(!widget.value),
      child: ExcludeSemantics(
        child: MediaQuery.disableAnimationsOf(context)
            ? CupertinoSwitch(
                value: widget.value,
                onChanged: select,
                activeTrackColor: widget.activeColor)
            : easy.LiquidGlassSwitch(
                value: widget.value,
                onChanged: select,
                width: widget.width,
                height: widget.height,
                activeColor: widget.activeColor ?? CupertinoColors.systemGreen,
                inactiveColor: widget.inactiveColor ?? const Color(0x4C787880),
                thumbColor: widget.thumbColor,
                style: easy.LiquidGlassSwitch.defaultStyle
                    .copyWith(liteGlass: lite, blur: 0),
                pixelRatio: .7,
              ),
      ),
    );
  }
}
