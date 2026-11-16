import 'package:flutter/widgets.dart';
import '../../features/themes/glass_rendering_mode.dart';

/// Describes what sits behind controls, independently of the glass renderer.
///
/// A uniform page cannot contribute useful image detail to refraction. Marking
/// that page explicitly lets its controls retain tint, rim and touch feedback
/// without capturing/filtering the scene. Floating controls over artwork keep
/// the live material unless their owner explicitly declares a uniform surface.
class BetaControlMaterial extends InheritedWidget {
  const BetaControlMaterial.uniform({required super.child, super.key})
    : uniformBackdrop = true;

  const BetaControlMaterial.live({required super.child, super.key})
    : uniformBackdrop = false;

  final bool uniformBackdrop;

  /// Build-time reference path used only for matched device comparisons.
  static const legacy = bool.fromEnvironment('MESTING_LEGACY_CONTROL_MATERIAL');

  static bool isUniformOf(BuildContext context) =>
      !legacy &&
      GlassRenderingModeScope.of(context) == GlassRenderingMode.performance &&
      (context
              .dependOnInheritedWidgetOfExactType<BetaControlMaterial>()
              ?.uniformBackdrop ??
          false);

  @override
  bool updateShouldNotify(BetaControlMaterial oldWidget) =>
      uniformBackdrop != oldWidget.uniformBackdrop;
}
