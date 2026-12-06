import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as glass;

import 'windows_android_playback_dock.dart';

/// Keeps the scrollable source under the dock in one capture layer. Playback
/// controls are painted above that source, so their text never feeds the lens.
class WindowsPlaybackDockScene extends StatelessWidget {
  const WindowsPlaybackDockScene({
    required this.background,
    required this.dock,
    required this.dockClearance,
    this.captureEnabled = true,
    this.captureWidth,
    super.key,
  });

  final Widget background;
  final Widget? dock;
  final double dockClearance;
  final bool captureEnabled;
  final double? captureWidth;

  @override
  Widget build(BuildContext context) => glass.LiquidGlassView(
    // Keep cover details visible through the thin glass. A fixed ratio in
    // logical pixels limits the cost at high Windows display scaling.
    pixelRatio: .80,
    batch: false,
    realTimeCapture:
        captureEnabled && dock != null && !MediaQuery.highContrastOf(context),
    captureOnScheduledFrames: true,
    enableSkiaRefraction: true,
    // Include the strip immediately around the capsule so the lens can
    // sample beyond its outline while still avoiding a full-page raster.
    paintCaptureBounds: (size) => Rect.fromLTRB(
      (size.width - (captureWidth ?? size.width)).clamp(0.0, size.width),
      (size.height - dockClearance - 16).clamp(0.0, size.height),
      size.width,
      size.height,
    ),
    backgroundWidget: background,
    child: dock,
  );
}

/// A clear center and a short refracting bevel share the same optical profile
/// in both themes. The controls are painted after the contrast correction.
class WindowsPlaybackDockMaterial extends StatelessWidget {
  const WindowsPlaybackDockMaterial({
    required this.radius,
    required this.dark,
    required this.sampleBackdrop,
    required this.child,
    this.androidPreview = const bool.fromEnvironment(
      'MESTING_WINDOWS_ANDROID_DOCK_PREVIEW',
      defaultValue: true,
    ),
    super.key,
  });

  final double radius;
  final bool dark;
  final bool sampleBackdrop;
  final Widget child;
  final bool androidPreview;

  static const _blur = 1.65;
  static final _fixedDiffusion = ui.ImageFilter.blur(
    sigmaX: _blur,
    sigmaY: _blur,
  );
  static final _darkContrast = _contrastOverlay(
    channel: 0,
    threshold: .24,
    slope: .78,
  );
  static final _lightContrast = _contrastOverlay(
    channel: 255,
    threshold: .65,
    slope: -1.07,
  );

  // Derive the tint alpha from the brightness of the glass already painted.
  // Clamping negative alpha makes the filter transparent where the backdrop
  // already provides contrast. The slope controls how gently the tint enters.
  static ui.ColorFilter _contrastOverlay({
    required double channel,
    required double threshold,
    required double slope,
  }) => ui.ColorFilter.matrix([
    0, 0, 0, 0, channel, // Red
    0, 0, 0, 0, channel, // Green
    0, 0, 0, 0, channel, // Blue
    .2126 * slope, .7152 * slope, .0722 * slope, 0,
    -255 * threshold * slope, // Alpha
  ]);

  Widget _protectControlContrast(BorderRadius outline) => Stack(
    fit: StackFit.passthrough,
    children: [
      // Apply contrast across the lens silhouette. An inset clip leaves an
      // uncorrected strip that flashes white as bright artwork crosses it.
      Positioned.fill(
        child: IgnorePointer(
          child: ClipRRect(
            borderRadius: outline,
            child: BackdropFilter(
              filter: dark ? _darkContrast : _lightContrast,
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
      child,
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (androidPreview) {
      return WindowsAndroidPlaybackDock(
        radius: radius,
        dark: dark,
        sampleBackdrop: sampleBackdrop,
        child: child,
      );
    }
    final outline = BorderRadius.circular(radius);
    final refractsBackdrop =
        sampleBackdrop || ui.ImageFilter.isShaderFilterSupported;
    final material = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: outline,
        color: dark ? const Color(0x2618191D) : const Color(0x24FAFAFC),
      ),
      child: _protectControlContrast(outline),
    );
    if (refractsBackdrop) {
      return glass.LiquidGlassLens(
        // A captured page may contain transparent gaps above the wallpaper.
        honorBackdropAlpha: true,
        style: glass.LiquidGlassStyle(
          shape: glass.LiquidGlassShape.roundedRectangle(cornerRadius: radius),
          // Bend detail close to the edge, with restrained lighting like the
          // mobile full-glass pill. The lens picks up its rim color from the
          // scene, so a flat background does not acquire a drawn outline.
          refractionIndex: 1.25,
          refractionWidth: 8.5,
          saturation: 1.12,
          blur: _blur,
          specular: glass.LiquidGlassLight.specular(
            thickness: 1.35,
            sharpness: .50,
            angle: 64,
            intensity: dark ? .18 : .28,
            oppositeIntensity: .65,
          ),
        ),
        child: material,
      );
    }
    // Fixed routes end above the dock. Diffuse the live theme behind it
    // without capturing the scrollable page that ends at its upper edge.
    return ClipRRect(
      borderRadius: outline,
      child: BackdropFilter(filter: _fixedDiffusion, child: material),
    );
  }
}
