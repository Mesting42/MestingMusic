import 'dart:ui';

import 'package:flutter/rendering.dart' show Matrix4;

/// Keeps one local clip for a layer whose backdrop can repaint independently.
///
/// GeometryCache publishes a new, immutable path when its shape changes. Only
/// that path's identity and the complete local transform determine this clip;
/// background pixels, tint, frost and the live refraction are never cached here.
/// Matrices are copied because the render pipeline can mutate their storage.
class GlassShapePathCache {
  Path? _path;
  final List<(Path, Matrix4)> _keys = [];

  /// Reuses the exact Path object only while every shape and matrix still match.
  /// Callers must not mutate the returned path or the published geometry paths.
  Path resolve(Iterable<(Path, Matrix4)> shapes) {
    if (_path != null && _matches(shapes)) return _path!;
    _keys.clear();
    final path = Path();
    for (final shape in shapes) {
      _keys.add((shape.$1, Matrix4.copy(shape.$2)));
      path.addPath(shape.$1, Offset.zero, matrix4: shape.$2.storage);
    }
    return _path = path;
  }

  bool _matches(Iterable<(Path, Matrix4)> shapes) {
    var index = 0;
    for (final shape in shapes) {
      if (index >= _keys.length) return false;
      final previous = _keys[index++];
      if (!identical(previous.$1, shape.$1) || previous.$2 != shape.$2) {
        return false;
      }
    }
    return index == _keys.length;
  }

  /// Drop detached geometry references; there is no global or unbounded cache.
  void clear() {
    _path = null;
    _keys.clear();
  }
}
