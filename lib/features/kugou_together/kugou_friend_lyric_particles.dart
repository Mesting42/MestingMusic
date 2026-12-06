import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Only a natural, adjacent lyric advance creates a short-lived glyph cloud.
/// Seeking, changing songs and reduced motion replace the text immediately.
class KugouFriendLyricLine extends StatefulWidget {
  const KugouFriendLyricLine({
    required this.trackId,
    required this.index,
    required this.position,
    required this.playing,
    required this.seeking,
    required this.text,
    required this.style,
    super.key,
  });
  final String trackId, text;
  final int index;
  final Duration position;
  final bool playing, seeking;
  final TextStyle style;

  @override
  State<KugouFriendLyricLine> createState() => _KugouFriendLyricLineState();
}

class _KugouFriendLyricLineState extends State<KugouFriendLyricLine>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade =
      AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 560),
      )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() {
            _outgoing?.dispose();
            _outgoing = null;
          });
        }
      });
  _GlyphCloud? _current, _outgoing;
  int _generation = 0;
  int? _sampleStamp;
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = MediaQuery.disableAnimationsOf(context);
    if (_reduced) _clearClouds();
  }

  @override
  void didUpdateWidget(KugouFriendLyricLine oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.trackId == widget.trackId &&
        oldWidget.index == widget.index &&
        oldWidget.text == widget.text) {
      return;
    }
    final delta = widget.position - oldWidget.position;
    final natural =
        !_reduced &&
        TickerMode.valuesOf(context).enabled &&
        widget.playing &&
        !widget.seeking &&
        !oldWidget.seeking &&
        widget.trackId == oldWidget.trackId &&
        widget.index == oldWidget.index + 1 &&
        delta >= Duration.zero &&
        delta < const Duration(seconds: 3);
    _generation++;
    _sampleStamp = null;
    _outgoing?.dispose();
    _outgoing = natural ? _current : null;
    if (!natural) _current?.dispose();
    _current = null;
    _fade.stop();
    if (_outgoing != null) _fade.forward(from: 0);
  }

  void _clearClouds() {
    _generation++;
    _sampleStamp = null;
    _fade.stop();
    _current?.dispose();
    _outgoing?.dispose();
    _current = _outgoing = null;
  }

  @override
  void dispose() {
    _clearClouds();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final scaler = MediaQuery.textScalerOf(context);
      final direction = Directionality.of(context);
      final stamp = Object.hash(
        widget.trackId,
        widget.index,
        widget.text,
        widget.style,
        width,
        scaler,
        direction,
      );
      if (!_reduced &&
          TickerMode.valuesOf(context).enabled &&
          widget.text.isNotEmpty &&
          width.isFinite &&
          width > 0 &&
          _sampleStamp != stamp) {
        _sampleStamp = stamp;
        final generation = ++_generation;
        final text = widget.text, style = widget.style;
        // Rasterize once after layout, never on a position tick or paint.
        // Late results from a seek/track change are disposed, not displayed.
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final cloud = await _GlyphCloud.capture(
            text,
            style,
            width,
            scaler,
            direction,
          );
          if (!mounted || generation != _generation || _reduced) {
            cloud?.dispose();
            return;
          }
          _current?.dispose();
          _current = cloud;
        });
      }
      return AnimatedBuilder(
        animation: _fade,
        builder: (context, _) {
          final cloud = _outgoing;
          final opacity = cloud == null
              ? 1.0
              : Curves.easeOut.transform(
                  ((_fade.value - .12) / .5).clamp(0.0, 1.0),
                );
          return Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.topCenter,
            children: [
              // A wrapped outgoing line keeps its height until it has faded,
              // so its lower glyphs cannot cover the next visible lyric.
              if (cloud != null)
                SizedBox(width: width, height: cloud.image.height.toDouble()),
              Opacity(
                opacity: opacity,
                child: Text(
                  widget.text,
                  textAlign: TextAlign.center,
                  style: widget.style,
                ),
              ),
              if (cloud != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      key: const ValueKey('kugou-room-lyric-particles'),
                      painter: _GlyphCloudPainter(
                        cloud,
                        _fade.value,
                        widget.style.color ??
                            Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      );
    },
  );
}

class _GlyphCloud {
  _GlyphCloud(this.image, this.left, this.points);
  final ui.Image image;
  final double left;
  // x, y, horizontal velocity, vertical velocity, curved drift.
  final Float32List points;
  final groups = List.generate(6, (_) => Float32List(900 * 2));
  final counts = List<int>.filled(6, 0);
  final paints = List.generate(6, (_) => Paint()..strokeCap = StrokeCap.round);
  final imagePaint = Paint();
  void dispose() => image.dispose();

  static Future<_GlyphCloud?> capture(
    String text,
    TextStyle style,
    double width,
    TextScaler scaler,
    TextDirection direction,
  ) async {
    ui.Image? image;
    ui.Picture? picture;
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: style.copyWith(color: Colors.white),
      ),
      textDirection: direction,
      textAlign: TextAlign.center,
      textScaler: scaler,
    );
    try {
      painter.layout(maxWidth: width);
      final w = painter.width.ceil().clamp(1, 2048);
      final h = painter.height.ceil().clamp(1, 512);
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), Offset.zero);
      picture = recorder.endRecording();
      image = await picture.toImage(w, h);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (bytes == null) return null;
      final pixels = bytes.buffer.asUint8List();
      final candidates = <Offset>[];
      for (var y = 1; y < h; y += 2) {
        for (var x = 1; x < w; x += 2) {
          if (pixels[(y * w + x) * 4 + 3] > 64) {
            candidates.add(Offset(x.toDouble(), y.toDouble()));
          }
        }
      }
      // Bound every animation independently of text length and font scaling.
      final stride = (candidates.length / 900).ceil().clamp(1, 1000000);
      final selected = [
        for (var i = 0; i < candidates.length; i += stride) candidates[i],
      ];
      final points = Float32List(selected.length * 5);
      for (var i = 0; i < selected.length; i++) {
        final p = selected[i],
            seed = ((i * 73 + p.dx.toInt() * 19) % 997) / 997;
        final at = i * 5;
        points[at] = p.dx;
        points[at + 1] = p.dy;
        points[at + 2] = (seed - .5) * 60;
        points[at + 3] = -22 - seed * 54;
        points[at + 4] = math.sin(seed * math.pi * 2) * 18;
      }
      final result = _GlyphCloud(image, (width - w) / 2, points);
      image = null; // Ownership moves to the cloud until its fade completes.
      return result;
    } on Object {
      return null;
    } finally {
      image?.dispose();
      picture?.dispose();
      painter.dispose();
    }
  }
}

