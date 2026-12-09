import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/track_artwork.dart';

/// The decorative album wash only changes with decoded artwork or layout.
/// Live glass above it can still sample the composed scene on every frame.
class PlayerAlbumBackdrop extends StatelessWidget {
  const PlayerAlbumBackdrop({required this.track, super.key});

  final Track track;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => TrackArtwork(
      track: track,
      width: 1000,
      height: 1400,
      decodeWidth: 144,
      decodeHeight: 192,
      decodedFrameBuilder: (context, image) =>
          PlayerArtworkWash(source: image, size: constraints.biggest),
    ),
  );
}

/// Bakes a bounded blur from one decoded source and its destination size.
class PlayerArtworkWash extends StatefulWidget {
  const PlayerArtworkWash({
    required this.source,
    required this.size,
    super.key,
  });

  final ui.Image? source;
  final Size size;

  @override
  State<PlayerArtworkWash> createState() => _PlayerArtworkWashState();
}

class _PlayerArtworkWashState extends State<PlayerArtworkWash> {
  static const _blurRadius = 65.0;
  static const _coverScale = 1.4;
  // Retain one decoded source and wash across route recreation. Compare native
  // image handles so a refreshed cover, track change or resize bakes anew.
  static ({ui.Image source, Size size, ui.Image wash})? _lastBake;
  ui.Image? _image;
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _scheduleBake();
  }

  @override
  void didUpdateWidget(covariant PlayerArtworkWash oldWidget) {
    super.didUpdateWidget(oldWidget);
    final sameSource =
        identical(oldWidget.source, widget.source) ||
        (oldWidget.source != null &&
            widget.source != null &&
            oldWidget.source!.isCloneOf(widget.source!));
    if (!sameSource || oldWidget.size != widget.size) {
      _scheduleBake();
    }
  }

  void _scheduleBake() {
    final request = ++_request;
    final source = widget.source;
    if (source == null) {
      _image?.dispose();
      _image = null;
      return;
    }
    final cached = _lastBake;
    if (cached != null &&
        cached.size == widget.size &&
        cached.source.isCloneOf(source)) {
      _image?.dispose();
      _image = cached.wash.clone();
      return;
    }

    // Let the player submit its layout before queueing the one-off raster job.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && request == _request && !widget.size.isEmpty) {
        unawaited(_bake(request, widget.source!.clone(), widget.size));
      }
    });
  }

  Future<void> _bake(int request, ui.Image source, Size size) async {
    // This wash already blurs over 65 logical pixels. A smaller intermediate
    // retains its colour and geometry while keeping the offscreen pass bounded.
    final scale = math.min(.5, 512 / size.longestSide);
    final width = (size.width * scale).ceil();
    final height = (size.height * scale).ceil();
    final rect = Offset.zero & size;
    final cover = Rect.fromCenter(
      center: rect.center,
      width: size.width * _coverScale,
      height: size.height * _coverScale,
    );
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(scale);
    canvas.saveLayer(
      cover,
      Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: _blurRadius,
          sigmaY: _blurRadius,
        ),
    );
    paintImage(
      canvas: canvas,
      rect: cover,
      image: source,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    );
    canvas.restore();
    final picture = recorder.endRecording();
    ui.Image? result;
    try {
      result = await picture.toImage(width, height);
      if (mounted && request == _request) {
        _lastBake?.source.dispose();
        _lastBake?.wash.dispose();
        _lastBake = (source: source.clone(), size: size, wash: result.clone());
      }
    } on Exception {
      // Keep the outgoing wash if the host cannot allocate this intermediate.
    } finally {
      picture.dispose();
      source.dispose();
    }
    if (result == null) return;
    if (!mounted || request != _request) {
      result.dispose();
      return;
    }
    setState(() {
      _image?.dispose();
      _image = result;
    });
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RawImage(
    image: _image,
    fit: BoxFit.fill,
    filterQuality: FilterQuality.medium,
  );
}
