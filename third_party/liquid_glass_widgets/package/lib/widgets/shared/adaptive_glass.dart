import 'package:flutter/widgets.dart';
import '../../src/easy/easy_glass_bridge.dart';
import '../../src/renderer/liquid_glass_renderer.dart';
import '../../types/glass_quality.dart';
import 'inherited_liquid_glass.dart';

// Existing controls keep their layout contract; every optical tier now uses
// the shared Easy integration, with a shader-free performance path.
class AdaptiveGlass extends StatelessWidget {
  /// Creates a new [AdaptiveGlass].
  const AdaptiveGlass({
    required this.shape,
    required this.settings,
    required this.child,
    this.quality = GlassQuality.standard,
    this.useOwnLayer = true,
    this.clipBehavior = Clip.antiAlias,
    this.allowElevation = true,
    this.glowIntensity = 0.0,
    this.isInteractive = false,
    this.platformViewBackdrop = false,
    this.clipExpansion = EdgeInsets.zero,
    super.key,
  });

  /// The shape that defines the outline and clipping path of the glass surface.
  final LiquidShape shape;

  /// Visual parameters for the glass effect (blur radius, tint, specular etc.).
  final LiquidGlassSettings settings;

  /// The widget displayed inside the glass surface.
  final Widget child;

  /// Controls render fidelity. Defaults to [GlassQuality.standard].
  ///
  /// [GlassQuality.premium] enables the full shader pipeline with specular
  /// reflections and dynamic refraction.
  /// [GlassQuality.minimal] always renders the frosted fallback, avoiding the
  /// shader entirely (useful during animations or on low-end devices).
  final GlassQuality quality;

  /// If `true`, wraps the glass layer in a [RepaintBoundary] (own compositing
  /// layer). This can improve performance when the glass surface moves
  /// independently of the rest of the widget tree, at the cost of extra GPU
  /// memory. Defaults to `true`.
  final bool useOwnLayer;

  /// Extra space (logical pixels) to inflate the [RepaintBoundary] paint bounds
  /// in all four directions, forwarded to [LiquidGlass.withOwnLayer].
  ///
  /// Set this when an ancestor [Transform.scale] (e.g. [LiquidStretch]) can
  /// push glass pixels outside the original layout bounds, producing a hard
  /// clip at the layer edge. A value of `EdgeInsets.all(12)` handles the
  /// default 5\% press scale for buttons up to 480 px in any dimension.
  ///
  /// Ignored for grouped glass (no own-layer, no own RepaintBoundary).
  /// Defaults to [EdgeInsets.zero] — no extra GPU cost at rest.
  final EdgeInsets clipExpansion;

  /// How to clip the child widget to the [shape] boundary.
  /// Defaults to [Clip.antiAlias].
  final Clip clipBehavior;

  /// When `true`, optimises the frosted fallback for surfaces that update their
  /// layout bounds frequently (e.g. spring-animated buttons). Omits the
  /// [BackdropFilter] on [GlassQuality.minimal] to avoid compositor flicker.
  final bool isInteractive;

  /// Whether to allow "Specular Elevation" when in a grouped context.
  /// Should be true for interactive objects (buttons) and false for layers/containers.
  final bool allowElevation;

  /// Interactive glow intensity for Skia/Web (0.0-1.0).
  ///
  /// On Impeller, this is ignored and [GlassGlow] widget is used instead.
  /// On Skia/Web, this controls shader-based button press feedback.
  ///
  /// Defaults to 0.0 (no glow).
  final double glowIntensity;

  /// When true, this glass renders via the live `BackdropFilter` path (the
  /// lightweight render) EVEN at [GlassQuality.premium] — because the premium
  /// shader samples a `toImageSync` texture, which cannot capture an iOS
  /// PlatformView (map, video). Set this on glass directly over a PlatformView
  /// so the live view shows through instead of a solid slab. Refraction is lost
  /// (no texture), but rim/lighting and the live blur remain. Premium children
  /// that refract Flutter content (e.g. the indicator) should NOT set this.
  final bool platformViewBackdrop;

  static Widget grouped(
          {required LiquidShape shape,
          required Widget child,
          GlassQuality quality = GlassQuality.standard,
          Clip clipBehavior = Clip.antiAlias,
          double glowIntensity = 0,
          bool isInteractive = false,
          bool platformViewBackdrop = false}) =>
      AdaptiveGlass(
          shape: shape,
          settings: const LiquidGlassSettings(),
          quality: quality,
          useOwnLayer: false,
          clipBehavior: clipBehavior,
          glowIntensity: glowIntensity,
          isInteractive: isInteractive,
          platformViewBackdrop: platformViewBackdrop,
          child: child);

  static Widget vibrancy(
          {required LiquidShape shape,
          required LiquidGlassSettings settings,
          required Widget child}) =>
      EasyGlassSurface(
          shape: shape, settings: settings, lite: true, child: child);

  @override
  Widget build(BuildContext context) {
    final inherited =
        context.dependOnInheritedWidgetOfExactType<InheritedLiquidGlass>();
    final explicit = useOwnLayer ||
        settings.bodyMode != GlassBodyMode.adaptive ||
        settings.glassColor.a > 0;
    final material = GlassMaterializeScope.resolveSettings(context,
        !explicit && inherited != null ? inherited.settings : settings);
    return EasyGlassSurface(
      shape: shape,
      settings: material,
      independent: useOwnLayer,
      lite: quality == GlassQuality.minimal ||
          (!useOwnLayer && (inherited?.avoidsRefraction ?? false)),
      child: GlassMaterializeScope.wrapContent(context, child),
    );
  }
}
