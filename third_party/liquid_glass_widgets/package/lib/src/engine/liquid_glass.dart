import 'package:flutter/rendering.dart';
import 'internal/transform_tracking_repaint_boundary_mixin.dart';
// Copyright 2024-2025 Tim Lehmann for whynotmake.it. SPDX-License-Identifier: MIT
// Mesting: old geometry/capture rendering retired in favor of Easy lenses.
import 'dart:ui' as ui;
import 'package:flutter/widgets.dart';
import '../easy/easy_glass_bridge.dart';
import '../renderer/glass_materialize_scope.dart';
import 'liquid_glass_blend_group.dart';
import 'liquid_glass_settings.dart';
import 'liquid_shape.dart';

class LiquidGlass extends StatelessWidget {
  /// Creates a new [LiquidGlass] with the given [child] and [shape].
  ///
  /// This will expect a parent [LiquidGlassLayer] to be present in the widget
  /// tree, where the liquid glass effect will be rendered.
  const LiquidGlass({
    required this.child,
    required this.shape,
    this.glassContainsChild = false,
    this.clipBehavior = Clip.hardEdge,
    super.key,
  })  : grouped = false,
        blendGroupLink = null,
        clipExpansion = EdgeInsets.zero,
        shadows = const <BoxShadow>[],
        ownLayerConfig = null,
        captureImage = null,
        captureOriginInScreenSpace = Offset.zero;

  /// Creates a new [LiquidGlass] that is part of a [LiquidGlassBlendGroup].
  ///
  /// This will expect a parent [LiquidGlassBlendGroup] to be present in the
  /// widget tree, as well as a parent [LiquidGlassLayer] above that, where the
  /// result will be rendered.
  const LiquidGlass.grouped({
    required this.child,
    required this.shape,
    super.key,
    this.glassContainsChild = false,
    this.clipBehavior = Clip.hardEdge,
    this.blendGroupLink,
  })  : ownLayerConfig = null,
        clipExpansion = EdgeInsets.zero,
        shadows = const <BoxShadow>[],
        captureImage = null,
        captureOriginInScreenSpace = Offset.zero,
        grouped = true;

  /// Creates a new [LiquidGlass] that creates its own [LiquidGlassLayer].
  ///
  /// While this might seem convenient, creating many individual layers can be
  /// expensive.
  ///
  /// You should prefer rendering multiple [LiquidGlass] shapes that share the
  /// same settings inside a single [LiquidGlassLayer] for better performance.
  const LiquidGlass.withOwnLayer({
    required this.child,
    required this.shape,
    LiquidGlassSettings settings = const LiquidGlassSettings(),
    this.shadows = const <BoxShadow>[],
    super.key,
    this.glassContainsChild = false,
    this.clipBehavior = Clip.hardEdge,
    this.blendGroupLink,
    this.clipExpansion = EdgeInsets.zero,
    this.captureImage,
    this.captureOriginInScreenSpace = Offset.zero,
  })  : ownLayerConfig = settings,
        grouped = false;

  /// The child of this widget.
  ///
  /// You can choose whether this should be rendered "inside" of the glass, or
  /// on top using [glassContainsChild].
  final Widget child;

  /// {@template liquid_glass_renderer.LiquidGlass.shape}
  /// The shape of this glass.
  ///
  /// This is the shape of the glass that will be rendered.
  /// {@endtemplate}
  final LiquidShape shape;

  /// Whether this glass should be rendered "inside" of the glass, or on top.
  ///
  /// If it is rendered inside, the color tint
  /// of the glass will affect the child, and it will also be refracted.
  ///
  /// Defaults to `false`.
  final bool glassContainsChild;

  /// The clip behavior of this glass.
  ///
  /// Defaults to [Clip.none], so [child] will not be clipped.
  final Clip clipBehavior;

  /// Whether this glass is part of a blend group.
  final bool grouped;

  /// The link to this glass's blend group if it is part of one.
  final GlassGroupLink? blendGroupLink;

  /// The settings for this glass if it is supposed to create its own layer.
  final LiquidGlassSettings? ownLayerConfig;

  /// The shadow to pass to the created layer (only applies for withOwnLayer).
  final List<BoxShadow> shadows;

