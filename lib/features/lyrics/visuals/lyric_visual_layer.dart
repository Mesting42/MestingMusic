import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/music_rhythm.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_glass_rendering.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../desktop_lyric_media.dart';
import 'lyric_fx_settings.dart';
import 'lyric_stage_points.dart';
import 'lyric_visual_painter.dart';
import 'lyric_visual_preferences.dart';
import 'lyric_whale_stage.dart';
import 'lyric_phoenix_stage.dart';
import 'mineradio_stage.dart';

/// Only the backdrop watches the effect preference. The foreground keeps its
/// existing element tree, scroll position and lyric timing during a switch.
class LyricVisualLayer extends ConsumerWidget {
  const LyricVisualLayer({
    required this.track,
    this.orbit,
    this.preview = false,
    this.onPalette,
    this.onDisplayable,
    this.startupBackdrop,
    this.retainArtworkOnChange = false,
    this.prepareWhileHidden = false,
    this.visible = true,
    super.key,
  });

  final Track track;
  final bool preview;
  final Widget? startupBackdrop;
  final bool retainArtworkOnChange;
  final bool prepareWhileHidden, visible;
  final ValueChanged<Color>? onPalette;
  final VoidCallback? onDisplayable;
  final ValueNotifier<Offset>? orbit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final visual = ref.watch(lyricVisualProvider);
    final settings = ref.watch(lyricFxSettingsProvider);
    final fx = settings.forScene(visual);
    final motion = !MediaQuery.disableAnimationsOf(context);
    final economical = BetaGlassRendering.performanceOf(context);
    if (visual == LyricVisual.blueWhale ||
        visual == LyricVisual.iridescentPhoenix) {
      final playing =
          visible &&
          motion &&
          !preview &&
          ref.watch(
            playbackStateProvider.select(
              (state) => shouldAnimateVinyl(state.value),
            ),
          );
      final whale = visual == LyricVisual.blueWhale;
      return _NativeLyricAlbumBackdrop(
        track: track,
        fx: fx,
        background: whale ? lyricWhaleBackground : lyricPhoenixBackground,
        child: whale
            ? LyricWhaleStage(
                animate: playing,
                economical: economical,
                fx: fx,
                orbit: orbit,
                visible: visible,
                onDisplayable: onDisplayable,
              )
            : LyricPhoenixStage(
                animate: playing,
                economical: economical,
                fx: fx,
                orbit: orbit,
                visible: visible,
                onDisplayable: onDisplayable,
              ),
      );
    }
    final desktop = isWindowsDesktop;
    final backdrop = desktop
        ? ref.watch(desktopLyricBackdropProvider(visual))
        : null;
    final useOriginal = desktop || (!kIsWeb && Platform.isAndroid);
    // Windows may have no audio meter. Its scene still follows playback,
    // with zero frequency input until the meter returns actual samples.
    final sampleAudio = preview && !desktop;
    final desktopPlaying =
        desktop &&
        visible &&
        !sampleAudio &&
        ref.watch(
          playbackStateProvider.select(
            (state) => shouldAnimateVinyl(state.value),
          ),
        );
    final handler = useOriginal ? ref.read(audioHandlerProvider) : null;
    final skull = visual == LyricVisual.requiem
        ? ref.watch(lyricSkullCloudProvider).value
        : null;

