import 'package:flutter/widgets.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../../features/themes/glass_rendering_mode.dart';

/// Material cost policy for chrome that stays over moving music content.
///
/// Bounded tint and rim lighting keep the glass treatment inexpensive while
/// music content scrolls beneath it. Build switches support matched benchmarks.
abstract final class BetaGlassRendering {
  static const legacy = bool.fromEnvironment('MESTING_LEGACY_CHROME_MATERIAL');
  static const lightweightFrost = bool.fromEnvironment(
    'MESTING_LIGHTWEIGHT_FROST',
    defaultValue: true,
  );
  // Sheets move a larger surface than chrome. Keep their material separately
  // selectable so the sheet can be measured against the same chrome.
  static const lightweightSheets = bool.fromEnvironment(
    'MESTING_LIGHTWEIGHT_SHEETS',
    defaultValue: true,
  );
  static bool performanceOf(BuildContext context) =>
      !legacy &&
      GlassRenderingModeScope.of(context) == GlassRenderingMode.performance;

  static GlassQuality chromeOf(BuildContext context) =>
      performanceOf(context) ? GlassQuality.standard : GlassQuality.premium;

  /// Replace runtime background filtering with a calibrated translucent fill.
  /// More tint preserves foreground legibility when scrolling imagery remains
  /// sharp beneath the surface. Geometry, local shading and interaction remain
  /// unchanged; no background screenshot is retained or refreshed per frame.
  static LiquidGlassSettings tune(
    BuildContext context,
    LiquidGlassSettings settings, {
    double minimumOpacity = .90,
  }) {
    if (!lightweightFrost || legacy) return settings;
    if (!performanceOf(context)) return settings;

    return settings.copyWith(
      blur: 0,
      glassColor: settings.glassColor.withValues(
        alpha: settings.glassColor.a.clamp(minimumOpacity, 1.0),
      ),
    );
  }
}
