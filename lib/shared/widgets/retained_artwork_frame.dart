import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/platform/distribution_channel.dart';
import '../media/artwork_refresh_coordinator.dart';
import 'artwork_viewport_work.dart';
import 'artwork_loading_motion.dart';
import 'music_skeleton_reveal.dart';

/// The frame belongs to the artwork widget and is valid for this build and paint.
typedef ArtworkFrameBuilder =
    Widget Function(BuildContext context, ui.Image? image);

/// Owns the last fully decoded frame, including while the source/provider is
/// replaced. A response-prepared frame can be displayed before the precise
/// sized FileImage resolves. Ownership uses ImageInfo clones, never raw files
/// or a growing tree of old Image widgets.
class RetainedArtworkFrame extends StatefulWidget {
  const RetainedArtworkFrame({
    required this.uri,
    this.scope = 'public-artwork-v1',
    required this.image,
    required this.fallback,
    required this.fit,
    this.width,
    this.height,
    this.onError,
    this.owner,
    this.onReadinessChanged,
    this.viewport,
    this.retryRevision = 0,
    this.animateFirstFrame = false,
    this.featherContainedEdges = false,
    this.decodedFrameBuilder,
    super.key,
  });
  final String uri;
  final String scope;
  final String? owner;
  final ValueChanged<bool>? onReadinessChanged;
  final ArtworkViewportWork? viewport;

  /// Re-resolve an evicted provider even when its URL/size are unchanged.
  /// Keeping this widget's identity preserves its last successful frame.
  final int retryRevision;
  final bool animateFirstFrame, featherContainedEdges;
  final ImageProvider<Object>? image;
  final Widget fallback;
  final ArtworkFrameBuilder? decodedFrameBuilder;
  final double? width, height;
  final BoxFit fit;
  final void Function(Object error, StackTrace? stack)? onError;
  @override
  State<RetainedArtworkFrame> createState() => _RetainedArtworkFrameState();
}