    Widget motionLayer(
      ui.Image? artwork,
      MusicRhythmFrame rhythm,
      bool artworkPending,
    ) {
      final animate =
          visible &&
          motion &&
          (desktop ? desktopPlaying : !preview && rhythm.available);
      final fallback = desktop && visual.hasDesktopPreview
          ? Image.asset(
              desktopLyricPresetFrame(visual),
              fit: BoxFit.cover,
              excludeFromSemantics: true,
            )
          : visual == LyricVisual.none
          ? const SizedBox.expand()
          : _AnimatedVisual(
              visual: visual,
              artwork: artwork,
              rhythm: rhythm,
              economical: economical,
              orbit: orbit,
              skull: skull,
              fx: fx,
              preview: preview,
              animate: animate,
              onPalette: onPalette,
            );
      return useOriginal
          ? MineradioStage(
              visual: visual,
              artwork: artwork,
              preview: sampleAudio,
              smoothMediaChanges: retainArtworkOnChange,
              prepareWhileHidden: prepareWhileHidden,
              title: track.title,
              artist: track.artist,
              duration: track.duration,
              position: () => handler!.currentPosition,
              positionUpdates: desktop && visible && !preview
                  ? handler!.positionStream
                  : null,
              fx: fx,
              localBackdrop: backdrop,
              orbit: orbit,
              rhythm: rhythm,
              animate: animate,
              economical: economical || (!desktop && preview),
              visible: visible,
              artworkPending: artworkPending,
              onPalette: onPalette,
              onDisplayable: onDisplayable,
              fallback: fallback,
              startupBackdrop: startupBackdrop,
            )
          : fallback;
    }

    Widget scene(
      BuildContext context,
      ui.Image? artwork, [
      bool pending = false,
    ]) => sampleAudio
        ? motionLayer(
            artwork,
            const MusicRhythmFrame(
              level: .42,
              pulse: .26,
              available: false,
              bands: [
                .64,
                .51,
                .41,
                .3,
                .19,
                .32,
                .23,
                .35,
                .23,
                .19,
                .24,
                .29,
              ],
            ),
            pending,
          )
        : MusicRhythmSurface(
            enabled: visible && motion,
            respectChrome: false,
            builder: (context, rhythm) => motionLayer(artwork, rhythm, pending),
          );

