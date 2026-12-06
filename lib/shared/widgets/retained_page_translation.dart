import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Moves a live, normally repaint-bounded route without rebuilding it.
/// Fractions are relative to the current viewport, including after a resize.
class RetainedPageTranslation extends SingleChildRenderObjectWidget {
  const RetainedPageTranslation({
    required this.motion,
    required this.fraction,
    this.clipToVisible = false,
    required super.child,
    super.key,
  });

  final Listenable motion;
  final Offset Function() fraction;
  final bool clipToVisible;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPageTranslation(motion, fraction, clipToVisible);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderPageTranslation).update(
      motion,
      fraction,
      clipToVisible,
    );
  }
}

class _RenderPageTranslation extends RenderFractionalTranslation {
  _RenderPageTranslation(this._motion, this._fraction, this._clipToVisible)
    : super(translation: Offset.zero);

  Listenable _motion;
  Offset Function() _fraction;
  bool _clipToVisible;
  final _slide = LayerHandle<OffsetLayer>();
  final _clip = LayerHandle<ClipRectLayer>();
  Offset? _paintedDelta;
  Offset _paintOrigin = Offset.zero;

  // Preserve Flutter's hit tests and local-to-global conversion even before
  // a frame paints the new fraction.
  @override
  Offset get translation => _fraction();

  Offset get _translationPixels {
    final fraction = translation;
    return Offset(fraction.dx * size.width, fraction.dy * size.height);
  }

  Rect _visibleStrip(Offset delta) =>
      (Offset.zero & size).intersect(delta & size);

  void update(
    Listenable motion,
    Offset Function() fraction,
    bool clipToVisible,
  ) {
    if (motion != _motion) {
      if (attached) _motion.removeListener(_changed);
      _motion = motion;
      if (attached) _motion.addListener(_changed);
    }
    _fraction = fraction;
    if (_clipToVisible != clipToVisible) {
      _clipToVisible = clipToVisible;
      _paintedDelta = null;
      markNeedsPaint();
    }
    _changed();
  }

  void _changed() {
    if (!hasSize) return;
    final delta = _translationPixels;
    if (delta == _paintedDelta) return;
    final slide = _slide.layer;
    final clip = _clip.layer;
    final visible = _visibleStrip(delta);
    // The display list and its glass layers stay live. During the slide only
    // the translation and, for opaque page pairs, exposed strip move.
    if (slide != null &&
        slide.attached &&
        delta != Offset.zero &&
        !visible.isEmpty &&
        (!_clipToVisible || clip != null)) {
      slide.offset = _paintOrigin + delta;
      if (_clipToVisible) clip!.clipRect = visible.shift(_paintOrigin);
      _paintedDelta = delta;
      owner?.requestVisualUpdate();
    } else {
      markNeedsPaint();
    }
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _motion.addListener(_changed);
  }

  @override
  void detach() {
    _motion.removeListener(_changed);
    _paintedDelta = null;
    super.detach();
  }

  @override
  void dispose() {
    _slide.layer = null;
    _clip.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final delta = _translationPixels;
    _paintedDelta = delta;
    final visible = _visibleStrip(delta);
    if (delta == Offset.zero || visible.isEmpty || child == null) {
      _clip.layer = null;
      _slide.layer = null;
      if (delta == Offset.zero) _paintChild(context, offset);
      return;
    }

    if (!_clipToVisible) {
      _clip.layer = null;
      _paintSlide(context, offset);
      return;
    }
    _clip.layer = context.pushClipRect(
      true,
      offset,
      visible,
      _paintSlide,
      oldLayer: _clip.layer,
    );
  }

  void _paintSlide(PaintingContext context, Offset offset) {
    _paintOrigin = offset;
    final slide = _slide.layer ??= OffsetLayer();
    slide.offset = offset + _paintedDelta!;
    context.pushLayer(slide, _paintChild, Offset.zero);
  }

  void _paintChild(PaintingContext context, Offset offset) {
    if (child case final box?) context.paintChild(box, offset);
  }
}
