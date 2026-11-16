import 'package:flutter/widgets.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import '../../src/renderer/liquid_glass_renderer.dart';
import '../../src/easy/easy_glass_bridge.dart';
import '../../types/glass_quality.dart';

/// Compatibility configuration for interactive controls. The optical surface
/// is a live Easy lens; legacy snapshot tickers and indicator shaders are retired.
class GlassEffect extends StatelessWidget {
  /// Creates a new [GlassEffect].
  const GlassEffect({
    required this.shape,
    required this.settings,
    required this.interactionIntensity,
    required this.child,
    this.quality = GlassQuality.standard,
    this.densityFactor = 0.0,
    this.backgroundKey,
    this.ambientRim = 0.1,
    this.baseAlphaMultiplier = 0.2,
    this.edgeAlphaMultiplier = 0.4,
    this.rimThickness = 0.5,
    this.rimSmoothing = 1.5,
    this.clipExpansion = EdgeInsets.zero,
    super.key,
  });

  /// The child widget to display.
  final Widget child;

  /// The shape of the glass effect.
  final LiquidShape shape;

  /// The settings for the liquid glass effect.
  final LiquidGlassSettings settings;

  /// The render quality of the glass.
  final GlassQuality quality;

  /// Defaults to 0.0.
  final double densityFactor;

  /// GlobalKey of a RepaintBoundary wrapping the background content.
  /// Used for Skia/Web background sampling.
  final GlobalKey? backgroundKey;

  /// Interaction intensity (0.0 = resting, 1.0 = fully active)
  /// Drives magnification and enhancement effects
  final double interactionIntensity;

  /// Minimum rim brightness regardless of light direction (default: 0.1)
  final double ambientRim;

  /// Center transparency multiplier (default: 0.2)
  final double baseAlphaMultiplier;

  /// Edge opacity multiplier (default: 0.4)
  final double edgeAlphaMultiplier;

  /// Rim offset/thickness in logical pixels (default: 0.5)
  final double rimThickness;

  /// Rim edge smoothing multiplier (default: 1.5)
  final double rimSmoothing;

  /// Extra clip budget forwarded to [LiquidGlass.withOwnLayer] on the Impeller
  /// premium path.  Use this to prevent the glass BackdropFilterLayer from
  /// hard-clipping pixels that an ancestor Transform (e.g. jelly physics) has
  /// pushed outside the tight geometry bounds.
  ///
  /// Defaults to [EdgeInsets.zero] — no extra cost for static glass.
  final EdgeInsets clipExpansion;

  static Future<void> preWarm() => easy.LiquidGlassShaders.ensureLoaded();

  /// Indicators sample the live scene through Easy, without toImageSync loops.
  @override
  Widget build(BuildContext context) => EasyGlassSurface(
        shape: shape,
        settings: GlassMaterializeScope.resolveSettings(context, settings),
        lite: quality == GlassQuality.minimal,
        independent: true,
        interaction: interactionIntensity,
        child: GlassMaterializeScope.wrapContent(context, child),
      );
}