class _GlyphCloudPainter extends CustomPainter {
  _GlyphCloudPainter(this.cloud, this.progress, this.color);
  final _GlyphCloud cloud;
  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = Curves.easeOutCubic.transform(progress);
    final solid = (1 - progress * 4).clamp(0.0, 1.0);
    if (solid > 0) {
      cloud.imagePaint
        ..color = Colors.white.withValues(alpha: solid)
        ..colorFilter = ColorFilter.mode(color, BlendMode.srcIn);
      canvas.drawImage(cloud.image, Offset(cloud.left, 0), cloud.imagePaint);
    }
    cloud.counts.fillRange(0, 6, 0);
    final points = cloud.points;
    for (var i = 0; i < points.length ~/ 5; i++) {
      final at = i * 5, group = i % 6;
      final output = cloud.counts[group] * 2;
      cloud.groups[group][output] =
          cloud.left +
          points[at] +
          points[at + 2] * t +
          points[at + 4] * t * (1 - t);
      cloud.groups[group][output + 1] = points[at + 1] + points[at + 3] * t;
      cloud.counts[group]++;
    }
    for (var group = 0; group < 6; group++) {
      final count = cloud.counts[group];
      if (count == 0) continue;
      final alpha =
          (1 - progress) *
          (1 - progress) *
          (progress * 8).clamp(0.0, 1.0) *
          (.7 + group * .05);
      cloud.paints[group]
        ..color = color.withValues(alpha: alpha.clamp(0.0, 1.0))
        ..strokeWidth = 1.7 - progress * .8;
      canvas.drawRawPoints(
        ui.PointMode.points,
        Float32List.sublistView(cloud.groups[group], 0, count * 2),
        cloud.paints[group],
      );
    }
  }

  @override
  bool shouldRepaint(_GlyphCloudPainter oldDelegate) =>
      oldDelegate.cloud != cloud ||
      oldDelegate.progress != progress ||
      oldDelegate.color != color;
}