    if (useOriginal) {
      // Keep the same WebView across preset changes, with one original
      // dispatcher and one GLSL program per full-screen lyric surface.
      return IgnorePointer(
        child: ExcludeFocus(
          // The WebView is a texture source. It must never steal focus from
          // the Windows player while it initializes behind the split view.
          excluding: desktop,
          child: ExcludeSemantics(
            child: desktop
                ? _DesktopStageArtwork(
                    track: track,
                    builder: (context, artwork, pending) => TickerMode(
                      enabled: visible,
                      child: scene(context, artwork, pending),
                    ),
                  )
                : TrackArtwork(
                    track: track,
                    decodeWidth: 224,
                    decodeHeight: 224,
                    decodedFrameBuilder: scene,
                  ),
          ),
        ),
      );
    }
    return IgnorePointer(
      child: ExcludeSemantics(
        child: ClipRect(
          child: AnimatedSwitcher(
            duration: motion
                ? const Duration(milliseconds: 180)
                : Duration.zero,
            switchInCurve: Curves.easeOut,
            transitionBuilder: (child, animation) => FadeTransition(
              key: ValueKey(child.key),
              opacity: animation,
              child: AnimatedBuilder(
                animation: animation,
                child: child,
                builder: (_, child) => TickerMode(
                  enabled: animation.status != AnimationStatus.reverse,
                  child: child!,
                ),
              ),
            ),
            layoutBuilder: (current, previous) =>
                Stack(fit: StackFit.expand, children: [...previous, ?current]),
            child: KeyedSubtree(
              key: ValueKey(visual),
              child: visual == LyricVisual.none
                  ? const SizedBox.expand()
                  : TrackArtwork(
                      track: track,
                      decodeWidth: 224,
                      decodeHeight: 224,
                      decodedFrameBuilder: scene,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Publish decoded covers to a separate scene. A missing or replaced artwork
/// widget can then resolve without remounting the native renderer beside it.
class _DesktopStageArtwork extends StatefulWidget {
  const _DesktopStageArtwork({required this.track, required this.builder});

  final Track track;
  final Widget Function(BuildContext, ui.Image?, bool pending) builder;

  @override
  State<_DesktopStageArtwork> createState() => _DesktopStageArtworkState();
}

class _DesktopStageArtworkState extends State<_DesktopStageArtwork> {
  ui.Image? _sourceFrame, _pendingFrame, _frame;
  bool _frameQueued = false;
  bool _waiting = false;
  Timer? _artworkDeadline;

  @override
  void initState() {
    super.initState();
    _awaitArtwork();
  }

  @override
  void didUpdateWidget(covariant _DesktopStageArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.track.id != widget.track.id ||
        oldWidget.track.coverAsset != widget.track.coverAsset) {
      _sourceFrame = null;
      _pendingFrame?.dispose();
      _pendingFrame = null;
      _awaitArtwork();
    }
  }

  void _awaitArtwork() {
    _artworkDeadline?.cancel();
    _waiting =
        widget.track.coverAsset.isNotEmpty ||
        widget.track.coverAlternatives.isNotEmpty;
    if (_waiting) {
      _artworkDeadline = Timer(const Duration(milliseconds: 1600), () {
        if (!mounted || !_waiting) return;
        final previous = _frame;
        setState(() {
          _frame = null;
          _waiting = false;
        });
        previous?.dispose();
      });
    }
  }

  Widget _captureFrame(BuildContext context, ui.Image? image) {
    if (image != null && !identical(_sourceFrame, image)) {
      _sourceFrame = image;
      _pendingFrame?.dispose();
      // The decoder owns the original and may release it on the next build.
      _pendingFrame = image.clone();
      if (!_frameQueued) {
        _frameQueued = true;
        WidgetsBinding.instance.addPostFrameCallback(_publishFrame);
      }
    }
    return const SizedBox.expand();
  }

  void _publishFrame(Duration _) {
    if (!mounted) return;
    _frameQueued = false;
    if (_pendingFrame == null) return;
    _artworkDeadline?.cancel();
    final previous = _frame;
    setState(() {
      _waiting = false;
      _frame = _pendingFrame;
      _pendingFrame = null;
    });
    // Keep the previous frame valid until the new scene has painted once.
    if (previous != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => previous.dispose());
    }
  }

  @override
  void dispose() {
    _artworkDeadline?.cancel();
    _pendingFrame?.dispose();
    _frame?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      TrackArtwork(
        track: widget.track,
        decodeWidth: 224,
        decodeHeight: 224,
        decodedFrameBuilder: _captureFrame,
      ),
      widget.builder(context, _waiting ? null : _frame, _waiting),
    ],
  );
}

class _AnimatedVisual extends StatefulWidget {
  const _AnimatedVisual({
    required this.visual,
    required this.artwork,
    required this.rhythm,
    required this.economical,
    required this.orbit,
    required this.skull,
    required this.fx,
    required this.preview,
    required this.animate,
    this.onPalette,
  });

  final LyricVisual visual;
  final MusicRhythmFrame rhythm;
  final bool economical;
  final ValueNotifier<Offset>? orbit;
  final LyricSkullCloud? skull;
  final LyricFxValues fx;
  final bool preview;
  final bool animate;
  final ValueChanged<Color>? onPalette;
  final ui.Image? artwork;

  @override
  State<_AnimatedVisual> createState() => _AnimatedVisualState();
}

class _AnimatedVisualState extends State<_AnimatedVisual>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _clock = ValueNotifier<double>(widget.preview ? 1.7 : 0);
  Uint8List? _coverPixels;
  Color? _coverTint;

  Color? _sampleInk(Uint8List pixels) {
    var total = 0.0, red = 0.0, green = 0.0, blue = 0.0;
    // Spread samples across the cover and avoid black borders and flat white
    // skips. A measured palette is cheaper than a second image decode.
    for (var i = 12; i + 3 < pixels.length; i += 4 * 29) {
      final r = pixels[i] / 255,
          g = pixels[i + 1] / 255,
          b = pixels[i + 2] / 255;
      final light = r * .213 + g * .715 + b * .072;
      if (light < .14 || light > .88 || pixels[i + 3] < 140) continue;
      final chroma = math.max(r, math.max(g, b)) - math.min(r, math.min(g, b));
      final weight = .12 + chroma * chroma;
      red += r * weight;
      green += g * weight;
      blue += b * weight;
      total += weight;
    }
    if (total <= 0) return null;
    return Color.from(
      red: red / total,
      green: green / total,
      blue: blue / total,
      alpha: 1,
    );
  }

  ui.Image? _requested;
  int _imageGeneration = 0;

  void _loadCoverSamples() {
    final image = widget.artwork;
    if (image == null) {
      _imageGeneration++;
      _coverPixels = null;
      _coverTint = null;
      _requested = null;
      return;
    }
    if (identical(image, _requested)) return;
    _requested = image;
    _coverPixels = null;
    _coverTint = null;
    final generation = ++_imageGeneration;
    final copy = image.clone();
    copy
        .toByteData()
        .then((data) {
          if (mounted && generation == _imageGeneration && data != null) {
            final pixels = data.buffer.asUint8List(
              data.offsetInBytes,
              data.lengthInBytes,
            );
            final accent = _sampleInk(pixels);
            setState(() {
              _coverPixels = pixels;
              _coverTint = accent;
            });
            if (accent != null) widget.onPalette?.call(accent);
          }
        })
        .catchError((Object _) {})
        .whenComplete(copy.dispose);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadCoverSamples();
  }

  final _resources = LyricVisualResources();
  late final _ticker = createTicker(_advance);
  Duration _paintedAt = Duration.zero;
  double _start = 0;

  void _advance(Duration elapsed) {
    // Limit the painter to about 30fps in performance mode while integrating
    // monotonic time. Pauses and overlays retain the last animation position.
    if (widget.economical &&
        elapsed - _paintedAt < const Duration(milliseconds: 31)) {
      return;
    }
    _paintedAt = elapsed;
    _clock.value =
        _start + elapsed.inMicroseconds / Duration.microsecondsPerSecond;
  }

  void _sync() {
    final active =
        widget.animate &&
        appWindowCanAnimate(WidgetsBinding.instance.lifecycleState) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        TickerMode.valuesOf(context).enabled;
    if (active && !_ticker.isActive) {
      _start = _clock.value;
      _paintedAt = Duration.zero;
      _ticker.start();
    } else if (!active && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _AnimatedVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadCoverSamples();
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: CustomPaint(
      painter: LyricVisualPainter(
        visual: widget.visual,
        artwork: widget.artwork,
        rhythm: widget.rhythm,
        economical: widget.economical,
        clock: _clock,
        orbit: widget.orbit,
        skull: widget.skull,
        coverPixels: widget.fx.coverRelief > 0 ? _coverPixels : null,
        coverTint: _coverTint,
        fx: widget.fx,
        resources: _resources,
        intensity: .94,
      ),
      willChange: widget.animate,
      child: const SizedBox.expand(),
    ),
  );
}

/// Reuse the decoded album cover for native particle scenes. The crop is in
/// cover space, so the offsets remain meaningful when the window rotates.
class _NativeLyricAlbumBackdrop extends StatelessWidget {
  const _NativeLyricAlbumBackdrop({
    required this.track,
    required this.fx,
    required this.background,
    required this.child,
  });

  final Track track;
  final LyricFxValues fx;
  final Color background;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!fx.on(LyricFx.albumBackground)) return child;

    final alignment = Alignment(
      fx[LyricFx.albumX] / 50 - 1,
      fx[LyricFx.albumY] / 50 - 1,
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        ColoredBox(color: background),
        ClipRect(
          child: TrackArtwork(
            track: track,
            decodeWidth: 560,
            decodeHeight: 560,
            retryOnNetworkError: false,
            decodedFrameBuilder: (_, image) => image == null
                ? const SizedBox.expand()
                : Transform.scale(
                    scale: fx[LyricFx.albumZoom],
                    alignment: alignment,
                    child: RawImage(
                      image: image,
                      fit: BoxFit.cover,
                      alignment: alignment,
                      color: background.withValues(alpha: .72),
                      colorBlendMode: BlendMode.srcOver,
                    ),
                  ),
          ),
        ),
        child,
      ],
    );
  }
}