  /// Extra clip expansion forwarded to [LiquidGlassLayer.clipExpansion].
  ///
  /// Only meaningful when using [LiquidGlass.withOwnLayer]. Has no effect on
  /// the grouped or default constructors.
  final EdgeInsets clipExpansion;

  // Capture-path fields — only set by LiquidGlass.withOwnLayer.
  // When non-null, LiquidGlassLayer bypasses its BackdropFilterLayer and
  // feeds this image directly to the shader as uBackgroundTexture.
  final ui.Image? captureImage;
  final Offset captureOriginInScreenSpace;

  @override
  Widget build(BuildContext context) {
    return EasyGlassSurface(
      shape: shape,
      settings: GlassMaterializeScope.resolveSettings(
          context, ownLayerConfig ?? LiquidGlassSettings.of(context)),
      independent: !grouped,
      child: GlassMaterializeScope.wrapContent(context, child),
    );
  }
}

// Geometry-link compatibility type. Easy lenses never instantiate this render object.
class RenderLiquidGlass extends RenderProxyBox
    with TransformTrackingRenderObjectMixin {
  RenderLiquidGlass({
    required LiquidShape shape,
    required bool glassContainsChild,
    required GlassGroupLink? blendGroupLink,
  })  : _shape = shape,
        _glassContainsChild = glassContainsChild,
        _blendGroupLink = blendGroupLink;

  late LiquidShape _shape;
  LiquidShape get shape => _shape;
  set shape(LiquidShape value) {
    if (_shape == value) return;
    _shape = value;
    markNeedsPaint();
    _updateBlendGroupLink();
  }

  bool _glassContainsChild = true;
  bool get glassContainsChild => _glassContainsChild;
  set glassContainsChild(bool value) {
    if (_glassContainsChild == value) return;
    _glassContainsChild = value;
    _updateBlendGroupLink();
  }

  GlassGroupLink? _blendGroupLink;
  set blendGroupLink(GlassGroupLink? value) {
    if (_blendGroupLink == value) return;
    _unregisterFromParentLayer();
    _blendGroupLink = value;
    _registerWithLink();
  }

  final transformLayerHandle = LayerHandle<TransformLayer>();

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _registerWithLink();
  }

  @override
  void detach() {
    _unregisterFromParentLayer();
    transformLayerHandle.layer = null;
    super.detach();
  }

  void _registerWithLink() {
    if (_blendGroupLink != null) {
      _blendGroupLink!.registerShape(
        this,
        _shape,
        glassContainsChild: _glassContainsChild,
      );
    }
  }

  void _unregisterFromParentLayer() {
    _blendGroupLink?.unregisterShape(this);
  }

  void _updateBlendGroupLink() {
    _blendGroupLink?.updateShape(
      this,
      _shape,
      glassContainsChild: _glassContainsChild,
    );
  }

  late Path _lastPath;

  @override
  void performLayout() {
    super.performLayout();
    // Notify parent layer when our layout changes
    _lastPath = shape.getOuterPath(Offset.zero & size);
    _blendGroupLink?.notifyShapeLayoutChanged(this);
  }

  @override
  void onTransformChanged() {
    _blendGroupLink?.notifyShapeTransformChanged(this);
  }

  @override
  GeometryTransformTrackingLayer setUpLayer(Offset offset) =>
      super.setUpLayer(offset)
        ..relativeGeometryIsCurrent = _relativeGeometryIsCurrent;

  bool _relativeGeometryIsCurrent() =>
      _blendGroupLink?.shapeGeometryIsCurrent?.call(this) ?? true;

  @override
  // ignore: must_call_super
  void paint(PaintingContext context, Offset offset) {
    setUpLayer(offset);
    // Push the tracking layer during the normal paint traversal.
    // We pass an empty painter because the child is NOT drawn here;
    // it is drawn by the blend group via paintFromLayer.
    // Pushing the layer ensures it is added to the scene, which
    // allows onTransformChanged to fire when the user scrolls.
    context.pushLayer(layer!, (context, offset) {}, offset);
  }

  void paintFromLayer(
    PaintingContext context,
    Matrix4 transform,
    Offset offset,
  ) {
    if (attached) {
      transformLayerHandle.layer = context.pushTransform(
        needsCompositing,
        offset,
        transform,
        super.paint,
        oldLayer: transformLayerHandle.layer,
      );
    }
  }

  Path getPath() {
    return _lastPath;
  }
}
