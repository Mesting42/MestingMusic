// Pinned Easy 5.2 integration uses its exclusion scope to keep overlapping lenses independent.
// ignore_for_file: implementation_imports, invalid_use_of_internal_member
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' show Theme;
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
    this.interaction,
    required super.child,
    super.key,
  });

  final bool performance;
  final ValueListenable<bool>? interaction;

  static bool performanceOf(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<GlassRendererScope>()
          ?.performance ??
      true;

  @override
  bool updateShouldNotify(GlassRendererScope oldWidget) =>
      performance != oldWidget.performance ||
      interaction != oldWidget.interaction;
}

/// Restore optics on just the visible glass surface. The child stays stable and
/// only one material is rendered; a full/Lite crossfade would filter twice.
class GlassMotionMaterial extends StatelessWidget {
  const GlassMotionMaterial({required this.builder, this.child, super.key});

  final Widget Function(BuildContext, double, Widget?) builder;
  final Widget? child;

  /// Match the stationary lens and its lightweight or animated replacement.
  static const contactShadow = easy.LiquidGlassShadow(
    blur: 5,
    opacity: .11,
    offset: Offset(0, 2),
    insideGlass: false,
  );

  static Color tint(Color base, double quality, {double floor = .82}) =>
      Color.lerp(
          base.withValues(alpha: math.max(base.a, floor)), base, quality)!;

  @override
  Widget build(BuildContext context) {
    final activity = context
        .dependOnInheritedWidgetOfExactType<GlassRendererScope>()
        ?.interaction;
    if (activity == null) return builder(context, 1, child);
    return ValueListenableBuilder<bool>(
      valueListenable: activity,
      child: child,
      // The interaction scope already waits for the app to go quiet.
      // Restore once instead of rebuilding each lens and changing its
      // Gaussian radius on every frame of a second animation.
      builder: (context, moving, child) =>
          builder(context, moving ? 0 : 1, child),
    );
  }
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
    double quality = 1,
  }) =>
      easy.LiquidGlassStyle(
        shape: outline == null ? null : shape(outline),
        color: quality == 1
            ? settings.glassColor
            : GlassMotionMaterial.tint(settings.glassColor, quality),
        blur: settings.blur.clamp(0.0, 3.0) * quality,
        saturation: settings.saturation,
        shadow: shadow && settings.glassColor.a >= .25
            ? GlassMotionMaterial.contactShadow
            : null,
        // The two libraries express edge strength on different scales. Preserve
        // tint and geometry, while calibrating Easy's index to its own lens range.
        refractionIndex: 1 +
            (.04 + (settings.refractiveIndex - 1).clamp(0, 1) * .12) * quality,
        refractionWidth: settings.thickness.clamp(6, 36),
        magnification: 1 + interaction.clamp(0, 1) * .08,
        dispersion: settings.chromaticAberration * 50 * quality,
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
  Widget build(BuildContext context) => GlassMotionMaterial(
        builder: _buildSurface,
        child: widget.child,
      );

  Widget _buildSurface(BuildContext context, double quality, Widget? child) {
    EasyGlassMaterial.configureEngine(context);
    final shape = widget.shape;
    final settings = widget.settings;
    final independent = widget.independent;
    final interaction = widget.interaction;
    final lite = widget.lite;
    final content = KeyedSubtree(key: _contentKey, child: child!);
    final performance = GlassRendererScope.performanceOf(context);
    final moving = quality == 0;
    final useLite =
        performance || moving || lite || MediaQuery.highContrastOf(context);
    final visible = settings.visibility.clamp(0.0, 1.0);
    if (visible == 0) return Opacity(opacity: 0, child: content);
    Widget surface;
    if (performance || moving) {
      final elevated = settings.glassColor.a >= .25 &&
          (settings.shadow?.isNotEmpty ?? settings.shadowElevation > 0);
      surface = PerformanceGlassSurface(
        shape: shape,
        color: moving
            ? GlassMotionMaterial.tint(settings.glassColor, 0)
            : settings.glassColor,
        lightIntensity: settings.lightIntensity.clamp(.65, 1),
        shadow: performance && elevated
            ? BoxShadow(
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0x36000000)
                    : const Color(0x17000000),
                blurRadius: 7,
                offset: const Offset(0, 3),
              )
            : null,
        child: content,
      );
      // The optical budget may remain light briefly after a menu settles.
      // Local elevation can return with the control without a backdrop read.
      if (moving &&
          !performance &&
          elevated &&
          Theme.of(context).brightness == Brightness.light) {
        const shadow = GlassMotionMaterial.contactShadow;
        surface = easy.LiquidGlassShadow(
          blur: shadow.blur,
          opacity: shadow.opacity,
          offset: shadow.offset,
          cornerRadius: shape.effectiveRadius,
          insideGlass: false,
          child: surface,
        );
      }
    } else if (useLite) {
      final optical = EasyGlassMaterial.style(settings,
          outline: shape, interaction: interaction, quality: quality);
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
        style: EasyGlassMaterial.style(settings,
            outline: shape, interaction: interaction, quality: quality),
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
          : GlassMotionMaterial(
              child: child,
              builder: (context, quality, content) => easy.LiquidGlassBlender(
                style: EasyGlassMaterial.style(settings,
                        quality: quality, shadow: quality == 1)
                    .copyWith(liteGlass: quality == 0),
                smoothness: blend,
                // A bounded shader avoids a second backdrop pass in full glass.
                useEngineBlur: false,
                child: content!,
              ),
            );
}
