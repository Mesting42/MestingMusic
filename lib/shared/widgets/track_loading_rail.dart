import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';

/// A loading sheen painted over the existing seek rail. Playback owns the
/// state, including remote source resolution before the decoder is opened.
class TrackLoadingRail extends ConsumerStatefulWidget {
  const TrackLoadingRail({required this.color, super.key});

  final Color color;

  @override
  ConsumerState<TrackLoadingRail> createState() => _TrackLoadingRailState();
}

class _TrackLoadingRailState extends ConsumerState<TrackLoadingRail>
    with SingleTickerProviderStateMixin {
  static const _showDelay = Duration(milliseconds: 160);
  late final AnimationController _animation;
  Timer? _delay;
  bool _visible = false;
  bool _animate = true;

  @override
  void initState() {
    super.initState();
    _animation = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 960),
    );
  }

  void _setPending(bool pending) {
    _delay?.cancel();
    _delay = null;
    if (pending) {
      if (_visible) return;
      // Fast cached switches should not flash for a single frame.
      _delay = Timer(_showDelay, () {
        if (!mounted) return;
        setState(() => _visible = true);
        if (_animate) _animation.repeat();
      });
    } else if (_visible) {
      _animation.stop();
      setState(() => _visible = false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final animate = !MediaQuery.disableAnimationsOf(context);
    if (animate == _animate) return;
    _animate = animate;
    if (animate && _visible) {
      _animation.repeat();
    } else {
      _animation.stop();
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final loading = playbackStateProvider.select((state) {
      final stage = state.value?.processingState;
      return stage == AudioProcessingState.loading ||
          stage == AudioProcessingState.buffering;
    });
    ref.listen(loading, (_, pending) => _setPending(pending));
    // The full player may be opened after the handler has begun loading.
    if (ref.read(loading) && !_visible && _delay == null) _setPending(true);
    if (!_visible) return const SizedBox.shrink();

    return IgnorePointer(
      child: Semantics(
        label: '歌曲加载中',
        liveRegion: true,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _RailSheen(_animation, widget.color, animate: _animate),
            size: const Size.fromHeight(5),
          ),
        ),
      ),
    );
  }
}

class _RailSheen extends CustomPainter {
  _RailSheen(this.progress, this.color, {required this.animate})
    : super(repaint: progress);

  final Animation<double> progress;
  final Color color;
  final bool animate;

  @override
  void paint(Canvas canvas, Size size) {
    final rail = Offset.zero & size;
    final band = size.width * .32;
    if (band <= 0) return;
    final left = animate
        ? (size.width + band) * progress.value - band
        : (size.width - band) / 2;
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [
          color.withValues(alpha: 0),
          color.withValues(alpha: .94),
          color.withValues(alpha: 0),
        ],
      ).createShader(Rect.fromLTWH(left, 0, band, size.height));
    canvas.drawRRect(
      RRect.fromRectAndRadius(rail, const Radius.circular(3)),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _RailSheen oldDelegate) =>
      oldDelegate.color != color || oldDelegate.animate != animate;
}
