// Pinned Easy 5.2 integration uses its exclusion scope to keep overlapping lenses independent.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_batch.dart'
    show LiquidGlassBatch;
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_easy/src/widgets/lens/liquid_glass_blender.dart'
    show LiquidGlassBlenderScope;

import '../engine/liquid_glass_settings.dart';
import '../engine/liquid_shape.dart';
import 'performance_glass_surface.dart';

/// Selects a renderer independently of the legacy controls' quality hints.
///
/// The host owns persistence. Existing controls only retain layout, semantics
/// and gestures; every optical surface is rendered by Liquid Glass Easy.
/// Performance mode never creates a shader, a capture ticker or a blur filter.
class GlassRendererScope extends InheritedWidget {
  const GlassRendererScope({
    required this.performance,
    required super.child,
    super.key,
  });

  final bool performance;

  static bool performanceOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GlassRendererScope>()
          ?.performance ??
      true;

  @override
  bool updateShouldNotify(GlassRendererScope oldWidget) =>
      performance != oldWidget.performance;
}

/// Converts the product's saved optical vocabulary at one integration boundary.
/// Keeping this mapping outside controls makes replacing the renderer testable
/// without changing playback, search, focus or menu ownership.
abstract final class EasyGlassMaterial {
  /// Standalone previews and controls must obey the same no-capture policy
  /// as the app root. Skia uses Lite rather than emulating a live Android pass.
  static void configureEngine(BuildContext context) {
    easy.LiquidGlassEngine.liteGlassOnImpeller =
        GlassRendererScope.performanceOf(context) ||
            MediaQuery.highContrastOf(context);
    easy.LiquidGlassEngine.liteGlassOnSkia = true;
  }

  static easy.LiquidGlassShape shape(LiquidShape shape) {
    final radius = shape is LiquidOval ? 10000.0 : shape.effectiveRadius;
    if (shape is LiquidRoundedSuperellipse) {
      return easy.LiquidGlassShape.squircle(cornerRadius: radius);
    }
    return easy.LiquidGlassShape.roundedRectangle(cornerRadius: radius);
  }

  static easy.LiquidGlassStyle style(
    LiquidGlassSettings settings, {
    LiquidShape? outline,
    double interaction = 0,
    bool shadow = true,
  }) =>
      easy.LiquidGlassStyle(
        shape: outline == null ? null : shape(outline),
        color: settings.glassColor,
        blur: settings.blur.clamp(0, 3),
        saturation: settings.saturation,
        shadow: shadow && settings.glassColor.a >= .25
            ? const easy.LiquidGlassShadow(
                blur: 5, opacity: .11, offset: Offset(0, 2), insideGlass: false)
            : null,
        // The two libraries express edge strength on different scales. Preserve
        // tint and geometry, while calibrating Easy's index to its own lens range.
        refractionIndex:
            1.04 + (settings.refractiveIndex - 1).clamp(0, 1) * .12,
        refractionWidth: settings.thickness.clamp(6, 36),
        magnification: 1 + interaction.clamp(0, 1) * .08,
        dispersion: settings.chromaticAberration * 50,
        specular: easy.LiquidGlassLight.specular(
          thickness: 1.4,
          angle: settings.lightAngle * 180 / math.pi,
          intensity: settings.lightIntensity.clamp(.65, 1),
        ),
      );
}

/// One shared rendering primitive for containers and interactive indicators.
class EasyGlassSurface extends StatefulWidget {
  const EasyGlassSurface({
    required this.shape,
    required this.settings,
    required this.child,
    this.independent = false,
    this.lite = false,
    this.interaction = 0,
    super.key,
  });

  final LiquidShape shape;
  final LiquidGlassSettings settings;
  final Widget child;
  final bool independent, lite;
  final double interaction;

  @override
  State<EasyGlassSurface> createState() => _EasyGlassSurfaceState();
}

class _EasyGlassSurfaceState extends State<EasyGlassSurface> {
  // Reparent content when the user switches renderer. Editing state, focus
  // attachments and local menu state must survive the optical wrapper change.
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    EasyGlassMaterial.configureEngine(context);
    final shape = widget.shape;
    final settings = widget.settings;
    final independent = widget.independent;
    final interaction = widget.interaction;
    final lite = widget.lite;
    final content = KeyedSubtree(key: _contentKey, child: widget.child);
    final performance = GlassRendererScope.performanceOf(context);
    final useLite = performance || lite || MediaQuery.highContrastOf(context);
    final visible = settings.visibility.clamp(0.0, 1.0);
    if (visible == 0) return Opacity(opacity: 0, child: content);
    Widget surface;
    final optical = EasyGlassMaterial.style(settings,
        outline: shape, interaction: interaction);
    if (performance) {
      // Match 1.1.15's cheap scrolling material budget without restoring the
      // retired optical engine. Full Easy optics and native controls stay put.
      surface = PerformanceGlassSurface(
        shape: shape,
        color: settings.glassColor,
        lightIntensity: settings.lightIntensity.clamp(.65, 1),
        child: content,
      );
    } else if (useLite) {
      // The performance material needs only a fill and the specular rim.
      // Extra soft shadows wrap every small control with another paint pass.
      surface = easy.LiquidGlassLite(
        shape: optical.shape!,
        color: settings.glassColor,
        specular: optical.specular,
        glow: performance
            ? null
            : const easy.LiquidGlassLight.glow(thickness: 1, intensity: .22),
        blur: 0,
        child: content,
      );
      if (!performance) {
        surface = easy.LiquidGlassShadow(
          blur: 5,
          opacity: .10,
          offset: const Offset(0, 2),
          cornerRadius: shape.effectiveRadius,
          insideGlass: false,
          child: surface,
        );
      }
    } else {
      surface = easy.LiquidGlassLens(
        style: optical,
        opacity: visible,
        child: content,
      );
    }
    if (independent) {
      // Exclude from BOTH union and shared-read scopes. Excluding only the
      // blender still let an upper lens read a copy taken before the bar/icons.
      surface = LiquidGlassBatch.exclude(
        child: LiquidGlassBlenderScope.exclude(child: surface),
      );
    }
    // A lens fades through its material API; an ancestor Opacity would move
    // it into a transparent saveLayer and deprive it of the live backdrop.
    return !useLite || visible == 1
        ? surface
        : Opacity(opacity: visible, child: surface);
  }
}

/// A real Easy metaball union. There is no legacy geometry texture or shader.
class EasyGlassBlend extends StatelessWidget {
  const EasyGlassBlend({
    required this.settings,
    required this.child,
    required this.blend,
    super.key,
  });
  final LiquidGlassSettings settings;
  final Widget child;
  final double blend;

  @override
  Widget build(BuildContext context) =>
      GlassRendererScope.performanceOf(context)
          ? child
          : easy.LiquidGlassBlender(
              style: EasyGlassMaterial.style(settings),
              smoothness: blend,
              // Keep blur in the bounded shader. It avoids an additional composed
              // engine blur pass while retaining the selected full-glass material.
              useEngineBlur: false,
              child: child,
            );
}