class _RetainedArtworkFrameState extends State<RetainedArtworkFrame>
    with SingleTickerProviderStateMixin {
  AnimationController? _appearance;
  ImageInfo? _frame;
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ImageProvider<Object>? _resolvedImage;
  ImageConfiguration? _configuration;
  DisposableBuildContext<State<RetainedArtworkFrame>>? _deferredContext;
  ArtworkWorkRequest? _decodeWork, _publishWork;
  ImageInfo? _pendingFrame;
  Completer<void>? _firstFrame;
  int _generation = 0;
  bool _active = true;
  bool _sweepArtwork = false, _sweepFirstFrame = false;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sweepArtwork =
        widget.animateFirstFrame &&
        ArtworkLoadingScope.revealsArtworkOf(context);
    _resolve();
  }

  @override
  void didUpdateWidget(covariant RetainedArtworkFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope || oldWidget.owner != widget.owner) {
      _sweepFirstFrame = false;
      _appearance?.value = 1;
      final old = _frame;
      _frame = null;
      widget.onReadinessChanged?.call(false);
      if (old != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
      }
    }
    if (oldWidget.scope != widget.scope ||
        oldWidget.owner != widget.owner ||
        oldWidget.uri != widget.uri ||
        oldWidget.retryRevision != widget.retryRevision ||
        !ArtworkViewportWork.sameSurface(oldWidget.viewport, widget.viewport) ||
        oldWidget.width != widget.width ||
        oldWidget.height != widget.height ||
        oldWidget.image != widget.image) {
      _resolve(force: true);
    }
  }

  void _resolve({bool force = false}) {
    // Insets, text scaling, theme and the retained-tab visibility signals can
    // notify this element without changing its decoder configuration. Keep
    // the existing stream/listener in that case: re-attaching an already ready
    // image clones pixels, reports readiness and queues disposal every time.
    // Hidden tabs detach their listener but retain the last painted pixels.
    if (!TickerMode.valuesOf(context).enabled) {
      _appearance?.value = 1;
      _detach();
      return;
    }
    final configuration = createLocalImageConfiguration(
      context,
      size: widget.width != null && widget.height != null
          ? Size(widget.width!, widget.height!)
          : null,
    );
    if (!force &&
        _resolvedImage != null &&
        _resolvedImage == widget.image &&
        _configuration == configuration) {
      artworkWorkQueue.wake();
      return;
    }
    _detach();
    final prepared = artworkRefreshCoordinator.take(
      widget.uri,
      scope: widget.scope,
    );
    if (prepared != null) _replace(prepared, rebuild: false);
    final image = widget.image;
    if (image == null) return;
    _configuration = configuration;
    _resolvedImage = image;
    final viewport = widget.viewport;
    if (viewport == null) {
      _listen(image, configuration);
      return;
    }
    final generation = _generation;
    unawaited(
      image
          .obtainCacheStatus(
            configuration: configuration,
            handleError: (_, _) {},
          )
          .then((status) {
            if (!mounted || !_active || generation != _generation) return;
            // A fully decoded Flutter cache hit is safe to use during a fling,
            // even after the smaller prepared-frame LRU has evicted that cover.
            if (status != null &&
                !status.pending &&
                (status.keepAlive || status.live)) {
              _listen(image, configuration, rebuildSynchronous: true);
              return;
            }
            _decodeWork = artworkWorkQueue.schedule(
              ArtworkWorkPhase.decode,
              viewport,
              () async {
                _decodeWork = null;
                final firstFrame = _firstFrame = Completer<void>();
                _listen(image, configuration, rebuildSynchronous: true);
                try {
                  await firstFrame.future.timeout(const Duration(seconds: 20));
                } on TimeoutException catch (error, stack) {
                  if (mounted && _active && generation == _generation) {
                    final onError = widget.onError;
                    _detach();
                    onError?.call(error, stack);
                  }
                }
              },
            );
          }),
    );
  }

  void _listen(
    ImageProvider<Object> image,
    ImageConfiguration configuration, {
    bool rebuildSynchronous = false,
  }) {
    // Match Flutter's Image behavior for these retained network/file frames.
    // Cache hits can render immediately, while fast flings can defer a new
    // decode. Detaching releases the context and cancels obsolete deferrals.
    final provider = DistributionChannel.isBeta && widget.viewport == null
        ? ScrollAwareImageProvider<Object>(
            context: _deferredContext = DisposableBuildContext(this),
            imageProvider: image,
          )
        : image;
    final stream = provider.resolve(configuration);
    _stream = stream;
    _listener = ImageStreamListener(
      (info, sync) {
        if (!mounted || !_active || _stream != stream) {
          info.dispose();
          return;
        }
        _finishDecode();
        final viewport = widget.viewport;
        if (sync || viewport == null) {
          _present(info, rebuild: !sync || rebuildSynchronous, animate: !sync);
          return;
        }
        _pendingFrame?.dispose();
        _pendingFrame = info;
        _publishWork ??= artworkWorkQueue.schedule(
          ArtworkWorkPhase.publish,
          viewport,
          () {
            _publishWork = null;
            final frame = _pendingFrame;
            _pendingFrame = null;
            if (frame != null) _present(frame, rebuild: true, animate: true);
          },
        );
      },
      onError: (Object error, StackTrace? stack) {
        _finishDecode();
        if (mounted && _active && _stream == stream) {
          widget.onError?.call(error, stack);
        }
      },
    );
    stream.addListener(_listener!);
  }

  void _finishDecode() {
    _firstFrame?.complete();
    _firstFrame = null;
  }

  void _present(ImageInfo info, {required bool rebuild, bool animate = false}) {
    artworkRefreshCoordinator.remember(widget.uri, info, scope: widget.scope);
    // Warm prepared frames and replacements retain their existing pixels.
    // Only a cold, visible prominent picture gets an entrance.
    if (_frame == null &&
        animate &&
        widget.animateFirstFrame &&
        !MediaQuery.disableAnimationsOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        ArtworkLoadingScope.canReveal(context) &&
        !Scrollable.recommendDeferredLoadingForContext(context) &&
        widget.viewport?.visible != false) {
      if (_sweepArtwork) {
        _sweepFirstFrame = widget.fallback is ArtworkLoadingSlot;
      } else {
        final appearance = _appearance ??= AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
          value: 1,
        );
        appearance.forward(from: 0);
      }
    }
    _replace(info, rebuild: rebuild);
  }

  void _replace(ImageInfo info, {required bool rebuild}) {
    final old = _frame;
    if (old != null && old.scale == info.scale && old.isCloneOf(info)) {
      info.dispose();
      return;
    }
    widget.onReadinessChanged?.call(true);
    if (rebuild) {
      setState(() => _frame = info);
    } else {
      _frame = info;
    }
    // RawImage from the current frame may still be in the layer tree.
    if (old != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => old.dispose());
    }
  }

  void _detach() {
    ++_generation;
    _decodeWork?.cancel();
    _decodeWork = null;
    _publishWork?.cancel();
    _publishWork = null;
    _pendingFrame?.dispose();
    _pendingFrame = null;
    _finishDecode();
    if (_listener != null) _stream?.removeListener(_listener!);
    _deferredContext?.dispose();
    _deferredContext = null;
    _stream = null;
    _listener = null;
    _resolvedImage = null;
    _configuration = null;
  }

  @override
  void deactivate() {
    _active = false;
    _detach();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    _resolve();
  }

  @override
  void dispose() {
    _detach();
    _frame?.dispose();
    _appearance?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final frame = _frame;
    final builder = widget.decodedFrameBuilder;
    if (builder != null) return builder(context, frame?.image);
    final image = frame == null
        ? widget.fallback
        : widget.featherContainedEdges
        ? _FeatheredArtwork(frame.image)
        : RawImage(
            image: frame.image,
            scale: frame.scale,
            width: widget.width,
            height: widget.height,
            fit: widget.fit,
            filterQuality: FilterQuality.medium,
          );
    if (_sweepArtwork) {
      return MusicSkeletonReveal(
        loading: frame == null,
        reveal: _sweepFirstFrame,
        child: image,
      );
    }
    final appearance = _appearance;
    return frame == null || appearance == null
        ? image
        : FadeTransition(opacity: appearance, child: image);
  }
}

