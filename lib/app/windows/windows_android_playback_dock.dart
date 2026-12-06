import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart';

import '../../features/themes/music_theme_tokens.dart';
import '../../features/themes/theme_pack/theme_pack.dart';

/// Android full-glass material using the Windows dock's cropped backdrop.
/// The playback controls stay in their existing tree.
class WindowsAndroidPlaybackDock extends StatelessWidget {
  const WindowsAndroidPlaybackDock({
    required this.radius,
    required this.dark,
    required this.sampleBackdrop,
    required this.child,
    super.key,
  });

  final double radius;
  final bool dark;
  final bool sampleBackdrop;
  final Widget child;

  // Keep the Windows blur radius over both the refracting and fixed docks.
  static const _blur = 1.65;
  static final _fixedBlur = ui.ImageFilter.blur(sigmaX: _blur, sigmaY: _blur);
  static ui.FragmentProgram? _readyProgram;
  static final _loadingProgram = _loadProgram();

  static Future<ui.FragmentProgram> _loadProgram() async {
    return _readyProgram = await ui.FragmentProgram.fromAsset(
      'shaders/windows_android_playback_dock.frag',
    );
  }

  @override
  Widget build(BuildContext context) {
    final tint = hasBikiniTheme(context)
        ? Theme.of(
            context,
          ).colorScheme.surfaceContainerLow.withValues(alpha: .96)
        : context.musicThemeTokens.appearanceColor(
            const Color(0x80F2F2F7),
            const Color(0xCC1C1C1E),
          );
    final capture = sampleBackdrop
        ? LiquidGlassLensScope.maybeOf(context)
        : null;
    final outline = BorderRadius.circular(radius);
    if (capture == null || capture.useImpellerBackdrop) {
      // Fixed routes reserve space below the page. Diffuse the theme under
      // the capsule in place, since that route has no scrolling capture.
      return ClipRRect(
        borderRadius: outline,
        child: BackdropFilter(
          filter: _fixedBlur,
          child: ColoredBox(color: tint, child: child),
        ),
      );
    }
    Widget refractingMaterial(ui.FragmentProgram program) =>
        _CapturedAndroidGlass(
          program: program,
          scope: capture,
          radius: radius,
          tint: tint,
          dark: dark,
          child: child,
        );

    // Route changes can reuse the compiled program before their first paint.
    final program = _readyProgram;
    if (program != null) return refractingMaterial(program);
    return FutureBuilder<ui.FragmentProgram>(
      future: _loadingProgram,
      builder: (context, snapshot) => switch (snapshot.data) {
        final program? => refractingMaterial(program),
        null => DecoratedBox(
          decoration: BoxDecoration(color: tint, borderRadius: outline),
          child: child,
        ),
      },
    );
  }
}

class _CapturedAndroidGlass extends SingleChildRenderObjectWidget {
  const _CapturedAndroidGlass({
    required this.program,
    required this.scope,
    required this.radius,
    required this.tint,
    required this.dark,
    required super.child,
  });

  final ui.FragmentProgram program;
  final LiquidGlassLensScope scope;
  final double radius;
  final Color tint;
  final bool dark;

  @override
  _RenderCapturedAndroidGlass createRenderObject(BuildContext context) =>
      _RenderCapturedAndroidGlass(program, scope, radius, tint, dark);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderCapturedAndroidGlass renderObject,
  ) => renderObject.update(scope, radius, tint, dark);
}

class _RenderCapturedAndroidGlass extends RenderProxyBox {
  _RenderCapturedAndroidGlass(
    ui.FragmentProgram program,
    this._scope,
    this._radius,
    this._tint,
    this._dark,
  ) : _shader = program.fragmentShader();

  final ui.FragmentShader _shader;
  final Paint _paint = Paint();
  LiquidGlassLensScope _scope;
  double _radius;
  Color _tint;
  bool _dark;

  // Match the Android full-glass capsule. Android calibrates thickness
  // against physical pixels at 3×. The Windows shader works in logical pixels.
  static const _logicalThickness = 30.0 / 3.0;
  static const _refractiveIndex = 1.2;
  static const _dispersion = .01;
  static const _saturation = 1.2;
  static const _lightAngle = .75 * math.pi;

  void update(
    LiquidGlassLensScope scope,
    double radius,
    Color tint,
    bool dark,
  ) {
    if (_scope == scope &&
        _radius == radius &&
        _tint == tint &&
        _dark == dark) {
      return;
    }
    // The scope can be replaced during route changes. Keep only its current
    // capture listener so painting follows the active background.
    if (attached && scope.captureRevision != _scope.captureRevision) {
      _scope.captureRevision.removeListener(markNeedsPaint);
      scope.captureRevision.addListener(markNeedsPaint);
    }
    _scope = scope;
    _radius = radius;
    _tint = tint;
    _dark = dark;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scope.captureRevision.addListener(markNeedsPaint);
  }

  @override
  void detach() {
    _scope.captureRevision.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  void dispose() {
    _shader.dispose();
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;
    final background = _scope.backgroundRenderBox();
    final image = _scope.currentImage() ?? _scope.captureFallback();
    final canvas = context.canvas;
    if (background == null ||
        !background.attached ||
        !background.hasSize ||
        image == null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(offset & size, Radius.circular(_radius)),
        _paint
          ..shader = null
          ..color = _tint,
      );
    } else {
      final region =
          _scope.currentImageRegion?.call() ?? (Offset.zero & background.size);
      final transform = getTransformTo(background);
      final m = transform.storage;
      final origin = MatrixUtils.transformPoint(transform, Offset.zero);
      // Convert from the exact cropped region to texture UVs. The two
      // basis vectors keep route transforms out of the material geometry.
      final uniforms = <double>[
        size.width,
        size.height,
        _radius,
        (origin.dx - region.left) / region.width,
        (origin.dy - region.top) / region.height,
        m[0] / region.width,
        m[1] / region.height,
        m[4] / region.width,
        m[5] / region.height,
        _tint.r,
        _tint.g,
        _tint.b,
        _tint.a,
        WindowsAndroidPlaybackDock._blur,
        _saturation,
        _logicalThickness,
        _refractiveIndex,
        math.cos(_lightAngle),
        math.sin(_lightAngle),
        _dark ? .18 : .28,
        _dark ? 0 : .2,
        _dispersion,
      ];
      for (var i = 0; i < uniforms.length; i++) {
        _shader.setFloat(i, uniforms[i]);
      }
      // Interpolate between texels when a bent ray lands between samples.
      // Nearest sampling of the cropped texture produces bands at the bevel.
      _shader.setImageSampler(0, image, filterQuality: ui.FilterQuality.low);
      canvas
        ..save()
        ..translate(offset.dx, offset.dy)
        ..drawRect(
          (Offset.zero & size).inflate(.75),
          _paint
            ..color = Colors.white
            ..shader = _shader,
        )
        ..restore();
    }
    // Keep all text, progress indicators and hit testing above the shader.
    super.paint(context, offset);
  }
}
