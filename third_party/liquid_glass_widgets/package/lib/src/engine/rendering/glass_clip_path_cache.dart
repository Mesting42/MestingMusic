import 'package:flutter/rendering.dart';

/// Equivalent to PaintingContext.pushClipPath, retaining only the shifted path.
///
/// Flutter shifts (copies) the path even at Offset.zero on each paint. Resting
/// live lenses can repaint over scrolling content without changing that clip.
/// Reusing its identity also avoids invalidating ClipPathLayer's clip property.
/// Nothing below the clip, including backdrop filters, is captured or frozen.
class GlassClipPathCache {
  Path? _local, _shifted;
  Offset? _offset;

  Path shift(Path local, Offset offset) {
    if (!identical(local, _local) || offset != _offset) {
      _local = local;
      _offset = offset;
      _shifted = offset == Offset.zero ? local : local.shift(offset);
    }
    return _shifted!;
  }

  ClipPathLayer? push(
    PaintingContext context,
    bool needsCompositing,
    Offset offset,
    Rect bounds,
    Path path,
    PaintingContextCallback painter, {
    Clip clipBehavior = Clip.antiAlias,
    ClipPathLayer? oldLayer,
  }) {
    if (clipBehavior == Clip.none) {
      painter(context, offset);
      return null;
    }
    final offsetBounds = bounds.shift(offset);
    final shifted = shift(path, offset);
    if (!needsCompositing) {
      context.clipPathAndPaint(
          shifted, clipBehavior, offsetBounds, () => painter(context, offset));
      return null;
    }
    final layer = oldLayer ?? ClipPathLayer();
    layer
      ..clipPath = shifted
      ..clipBehavior = clipBehavior;
    context.pushLayer(layer, painter, offset, childPaintBounds: offsetBounds);
    return layer;
  }

  void clear() {
    _local = _shifted = null;
    _offset = null;
  }
}