/// Preserve the decoded cover's proportions. A narrow gradient inside each
/// letterboxed edge blends the sharp image into a blurred fill of that frame.
class _FeatheredArtwork extends StatelessWidget {
  const _FeatheredArtwork(this.image);
  final ui.Image image;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      if (size.isEmpty) return const SizedBox.shrink();
      final fitted = applyBoxFit(
        BoxFit.contain,
        Size(image.width.toDouble(), image.height.toDouble()),
        size,
      ).destination;
      final horizontal = size.width - fitted.width > .5;
      final vertical = size.height - fitted.height > .5;
      if (!horizontal && !vertical) {
        return RawImage(
          image: image,
          fit: BoxFit.contain,
          filterQuality: FilterQuality.medium,
        );
      }
      final rect = Alignment.center.inscribe(fitted, Offset.zero & size);
      final dimension = horizontal ? fitted.width : fitted.height;
      final feather = (44 / dimension).clamp(.06, .20);
      return Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: ui.ImageFilter.blur(
              sigmaX: 20,
              sigmaY: 20,
              tileMode: TileMode.clamp,
            ),
            child: RawImage(
              image: image,
              fit: BoxFit.cover,
              filterQuality: FilterQuality.medium,
            ),
          ),
          Positioned.fromRect(
            rect: rect,
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: LinearGradient(
                begin: horizontal ? Alignment.centerLeft : Alignment.topCenter,
                end: horizontal
                    ? Alignment.centerRight
                    : Alignment.bottomCenter,
                colors: const [
                  Colors.transparent,
                  Colors.white,
                  Colors.white,
                  Colors.transparent,
                ],
                stops: [0, feather, 1 - feather, 1],
              ).createShader,
              child: RawImage(
                image: image,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
            ),
          ),
        ],
      );
    },
  );
}
