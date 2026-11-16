// Retired renderer retained solely for geometry verification compatibility.
// Copyright 2024-2025 Tim Lehmann for whynotmake.it. SPDX-License-Identifier: MIT
import 'dart:ui';
import 'dart:ui' as ui;
import 'dart:math' show min;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import '../renderer/glass_backdrop_group.dart';
import '../renderer/glass_backdrop_group_boundary.dart';
import '../renderer/glass_backdrop_peer.dart';
import '../../glass_render_diagnostics.dart';
import '../renderer/liquid_glass_push_back_scope.dart';
import '../renderer/liquid_glass_renderer.dart'
    show debugPaintLiquidGlassGeometry;
import '../renderer/liquid_glass_self_scale_scope.dart';
import 'internal/transform_tracking_repaint_boundary_mixin.dart';
import 'liquid_shape.dart';
import 'render_liquid_glass_geometry.dart';
import 'rendering/liquid_glass_render_object.dart';
import 'rendering/rounded_shadow_cache.dart';
import 'rendering/glass_shape_path_cache.dart';
import 'rendering/glass_clip_path_cache.dart';

class RenderLiquidGlassLayer extends LiquidGlassRenderObject
    with TransformTrackingRenderObjectMixin
    implements GlassBackdropParticipant {
  RenderLiquidGlassLayer({
    required super.renderShader,
    required super.devicePixelRatio,
    required super.settings,
    required this.shadows,
    required super.link,
    super.backdropKey,
    super.captureImage,
    super.captureOriginInScreenSpace,
    super.matteAnimation,
    EdgeInsets clipExpansion = EdgeInsets.zero,
    bool selfScaled = false,
    bool pushBackActive = false,
  })  : _clipExpansion = clipExpansion,
        _selfScaled = selfScaled,
        _pushBackActive = pushBackActive;

  // ── Cached filters ──────────────────────────────────────────────────────
  // The BackdropFilterLayers' filters are rebuilt only when their settings
  // change — not on every paint frame during jelly/morph animations.
  ImageFilter? _cachedBlur;
  double _cachedBlurSigma = -1;
  ImageFilter? _cachedFrost;
  double _cachedFrostSigma = -1;
  ColorFilter? _cachedWeight;
  double _cachedWeightValue = 1;
  ImageFilter? _cachedSharedFrost;

  /// Whether this layer's blur and frost share the backdrop read of an
  /// enclosing [GlassBackdropGroup]; see there.
  bool get sharedBackdrop => _sharedBackdrop;
  bool _sharedBackdrop = false;
  set sharedBackdrop(bool value) {
    if (_sharedBackdrop == value) return;
    _sharedBackdrop = value;
    markNeedsPaint();
  }

  /// The group this layer shares the backdrop read with, while it does.
  RenderGlassBackdropGroupBoundary? _group;

  /// Whether the last paint shared the group's backdrop read.
  @visibleForTesting
  bool get debugSharesBackdrop => _sharesBackdrop;
  bool _sharesBackdrop = false;

  @override
  double get sharingReadOutset => settings.effectiveBlur * 3;

  @override
  Rect? sharingBounds(RenderObject group) {
    if (enclosingBackdropGroup(this) != group ||
        _hasBacker ||
        settings.frost > 0 ||
        captureImage != null ||
        _pushBackActive ||
        _selfScaled) {
      return null;
    }
    final translation = MatrixUtils.getAsTranslation(getTransformTo(group));
    if (translation == null) return null;
    var bounds = paintBounds;
    for (final shadow in shadows) {
      if (shadow.color.a > 0) {
        bounds = bounds.expandToInclude(_shadowClip(paintBounds, shadow));
      }
    }
    return bounds.shift(translation);
  }

  @override
  void clearSharedBackdropKeys() {
    _sharesBackdrop = false;
    _blurLayerHandle.layer?.backdropKey = null;
    _frostLayerHandle.layer?.backdropKey = null;
  }

  @override
  void invalidateBackdropSharing() {
    clearSharedBackdropKeys();
    _group?.leave(this);
    _group = null;
    markNeedsPaint();
  }

  /// Runs the group check [paintLiquidGlass] runs; see there.
  @visibleForTesting
  bool debugResolveSharing() => _resolveSharing();

  /// Whether this surface has a visible backer pad painted beneath it (see
  /// `AdaptiveGlass._wrapWithBacker`). The glass's blur has to read that pad
  /// back; a read shared with other members is taken when the first of them
  /// paints, before this surface's pad exists, and would be drawn over it.
  bool get _hasBacker => (settings.effectiveBackerColor?.a ?? 0) > 0;

  /// Joins or leaves the enclosing group for this paint, and says whether
  /// the blur and frost share its backdrop read: only with another member
  /// in it, only while no render pass of its own opens between this layer
  /// and the group (see [opensRenderPassBelow]), and never with a backer of
  /// its own to read back.
  bool _resolveSharing() {
    final group = sharedBackdrop && backdropKey != null && !_hasBacker
        ? enclosingBackdropGroup(this)
        : null;
    if (!identical(group, _group)) {
      _group?.leave(this);
      _group = group;
    }
    group?.join(this);
    return _sharesBackdrop =
        group != null && group.memberCount >= 2 && group.allowsSharing();
  }

  @override
  void detach() {
    _group?.leave(this);
    _group = null;
    _uniformsTransform = null;
    _shapePaths.clear();
    _shapeClip.clear();
    _frostClip.clear();
    _frostRowClip.clear();
    super.detach();
  }

  // ── Baked shadow ────────────────────────────────────────────────────────
  // The shadows drawn once into an image while the geometry holds still, so
  // a resting surface doesn't pay a saveLayer and a blur for them on every
  // frame the backdrop moves. See _paintShadows.
  ui.Image? _lastShadowGeometry;
  ui.Image? _bakedShadow;
  Rect _bakedShadowRect = Rect.zero;
  ui.Image? _bakedShadowGeometry;
  List<BoxShadow>? _bakedShadowList;
  Rect _bakedShadowBounds = Rect.zero;
  double _bakedShadowDpr = 0;
  final _roundedShadows = RoundedShadowCache();

  final _shaderHandle = LayerHandle<BackdropFilterLayer>();
  final _blurLayerHandle = LayerHandle<BackdropFilterLayer>();
  final _frostLayerHandle = LayerHandle<BackdropFilterLayer>();
  final _weightLayerHandle = LayerHandle<BackdropFilterLayer>();
  final _clipRectLayerHandle = LayerHandle<ClipRectLayer>();
  final _clipPathLayerHandle = LayerHandle<ClipPathLayer>();
  final _frostClipLayerHandle = LayerHandle<ClipPathLayer>();
  final _frostRowsLayerHandle = LayerHandle<ClipPathLayer>();

  final _shapePaths = GlassShapePathCache();
  final _shapeClip = GlassClipPathCache();
  final _frostClip = GlassClipPathCache();
  final _frostRowClip = GlassClipPathCache();

  /// The union of [shapes]' paths in local coordinates. A moving backdrop does
  /// not change a resting lens's clip; morphing or moving geometry does.
  Path _shapePath(
    List<(RenderLiquidGlassGeometry, GeometryCache, Matrix4)> shapes,
  ) {
    return _shapePaths.resolve(
      shapes.where((geometry) => geometry.$1.attached).map(
            (geometry) => (geometry.$2.path, geometry.$3),
          ),
    );
  }

  EdgeInsets _clipExpansion;
  set clipExpansion(EdgeInsets value) {
    if (_clipExpansion == value) return;
    _clipExpansion = value;
    markNeedsPaint();
  }

  /// See [LiquidGlassSelfScaleScope]. Repaints on change: the shader's shape
  /// bounds are derived from [matteTransform], which this switches.
  bool _selfScaled;
  set selfScaled(bool value) {
    if (_selfScaled == value) return;
    _selfScaled = value;
    markNeedsPaint();
  }

  /// See [LiquidGlassPushBackScope]. When `false`, [_hasScale] returns
  /// `false` unconditionally — a static app-level scale (e.g.
  /// `responsive_framework`) is never mistaken for a CupertinoSheet push-back.
  bool _pushBackActive;
  set pushBackActive(bool value) {
    if (_pushBackActive == value) return;
    // Called by updateRenderObject during build. An attached ancestor may
    // still need layout (e.g. a newly inserted route SlideTransition), so
    // reading getTransformTo here can throw. Refresh the resting snapshot
    // on the next paint, after the entire ancestor chain has been laid out.
    _pushBackActive = value;
    markNeedsPaint();
  }

  List<BoxShadow> shadows;

  @override
  Size get desiredMatteSize => switch (owner?.rootNode) {
        final RenderView rv => rv.size,
        final RenderBox rb => rb.size,
        _ => Size.zero,
      };

  Matrix4? _unscaledTransform;
  Offset? _unscaledCaptureOrigin;

  // One read-only paint/composition operation sees one transform and one
  // enclosing backdrop pass. UVs, frost rows and retained-filter updates all
  // consume this snapshot instead of walking the same ancestors repeatedly.
  // It is cleared in finally, so later frames and toImage captures stay live.
  Matrix4? _operationTransform;
  Rect? _operationBackdropPass;
  bool _hasOperationCoordinates = false;

  @override
  Matrix4 get screenTransform => _operationTransform ?? super.screenTransform;

  @override
  Rect? enclosingBackdropPassRect() => _hasOperationCoordinates
      ? _operationBackdropPass
      : super.enclosingBackdropPassRect();

  void _beginCoordinates(Matrix4 transform) {
    assert(!_hasOperationCoordinates);
    _operationTransform = transform;
    _operationBackdropPass = super.enclosingBackdropPassRect();
    _hasOperationCoordinates = true;
  }

  void _endCoordinates() {
    _operationTransform = null;
    _operationBackdropPass = null;
    _hasOperationCoordinates = false;
  }

  bool _hasScale(Matrix4 m) {
    // A surface scaling itself leaves its backdrop where it was, so the live
    // transform is the right one and freezing would strand the shape.
    if (_selfScaled) return false;
    // A push-back scope must be active — a persistent app-level scale
    // (e.g. responsive_framework, FittedBox, InteractiveViewer) must never
    // freeze UV coordinates. Only a CupertinoSheet push-back emits the scope.
    if (!_pushBackActive) return false;
    // Detects the CupertinoSheet push-back, which scales the page down
    // uniformly on both X and Y axes simultaneously (< 1.0 on both).
    //
    // Requiring BOTH axes to shrink correctly rejects:
    //   - 1D jelly physics (one axis squashes, the other stretches; always one >= 1.0)
    //   - Pure translations (both axes remain 1.0)
    //   - Z-axis perspective flattening (m[10] == 0 but m[0] == m[5] == 1)
    final scaleX = m[0].abs();
    final scaleY = m[5].abs();
    // Use a very tight tolerance (0.9999) to catch the very first frame of the CupertinoSheet
    // scale animation. A looser tolerance (0.99) allowed early frames of the animation
    // (e.g., 0.995) to overwrite the snapshot before freezing, causing a slight jump.
    const threshold = LiquidGlassSelfScaleScope.freezeScaleThreshold;
    return (scaleX < threshold && scaleX > 0.0) &&
        (scaleY < threshold && scaleY > 0.0);
  }

  /// Snapshots the layer's current screen-space transform and capture origin
  /// whenever no ancestor scale is active. When a scale IS active (e.g.
  /// CupertinoSheet push-back), the snapshot is frozen at the last unscaled
  /// values so [matteTransform] and [captureOriginInScreenSpace] can return
  /// coordinates that match the unscaled [captureImage] texture.
  ///
  /// Called from [paint] on every frame, and from [_updateAtComposite] when
  /// a move reuses the last paint — not from [onTransformChanged] — because
  /// [GeometryTransformTrackingLayer] skips the callback on the very first
  /// frame (when [_lastTransform] is null), and only fires again when the
  /// accumulated transform actually changes between scene builds.  A
  /// CupertinoSheet that opens before any movement would leave
  /// [_unscaledTransform] null if we relied on [onTransformChanged] alone,
  /// causing the frozen-coordinate fallback to silently miss.
  ///
  /// Updating a cached field inside [paint] or while compositing is safe: it
  /// calls no [markNeedsPaint], no [setState], and no layout-invalidation, so
  /// it does not violate Flutter's read-only paint contract.
  void _updateScaleState(
      Matrix4 currentTransform, Offset currentCaptureOrigin) {
    if (!_hasScale(currentTransform)) {
      _unscaledTransform = currentTransform;
      _unscaledCaptureOrigin = currentCaptureOrigin;
    }
  }

  @override
  Matrix4 get matteTransform {
    if (_unscaledTransform case final frozen? when _hasScale(screenTransform)) {
      return frozen;
    }
    return screenTransform;
  }

  @override
  Offset get captureOriginInScreenSpace {
    if (_unscaledCaptureOrigin case final frozen?
        when _hasScale(screenTransform)) {
      return frozen;
    }
    return super.captureOriginInScreenSpace;
  }

  @override
  void onTransformChanged() {
    // Geometry is in LOCAL space; matteTransform is applied at paint time,
    // so only a repaint — not a layout/geometry rebuild — is required here.
    markNeedsPaint();
  }

  @override
  GeometryTransformTrackingLayer setUpLayer(Offset offset) =>
      super.setUpLayer(offset)..updateAtComposite = _updateAtComposite;

  /// The offset of the last [paintLiquidGlass], which its clips are shifted by.
  Offset _paintOffset = Offset.zero;

  /// The transform the shader filter's screen-space uniforms were last
  /// written for, by [paintLiquidGlass] or [_updateAtComposite].
  Matrix4? _uniformsTransform;
  Rect? _uniformsBackdropPass;

  /// Moves the last paint's screen-space uniforms to where an ancestor moved
  /// this layer without repainting it (a reused repaint boundary: layout or a
  /// scroll that only translated it), in the frame being composited.
  bool _updateAtComposite(Matrix4 transform) {
    // A press/ancestor transform can reuse retained glass without painting it.
    // Strict chrome peers must drop ALL old keys before the later peer is
    // composited; ordinary layered glass keeps its original grouping policy.
    final previousGroup = _group;
    if (previousGroup?.requireDisjointBounds ?? false) {
      if (!_resolveSharing()) previousGroup!.clearSharedKeys();
    }
    final shaderLayer = _shaderHandle.layer;
    final clipLayer = _clipRectLayerHandle.layer;
    if (!attached ||
        debugPaintLiquidGlassGeometry ||
        shaderLayer == null ||
        clipLayer == null ||
        geometryImage == null ||
        captureImage != null) {
      return false;
    }
    _beginCoordinates(transform);
    try {
      final pass = enclosingBackdropPassRect();
      // Painted this frame where it is now: the layers are already current.
      if (transform == _uniformsTransform && pass == _uniformsBackdropPass) {
        return true;
      }
      _uniformsTransform = null;
      final prevFrostRows = frostRowsPath;
      _updateScaleState(transform, super.captureOriginInScreenSpace);
      writeScreenUniforms();
      // uFrost.x switches on frostRowsPath; that needs the full paint.
      if ((frostRowsPath != null) != (prevFrostRows != null)) return false;
      // Re-add the clips around changed layers instead of their retained copy.
      if (!_Recomposite.mark(clipLayer)) return false;
      if (frostRowsPath case final rows?) {
        final rowsLayer = _frostRowsLayerHandle.layer;
        if (rowsLayer == null) return false;
        if (!identical(rows, prevFrostRows)) {
          if (!_Recomposite.mark(_frostClipLayerHandle.layer)) return false;
          rowsLayer.clipPath = _frostRowClip.shift(rows, _paintOffset);
        }
      }
      // The filter holds the uniforms it was created with.
      shaderLayer.filter = ImageFilter.shader(renderShader!);
      _uniformsTransform = transform;
      _uniformsBackdropPass = pass;
      return true;
    } finally {
      _endCoordinates();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!attached) return;
    // Refresh before the base paint reads matteTransform to build geometry.
    // This also records the resting baseline when geometry is not ready yet.
    _beginCoordinates(getTransformTo(null));
    try {
      _updateScaleState(screenTransform, super.captureOriginInScreenSpace);
      super.paint(context, offset);
    } finally {
      _endCoordinates();
    }
  }

  @override
  void paintLiquidGlass(
    PaintingContext context,
    Offset offset,
    List<(RenderLiquidGlassGeometry, GeometryCache, Matrix4)> shapes,
    Rect boundingBox,
  ) {
    if (!attached) return;
    _paintOffset = offset;
    _uniformsTransform = screenTransform;
    _uniformsBackdropPass = enclosingBackdropPassRect();
    final shared = _resolveSharing();
    GlassRenderDiagnostics.count(GlassRenderMetric.glassPaints);

    // ── Pass 0: SDF Shadows ──────────────────────────────────────────────────
    if (shadows.isNotEmpty && geometryImage != null) {
      _paintShadows(
        context.canvas,
        offset,
        geometryImage!,
        geometryLocalBounds,
        profile: _roundedShadowProfile(shapes),
      );
    }

    // ── Pass 1a: Blur ────────────────────────────────────────────────────────
    // Use Flutter's native ImageFilter.blur for smooth, multi-pass Gaussian
    // quality (the inline 9-tap shader approximation was pixelated with text).
    // Clip tightly to the actual pill shape path — no expansion needed here.
    //
    // Under a frost the render shader blurs the ghost itself, from the sharp
    // rows the frost pass leaves (see Pass 1b), so there is no blur pass
    // unless the blur is wider than the shader takes.
    final frostRows = frostRowsPath;
    final needsBlur = settings.effectiveBlur > 0 &&
        (frostRows == null ||
            settings.effectiveBlur * devicePixelRatio >
                LiquidGlassRenderObject.frostGhostMaxSigma);
    // Blur and frost use the same shape and offset in this paint.
    final shapePath =
        needsBlur || frostRows != null ? _shapePath(shapes) : null;
    if (needsBlur) {
      final blurSigma = settings.effectiveBlur;
      GlassRenderDiagnostics.count(GlassRenderMetric.blurPasses);
      if (shared) {
        GlassRenderDiagnostics.count(GlassRenderMetric.sharedBlurPasses);
      }
      // Reuse cached blur filter when sigma hasn't changed.
      if (_cachedBlur == null || _cachedBlurSigma != blurSigma) {
        _cachedBlur = ImageFilter.blur(
          tileMode: TileMode.mirror,
          sigmaX: blurSigma,
          sigmaY: blurSigma,
        );
        _cachedBlurSigma = blurSigma;
      }

      final blurLayer = (_blurLayerHandle.layer ??= BackdropFilterLayer())
        // Outside a group the key is this layer's own BackdropGroup. A group
        // member that does not share this frame (alone, or in a render pass
        // of its own) must not use the group's key.
        ..backdropKey = shared || !sharedBackdrop ? backdropKey : null
        ..filter = _cachedBlur!;

      _clipPathLayerHandle.layer = _shapeClip.push(
        context,
        needsCompositing,
        offset,
        boundingBox,
        shapePath!,
        (context, offset) {
          context.pushLayer(
            blurLayer,
            (context, offset) {
              paintShapeContents(context, offset, shapes, insideGlass: true);
            },
            offset,
          );
        },
        oldLayer: _clipPathLayerHandle.layer,
      );
    } else if (frostRows != null) {
      _blurLayerHandle.layer = null;
      // Straight onto the backdrop, where the frost will read it.
      _clipPathLayerHandle.layer = _shapeClip.push(
        context,
        needsCompositing,
        offset,
        boundingBox,
        shapePath!,
        (context, offset) {
          paintShapeContents(context, offset, shapes, insideGlass: true);
        },
        oldLayer: _clipPathLayerHandle.layer,
      );
    } else {
      _blurLayerHandle.layer = null;
      _clipPathLayerHandle.layer = null;
    }

    // ── Pass 1b: Frost ───────────────────────────────────────────────────────
    // The cloud of iOS 27 glass: a wide blur of the backdrop, written only to
    // alternate pixel rows of the shape (frostRowsPath), so the sharp
    // backdrop survives on the rows between. The render shader reads both
    // and makes the ghost, the clamp and the mix itself (uFrost), which keeps
    // the frost to one plain blur pass: on Impeller any other filter stage
    // composed with a backdrop blur measured as costly as a pass over the
    // whole screen. Not part of the layer's BackdropGroup, so that content
    // painted inside the glass above is in what it reads, unless the layer
    // sits in a GlassBackdropGroup.
    if (frostRows != null) {
      final frostSigma = settings.effectiveFrost;
      if (_cachedFrost == null || _cachedFrostSigma != frostSigma) {
        _cachedSharedFrost = null;
        _cachedFrost = ImageFilter.blur(
          tileMode: TileMode.mirror,
          sigmaX: frostSigma,
          sigmaY: frostSigma,
        );
        _cachedFrostSigma = frostSigma;
      }
      final weight = settings.frostWeight;
      final weighted = weight != 1.0 && weight > 0;
      if (weighted && (_cachedWeight == null || _cachedWeightValue != weight)) {
        // alpha = base + slope * luma, with white weighing `weight` times
        // black and the heavier end at 1.
        final base = weight > 1 ? 1 / weight : 1.0;
        final slope = weight > 1 ? 1 - 1 / weight : weight - 1;
        _cachedWeight = ColorFilter.matrix(<double>[
          1, 0, 0, 0, 0, //
          0, 1, 0, 0, 0, //
          0, 0, 1, 0, 0, //
          slope * 0.2126, slope * 0.7152, slope * 0.0722, base, 0, //
        ]);
        _cachedWeightValue = weight;
        _cachedSharedFrost = null;
      }
      // In a GlassBackdropGroup the frost reads the group's shared backdrop,
      // so the weight can't be written into the backdrop by a pass of its
      // own first: it goes ahead of the blur in the same filter. Alone that
      // costs more than the two passes; shared, the engine runs the filter
      // once for every surface with the same settings.
      ImageFilter frostFilter = _cachedFrost!;
      if (shared && weighted) {
        frostFilter = _cachedSharedFrost ??= ImageFilter.compose(
          outer: _cachedFrost!,
          inner: _cachedWeight!,
        );
      }
      final frostLayer = (_frostLayerHandle.layer ??= BackdropFilterLayer())
        ..backdropKey = shared ? backdropKey : null
        // Replaces rather than covers the weighted pixels below, so the
        // cloud rows keep the blurred weight in their alpha.
        ..blendMode = weighted ? BlendMode.src : BlendMode.srcOver
        ..filter = frostFilter;

      // frostWeight: the shape is first given an alpha that weights each
      // pixel by its luminance, colour premultiplied by it, so the blur's
      // unpremultiplied result is a weighted mean in which light (or dark)
      // pixels count for more; the sharp rows unpremultiply back to what
      // they were. A lone colour filter stays within the clip; ahead of the
      // blur in one filter it would not.
      if (weighted && !shared) {
        (_weightLayerHandle.layer ??= BackdropFilterLayer())
          ..backdropKey = null
          // Only the alpha is taken: the pixels beneath keep their colour,
          // premultiplied by it.
          ..blendMode = BlendMode.dstIn
          ..filter = _cachedWeight!;
      } else {
        _weightLayerHandle.layer = null;
      }

      _frostClipLayerHandle.layer = _frostClip.push(
        context,
        needsCompositing,
        offset,
        boundingBox,
        shapePath!,
        (context, offset) {
          if (_weightLayerHandle.layer case final weightLayer?) {
            context.pushLayer(weightLayer, (context, offset) {}, offset);
          }
          _frostRowsLayerHandle.layer = _frostRowClip.push(
            context,
            needsCompositing,
            offset,
            boundingBox,
            frostRows,
            (context, offset) {
              context.pushLayer(frostLayer, (context, offset) {}, offset);
            },
            clipBehavior: Clip.hardEdge,
            oldLayer: _frostRowsLayerHandle.layer,
          );
        },
        oldLayer: _frostClipLayerHandle.layer ?? _ClipPathLayer(),
      );
    } else {
      _frostLayerHandle.layer = null;
      _weightLayerHandle.layer = null;
      _frostClipLayerHandle.layer = null;
      _frostRowsLayerHandle.layer = null;
    }

    // ── Pass 2: Glass refraction + lighting shader ────────────────────────────
    // Inflate the clip rect by _clipExpansion so jelly squash-and-stretch can
    // push deformed pixels beyond the tight bounding box without a hard clip
    // edge. For static glass _clipExpansion == EdgeInsets.zero (no-op).
    final clipRect = _clipExpansion == EdgeInsets.zero
        ? boundingBox
        : Rect.fromLTRB(
            boundingBox.left - _clipExpansion.left,
            boundingBox.top - _clipExpansion.top,
            boundingBox.right + _clipExpansion.right,
            boundingBox.bottom + _clipExpansion.bottom,
          );

    // Capture path: when a pre-captured background image is available, bypass
    // the BackdropFilterLayer entirely and draw the shader directly onto the
    // canvas, binding the captured image as uBackgroundTexture (slot 0).
    // This eliminates the live compositor read, making the indicator rendering
    // deterministic and immune to Impeller compositor ordering bugs (#99).
    //
    // IMPORTANT: skip the capture path when the ancestor transform applies a scale
    // (e.g. during a CupertinoSheet drag). The capture image's UV coordinates are
    // computed relative to the layer's original bounds. When scaled, FlutterFragCoord()
    // shifts relative to the baked UV constants, sending samples out of range →
    // The captureImage path correctly maps coordinates on Impeller, but suffers from
    // double-scaling if the ancestor transform applies a scale (like CupertinoSheet drag),
    // because the captureImage itself is captured unscaled.
    // To fix this, we snapshot the layer's unscaled transform on every paint
    // via _updateScaleState. The moment a 3D perspective scale is applied,
    // the snapshot stops updating. The matteTransform and
    // captureOriginInScreenSpace getters then return the last known unscaled
    // coordinates, perfectly neutralising the double-scale artifact.

    if (captureImage case final capture?) {
      paintLiquidGlassWithCapture(
        context,
        offset,
        shapes,
        clipRect,
        capture,
      );
      // paintLiquidGlassWithCapture handles all three passes (blur, shader, contents).
      // Release the stale BackdropFilter layer handles so the engine can collect
      // the offscreen surface when we're no longer using the backdrop path.
      _shaderHandle.layer = null;
      _clipRectLayerHandle.layer = null;
      // Capture path does not open a live backdrop pass — clear so that
      // descendant glass does not inherit a stale pass rect.
      backdropPassClipRectLocal = null;
      return;
    }
    // BackdropFilter path (default): live compositor read via BackdropFilterLayer.
    // Publish the clip rect so descendant premium glass can find the pass their
    // FlutterFragCoord() is relative to (see enclosingBackdropPassRect).
    backdropPassClipRectLocal = clipRect;
    final shaderLayer = (_shaderHandle.layer ??= BackdropFilterLayer())
      ..filter = ImageFilter.shader(renderShader!);
    GlassRenderDiagnostics.count(GlassRenderMetric.shaderPasses);

    _clipRectLayerHandle.layer = context.pushClipRect(
      needsCompositing,
      offset,
      clipRect,
      (context, offset) {
        context.pushLayer(
          shaderLayer,
          (context, offset) {
            paintShapeContents(context, offset, shapes, insideGlass: false);
          },
          offset,
        );
      },
      oldLayer: _clipRectLayerHandle.layer ?? _ClipRectLayer(),
    );
  }

  /// Draws [shadows] under the glass.
  ///
  /// While the geometry changes from frame to frame (a jelly squash, a morph)
  /// they are drawn live. Once the same geometry image is painted a second
  /// time they are drawn once into an image and that image is drawn from
  /// then on: same pixels, but no saveLayer and no blur per frame.
  void _paintShadows(
    Canvas canvas,
    Offset offset,
    ui.Image geometry,
    Rect bounds, {
    RoundedShadowProfile? profile,
  }) {
    final stable = identical(geometry, _lastShadowGeometry);
    _lastShadowGeometry = geometry;
    // A settled capsule must prefer the complete shadow image. The width-only
    // cache below retains blurred corners, but still composites a dstOut layer
    // for every shadow on every frame. It is useful while morphing, not while
    // this exact matte, bounds, DPR and shadow list remain unchanged.
    if (stable) {
      if (!identical(_bakedShadowGeometry, geometry) ||
          !listEquals(_bakedShadowList, shadows) ||
          _bakedShadowBounds != bounds ||
          _bakedShadowDpr != devicePixelRatio) {
        _bakeShadows(geometry, bounds);
      }
      if (_bakedShadow case final baked?) {
        GlassRenderDiagnostics.count(GlassRenderMetric.shadowCacheHits);
        canvas.drawImageRect(
          baked,
          Rect.fromLTWH(0, 0, baked.width.toDouble(), baked.height.toDouble()),
          _bakedShadowRect.shift(offset),
          Paint()..filterQuality = FilterQuality.low,
        );
        return;
      }
    }
    if (_roundedShadows.paint(
      canvas: canvas,
      offset: offset,
      bounds: profile?.bounds ?? bounds,
      dpr: devicePixelRatio,
      profile: profile,
      shadows: shadows,
      rasterizeBlur: (target, shadow) =>
          _drawShadowBlur(target, bounds, geometry, shadow),
      cutout: (target, shift) => target.drawImageRect(
          geometry,
          Rect.fromLTWH(
              0, 0, geometry.width.toDouble(), geometry.height.toDouble()),
          bounds.shift(shift),
          Paint()..blendMode = BlendMode.dstOut),
      onBake: () => GlassRenderDiagnostics.count(GlassRenderMetric.shadowBakes),
      onHit: () =>
          GlassRenderDiagnostics.count(GlassRenderMetric.shadowCacheHits),
    )) {
      return;
    }
    _drawShadows(canvas, bounds.shift(offset), geometry);
  }

  /// Only one translated standard rounded rectangle has a uniform straight
  /// middle strip. Blends, rotations, changing corners/heights and the frost
  /// silhouette continue to render their exact live shadow masks.
  RoundedShadowProfile? _roundedShadowProfile(
      List<(RenderLiquidGlassGeometry, GeometryCache, Matrix4)> geometries) {
    if (geometries.length != 1 ||
        settings.effectiveThickness <= 0 ||
        settings.effectiveFrost > 0) {
      return null;
    }
    final (_, geometry, transform) = geometries.single;
    if (geometry.shapes.length != 1) return null;
    final translation = MatrixUtils.getAsTranslation(transform);
    final shape = geometry.shapes.single;
    if (translation == null ||
        shape.shape is! LiquidRoundedRectangle ||
        shape.shapeToGeometry == null ||
        MatrixUtils.getAsTranslation(shape.shapeToGeometry!) == null) {
      return null;
    }
    final rect = shape.shapeBounds.shift(translation);
    final radius = min(shape.rawCornerRadius, rect.height / 2);
    if (rect.width < radius * 2 || !rect.isFinite || rect.isEmpty) return null;
    return RoundedShadowProfile(
      bounds: rect,
      radius: radius,
      nativeEdge: settings.rimShade > 0,
    );
  }

  void _bakeShadows(ui.Image geometry, Rect bounds) {
    _bakedShadow?.dispose();
    _bakedShadow = null;
    _bakedShadowGeometry = geometry;
    _bakedShadowList = List.of(shadows);
    _bakedShadowBounds = bounds;
    _bakedShadowDpr = devicePixelRatio;

    Rect? area;
    for (final shadow in shadows) {
      if (shadow.color.a == 0) continue;
      final clip = _shadowClip(bounds, shadow);
      area = area == null ? clip : area.expandToInclude(clip);
    }
    if (area == null) return;
    final dpr = devicePixelRatio;
    // Anchor the offscreen raster to the same physical-pixel grid as the live
    // canvas. Keeping a fractional origin here rasterized then resampled the
    // inner cutout at two different phases, most visible at fractional DPR.
    final left = (area.left * dpr).floorToDouble() / dpr;
    final top = (area.top * dpr).floorToDouble() / dpr;
    final width = ((area.right - left) * dpr).ceil();
    final height = ((area.bottom - top) * dpr).ceil();
    if (width <= 0 || height <= 0) return;
    // Whole physical pixels, so the image is drawn back unscaled.
    final rect = Rect.fromLTWH(left, top, width / dpr, height / dpr);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)
      ..scale(dpr)
      ..translate(-rect.left, -rect.top);
    _drawShadows(canvas, bounds, geometry, baking: true);
    final picture = recorder.endRecording();
    GlassRenderDiagnostics.count(GlassRenderMetric.shadowBakes);
    _bakedShadow = picture.toImageSync(width, height);
    picture.dispose();
    _bakedShadowRect = rect;
  }

  /// Paints the shadows as a paint pass would, for tests: [geometry] stands
  /// in for the geometry matte and [bounds] for where it lies.
  @visibleForTesting
  void debugPaintShadows(
    Canvas canvas,
    Offset offset,
    ui.Image geometry,
    Rect bounds, {
    RoundedShadowProfile? profile,
  }) =>
      _paintShadows(canvas, offset, geometry, bounds, profile: profile);

  /// The image the shadows are baked into, once the geometry held still.
  @visibleForTesting
  ui.Image? get debugBakedShadow => _bakedShadow;

  static Rect _shadowClip(Rect bounds, BoxShadow shadow) =>
      // Inflated so large blurs aren't cut off.
      bounds
          .shift(shadow.offset)
          .inflate(shadow.spreadRadius + shadow.blurRadius * 3);

  void _drawShadowBlur(
      Canvas canvas, Rect bounds, ui.Image geometry, BoxShadow shadow) {
    canvas.drawImageRect(
        geometry,
        Rect.fromLTWH(
            0, 0, geometry.width.toDouble(), geometry.height.toDouble()),
        bounds.shift(shadow.offset),
        Paint()
          ..colorFilter = ColorFilter.mode(shadow.color, BlendMode.srcIn)
          ..imageFilter = ImageFilter.blur(
              sigmaX: shadow.blurSigma,
              sigmaY: shadow.blurSigma,
              tileMode: TileMode.decal));
  }

  void _drawShadows(Canvas canvas, Rect bounds, ui.Image geometry,
      {bool baking = false}) {
    final src = Rect.fromLTWH(
      0,
      0,
      geometry.width.toDouble(),
      geometry.height.toDouble(),
    );
    for (final shadow in shadows) {
      if (shadow.color.a == 0) continue;
      if (!baking) {
        GlassRenderDiagnostics.count(GlassRenderMetric.shadowLivePasses);
      }

      canvas.saveLayer(_shadowClip(bounds, shadow), Paint());

      // 1. Draw the geometry matte as a blurred, tinted shadow
      _drawShadowBlur(canvas, bounds, geometry, shadow);

      // 2. GPU Cutout (dstOut): punch out the interior using the same geometry
      // matte to prevent the glass from blurring its own shadow (dirty rim).
      canvas.drawImageRect(
        geometry,
        src,
        bounds,
        Paint()..blendMode = BlendMode.dstOut,
      );

      canvas.restore();
    }
  }

  @override
  void dispose() {
    _roundedShadows.dispose();
    _shapePaths.clear();
    _shapeClip.clear();
    _frostClip.clear();
    _frostRowClip.clear();
    _bakedShadow?.dispose();
    _bakedShadow = null;
    _bakedShadowGeometry = null;
    _lastShadowGeometry = null;
    // Eagerly clear filter references on the backdrop layers before nulling
    // the handles. During isolate shutdown on Mali GPUs, GC finalization of
    // BackdropFilterLayer retains DlRuntimeEffectColorSource → TextureVK →
    // Vulkan mutex chains that outlive the GPU context (Crash 2). Clearing
    // the filter property breaks this retention chain immediately.
    _shaderHandle.layer?.filter = ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    _blurLayerHandle.layer?.filter = ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    _frostLayerHandle.layer?.filter = ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    _weightLayerHandle.layer?.filter = ImageFilter.blur(sigmaX: 0, sigmaY: 0);
    _shaderHandle.layer = null;
    _blurLayerHandle.layer = null;
    _frostLayerHandle.layer = null;
    _weightLayerHandle.layer = null;
    _clipRectLayerHandle.layer = null;
    _clipPathLayerHandle.layer = null;
    _frostClipLayerHandle.layer = null;
    _frostRowsLayerHandle.layer = null;
    _uniformsTransform = null;
    backdropPassClipRectLocal = null;
    super.dispose();
  }
}

/// A layer that can be re-added to the scene being built, in place of its
/// retained copy, when a layer below it changed during compositing.
///
/// [Layer.markNeedsAddToScene] does not propagate to the parent. That is
/// enough here because the parent these clips share with the
/// [GeometryTransformTrackingLayer] is re-added on every frame:
/// [Layer.updateSubtreeNeedsAddToScene] marks it for the tracking layer's
/// [Layer.alwaysNeedsAddToScene].
mixin _Recomposite on Layer {
  /// Marks [layer] to be re-added; false when it is not a [_Recomposite].
  static bool mark(Layer? layer) {
    if (layer case final _Recomposite layer) {
      layer.markNeedsAddToScene();
      return true;
    }
    return false;
  }
}

class _ClipRectLayer = ClipRectLayer with _Recomposite;

class _ClipPathLayer = ClipPathLayer with _Recomposite;
