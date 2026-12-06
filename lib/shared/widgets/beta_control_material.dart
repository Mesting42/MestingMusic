import 'package:flutter/widgets.dart';
import '../../features/themes/glass_rendering_mode.dart';

/// Describes what sits behind controls, independently of the glass renderer.
///
/// A uniform page cannot contribute useful image detail to refraction. Marking
/// that page explicitly lets its controls retain tint, rim and touch feedback
/// without capturing/filtering the scene. Floating controls over artwork keep
/// the live material unless their owner explicitly declares a uniform surface.
class BetaControlMaterial extends InheritedWidget {
  const BetaControlMaterial.uniform({
    required super.child,
    this.forAllModes = false,
    super.key,
  }) : uniformBackdrop = true;

  const BetaControlMaterial.live({required super.child, super.key})
    : uniformBackdrop = false,
      forAllModes = false;

  final bool uniformBackdrop, forAllModes;

  /// Build-time reference path used only for matched device comparisons.
  static const legacy = bool.fromEnvironment('MESTING_LEGACY_CONTROL_MATERIAL');

  static bool isUniformOf(BuildContext context) {
    if (legacy) return false;
    final surface = context
        .dependOnInheritedWidgetOfExactType<BetaControlMaterial>();
    return surface != null &&
        surface.uniformBackdrop &&
        (surface.forAllModes ||
            GlassRenderingModeScope.of(context) ==
                GlassRenderingMode.performance);
  }

  @override
  bool updateShouldNotify(BetaControlMaterial oldWidget) =>
      uniformBackdrop != oldWidget.uniformBackdrop ||
      forAllModes != oldWidget.forAllModes;
}
