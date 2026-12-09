import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../music_platform/data/platform_artwork.dart';
import '../../music_platform/player_artist_photos.dart';
import '../../themes/glass_rendering_mode.dart';
import 'player_album_backdrop.dart';

/// The caller keys the layer by the current recording. Metadata and artwork
/// work for the outgoing song is disposed as soon as playback advances.
class PlayerFullscreenBackdrop extends ConsumerWidget {
  const PlayerFullscreenBackdrop({
    required this.track,
    required this.onAvailabilityChanged,
    super.key,
  });

  final Track track;
  final ValueChanged<bool> onAvailabilityChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hash = track.source == TrackSource.kugou
        ? PlatformArtworkRepository.lookupId(track)
        : null;
    final photos = hash == null
        ? const <String>[]
        : ref.watch(playerArtistPhotosProvider(hash)).value ?? const [];
    final decodeWidth =
        (MediaQuery.sizeOf(context).longestSide *
                MediaQuery.devicePixelRatioOf(context))
            .clamp(1.0, 1920.0);
    return IgnorePointer(
      child: RepaintBoundary(
        child: _BackdropImages(
          track: track,
          photos: photos,
          decodeWidth: decodeWidth,
          onAvailabilityChanged: onAvailabilityChanged,
        ),
      ),
    );
  }
}

class _BackdropImages extends StatefulWidget {
  const _BackdropImages({
    required this.track,
    required this.photos,
    required this.decodeWidth,
    required this.onAvailabilityChanged,
  });

  final Track track;
  final List<String> photos;
  final double decodeWidth;
  final ValueChanged<bool> onAvailabilityChanged;

  @override
  State<_BackdropImages> createState() => _BackdropImagesState();
}

class _BackdropImagesState extends State<_BackdropImages> {
  final _failed = <String>{};
  String? _visible;
  String? _incoming;
  bool _incomingReady = false;
  bool _coverReady = false;
  Timer? _nextPhoto;

  @override
  void initState() {
    super.initState();
    _incoming = widget.photos.firstOrNull;
  }

  @override
  void didUpdateWidget(covariant _BackdropImages oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.photos, widget.photos)) {
      _nextPhoto?.cancel();
      _failed.clear();
      _visible = null;
      _incomingReady = false;
      _incoming = widget.photos.firstOrNull;
      _reportAvailability();
    }
  }

  bool get _hasImage => _coverReady || _visible != null || _incomingReady;

  void _reportAvailability() {
    // A decoded image can arrive during the player's build or layout.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onAvailabilityChanged(_hasImage);
    });
  }

  String? _photoAfter(String? url) {
    final photos = widget.photos;
    final index = photos.indexOf(url ?? '');
    for (var offset = 1; offset <= photos.length; offset++) {
      final candidate = photos[(index + offset) % photos.length];
      if (candidate != _visible && !_failed.contains(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  void _photoLoaded(String url) {
    if (_incoming != url || _incomingReady) return;
    setState(() => _incomingReady = true);
    _reportAvailability();
    if (PlayerMotionPolicy.disabledOf(context)) {
      _finishFade(url);
    }
  }

  void _finishFade(String url) {
    if (_incoming != url || !_incomingReady) return;
    setState(() {
      _visible = url;
      _incoming = null;
      _incomingReady = false;
    });
    final next = _photoAfter(url);
    if (next != null) {
      _nextPhoto?.cancel();
      _nextPhoto = Timer(const Duration(seconds: 15), () {
        if (mounted) setState(() => _incoming = next);
      });
    }
  }

  void _photoFailed(String url) {
    if (!mounted || _incoming != url || _incomingReady) return;
    _failed.add(url);
    setState(() => _incoming = _photoAfter(url));
  }

  @override
  void dispose() {
    _nextPhoto?.cancel();
    super.dispose();
  }

  Widget _photo(String url, {required bool visible}) => AnimatedOpacity(
    key: ValueKey(url),
    opacity: visible ? 1 : 0,
    duration: PlayerMotionPolicy.durationOf(
      context,
      const Duration(milliseconds: 520),
    ),
    curve: Curves.easeInOut,
    onEnd: () => _finishFade(url),
    child: ArtworkImage(
      uri: url,
      decodeWidth: widget.decodeWidth,
      onLoadFailure: () => _photoFailed(url),
      decodedFrameBuilder: (_, image) => _BackdropFrame(
        image: image,
        onReady: (ready) {
          if (ready) _photoLoaded(url);
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      TrackArtwork(
        track: widget.track,
        decodeWidth: widget.decodeWidth,
        decodedFrameBuilder: (_, image) => _BackdropFrame(
          image: image,
          onReady: (ready) {
            if (_coverReady == ready) return;
            setState(() => _coverReady = ready);
            _reportAvailability();
          },
        ),
      ),
      if (_visible case final url?) _photo(url, visible: true),
      if (_incoming case final url?) _photo(url, visible: _incomingReady),
      if (_hasImage)
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x80161920), Color(0x70161920), Color(0xB8161920)],
              stops: [0, .46, 1],
            ),
          ),
        ),
    ],
  );
}

/// Report readiness from the live frame only. The shared artwork widget owns
/// the decoded pixels, including their disposal when a slide is removed.
class _BackdropFrame extends StatefulWidget {
  const _BackdropFrame({required this.image, required this.onReady});

  final ui.Image? image;
  final ValueChanged<bool> onReady;

  @override
  State<_BackdropFrame> createState() => _BackdropFrameState();
}

class _BackdropFrameState extends State<_BackdropFrame> {
  @override
  void initState() {
    super.initState();
    _reportFrame();
  }

  @override
  void didUpdateWidget(covariant _BackdropFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.image == null) != (widget.image == null)) _reportFrame();
  }

  void _reportFrame() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onReady(widget.image != null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final image = widget.image;
    if (image == null) return const SizedBox.shrink();
    return LayoutBuilder(
      builder: (context, bounds) {
        final size = bounds.biggest;
        if (size.isEmpty) return const SizedBox.shrink();
        final source = Size(image.width.toDouble(), image.height.toDouble());
        final fitted = applyBoxFit(BoxFit.contain, source, size).destination;
        final rect = Alignment.center.inscribe(fitted, Offset.zero & size);
        final art = RawImage(
          key: const ValueKey('fullscreen-artwork'),
          image: image,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        );
        if ((size.height - fitted.height).abs() < 1 &&
            (size.width - fitted.width).abs() < 1) {
          return art;
        }
        final vertical = size.height - fitted.height >= 1;
        final feather = (14 / (vertical ? fitted.height : fitted.width)).clamp(
          0.0,
          .12,
        );
        // The original proportions and image bounds survive. Blend only the
        // two edges that meet the blurred extension from this same image.
        return Stack(
          fit: StackFit.expand,
          children: [
            PlayerArtworkWash(source: image, size: size),
            Positioned.fromRect(
              rect: rect,
              child: ShaderMask(
                blendMode: BlendMode.dstIn,
                shaderCallback: (bounds) => LinearGradient(
                  begin: vertical ? Alignment.topCenter : Alignment.centerLeft,
                  end: vertical
                      ? Alignment.bottomCenter
                      : Alignment.centerRight,
                  stops: [0, feather, 1 - feather, 1],
                  colors: const [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                ).createShader(bounds),
                child: art,
              ),
            ),
          ],
        );
      },
    );
  }
}
