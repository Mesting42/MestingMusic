import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:windows_dock_glass/liquid_glass_widgets.dart' as optical;

import 'windows_playback_dock_material.dart';

enum _GlassSurface { standard, playbackDock, playerControl }

/// Shared Windows material for the dock, sheets, menus and controls.
class DesktopGlass extends StatelessWidget {
  const DesktopGlass({
    required this.child,
    this.radius = 22,
    this.tint,
    this.lens = true,
    this.edgeHighlight = false,
    this.dense = false,
    super.key,
  }) : _surface = _GlassSurface.standard,
       _sampleDockBackdrop = false;

  const DesktopGlass.playbackDock({
    required this.child,
    required this.radius,
    bool sampleBackdrop = false,
    super.key,
  }) : tint = null,
       lens = true,
       edgeHighlight = false,
       dense = false,
       _surface = _GlassSurface.playbackDock,
       _sampleDockBackdrop = sampleBackdrop;

  const DesktopGlass.playerControl({
    required this.child,
    this.radius = 23,
    super.key,
  }) : tint = null,
       lens = true,
       edgeHighlight = false,
       dense = false,
       _surface = _GlassSurface.playerControl,
       _sampleDockBackdrop = false;

  final Widget child;
  final double radius;
  final Color? tint;
  final bool lens;
  final bool edgeHighlight;
  final bool dense;
  final _GlassSurface _surface;
  final bool _sampleDockBackdrop;

  static final _opticsReady = optical.LiquidGlassWidgets.initialize(
    enablePerformanceMonitor: false,
    warmUpMode: optical.GlassWarmUpMode.always,
  );
  static final _blur = ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12);
  static final _denseBlur = ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20);
  static final _controlBlur = ui.ImageFilter.blur(sigmaX: 5, sigmaY: 5);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final opaque = MediaQuery.highContrastOf(context);
    final nested =
        context.dependOnInheritedWidgetOfExactType<_GlassPass>() != null;
    final dock = _surface == _GlassSurface.playbackDock;
    final playerControl = _surface == _GlassSurface.playerControl;
    final playback = dock || playerControl;
    final color = switch (_surface) {
      _GlassSurface.playbackDock =>
        dark ? const Color(0x7611151B) : const Color(0x96F5F8FD),
      _GlassSurface.playerControl => const Color(0x30657C9E),
      _GlassSurface.standard =>
        tint ?? (dark ? const Color(0x8016171B) : const Color(0x79F8F8FC)),
    };
    final glassColor = dense
        ? color.withValues(alpha: dark ? .87 : .92)
        : tint != null && color.a == 1
        ? color.withValues(alpha: dark ? .65 : .78)
        : color;

    // Nested controls paint on their parent's material. Refracting that
    // intermediate surface again can create ghost text and duplicate edges.
    final material = _GlassPass(
      child: Material(type: MaterialType.transparency, child: child),
    );
    if (dock && !opaque && !nested) {
      return WindowsPlaybackDockMaterial(
        radius: radius,
        dark: dark,
        sampleBackdrop: _sampleDockBackdrop,
        child: material,
      );
    }
    // Small controls need a visible boundary even above a flat backdrop.
    // Keep that boundary with the content through shader and fallback changes.
    final content = playerControl && !opaque
        ? CustomPaint(
            foregroundPainter: _PlayerControlRim(radius),
            child: material,
          )
        : edgeHighlight
        ? DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: ShapeDecoration(
              shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(radius),
                side: BorderSide(
                  color: opaque
                      ? scheme.outline
                      : dark
                      ? const Color(0x40DBE8FF)
                      : const Color(0x3D526078),
                ),
              ),
            ),
            child: material,
          )
        : material;
    Widget fallback() {
      final solid = opaque || nested;
      final panel = ColoredBox(
        color: opaque
            ? (playerControl
                  ? const Color(0xFF1A2231)
                  : color.withValues(alpha: 1))
            : playback && !nested
            ? color
            : color.withValues(
                alpha: nested
                    ? (dark ? .30 : .50)
                    : dense
                    ? .90
                    : tint != null && color.a < 1
                    ? color.a
                    : .81,
              ),
        child: content,
      );
      // Skia can filter the live backdrop even when it cannot run the
      // refraction shader. Paint the rim separately and retain the material's
      // translucency, including when reduced motion is enabled.
      if (playback) {
        return ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: solid
              ? panel
              : BackdropFilter(filter: _controlBlur, child: panel),
        );
      }
      return ClipRSuperellipse(
        borderRadius: BorderRadius.circular(radius),
        child: solid
            ? panel
            : BackdropFilter(filter: dense ? _denseBlur : _blur, child: panel),
      );
    }

    if (!lens || nested || opaque || !ui.ImageFilter.isShaderFilterSupported) {
      return fallback();
    }
    final settings =
        (dark
                ? optical.LiquidGlassSettings.ios26Dark
                : optical.LiquidGlassSettings.ios26Light)
            .copyWith(
              glassColor: glassColor,
              blur: dense ? 9.0 : 4.2,
              blurWeight: 1,
              frost: 0,
              bodyShade: dark && !edgeHighlight ? .22 : 0,
              thickness: radius.clamp(10.0, 30.0),
              refractiveIndex: playerControl ? 1.24 : 1.38,
              chromaticAberration: .018,
              saturation: 1.28,
              lightIntensity: 0,
              ambientStrength: 0,
              fresnelStrength: playerControl ? .12 : 0,
              rimLight: playerControl ? .18 : 0,
              rimShade: 0,
            );
    return FutureBuilder<void>(
      future: _opticsReady,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done || state.hasError) {
          return fallback();
        }
        return optical.GlassContainer(
          shape: optical.LiquidRoundedSuperellipse(borderRadius: radius),
          quality: optical.GlassQuality.premium,
          settings: settings,
          useOwnLayer: true,
          child: content,
        );
      },
    );
  }
}

/// A narrow highlight keeps the expanded player's compact controls legible.
class _PlayerControlRim extends CustomPainter {
  const _PlayerControlRim(this.radius);

  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = (Offset.zero & size).deflate(.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0x6CA9C3ED), Color(0x2DA2ADC7), Color(0x484B76BA)],
      ).createShader(bounds);
    canvas.drawRRect(
      RRect.fromRectAndRadius(bounds, Radius.circular(radius)),
      paint,
    );
  }

  @override
  bool shouldRepaint(_PlayerControlRim oldDelegate) =>
      radius != oldDelegate.radius;
}

class _GlassPass extends InheritedWidget {
  const _GlassPass({required super.child});

  @override
  bool updateShouldNotify(_GlassPass oldWidget) => false;
}
