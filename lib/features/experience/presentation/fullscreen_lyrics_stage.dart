import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;

import '../../../core/audio/playback_providers.dart';
import '../../lyrics/visuals/lyric_stage_content.dart';
import '../../lyrics/visuals/lyric_stage_options.dart';
import '../../themes/glass_interaction.dart';
import '../../themes/glass_rendering_mode.dart';
import 'player_album_backdrop.dart';
import 'player_glass_button.dart';
import 'player_more_menu.dart';
import 'player_orientation_transition.dart';

const _fullscreenMotion = Duration(milliseconds: 240);
const fullscreenRotationTimeout = Duration(seconds: 3);
const fullscreenLandscapeOrientations = [
  DeviceOrientation.landscapeLeft,
  DeviceOrientation.landscapeRight,
];

/// Keep the standalone lyrics entry on the same cover until landscape arrives.
Future<void> openFullscreenLyricsRoute(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final duration = PlayerMotionPolicy.durationOf(context, _fullscreenMotion);
  final rotate = MediaQuery.orientationOf(context) == Orientation.portrait;
  final route = PageRouteBuilder<void>(
    fullscreenDialog: true,
    // Android can capture the outgoing window before a Flutter slide finishes.
    // Show the entire cover first when this entry needs a window rotation.
    transitionDuration: rotate ? Duration.zero : duration,
    reverseTransitionDuration: duration,
    pageBuilder: (_, _, _) => Scaffold(
      body: FullscreenLyricsStage(
        onExit: () => navigator.pop(),
        requireLandscape: true,
      ),
    ),
    transitionsBuilder: (_, animation, _, child) => GlassTransitionActivity(
      animation: animation,
      child: _lyricsMotion(_lyricsReveal(animation), child),
    ),
  );
  final closed = navigator.push(route);
  var requestedRotation = false;
  try {
    if (rotate) {
      await waitForPlayerTransitionFrames();
      if (route.isCurrent) {
        requestedRotation = true;
        await _preferOrientation(fullscreenLandscapeOrientations);
      }
    }
    await closed;
    if (requestedRotation) await route.completed;
  } finally {
    if (requestedRotation) await _preferOrientation(const []);
  }
}

Future<void> _preferOrientation(List<DeviceOrientation> preferences) async {
  try {
    await SystemChrome.setPreferredOrientations(preferences);
  } on PlatformException {
    // Managed windows can reject orientation changes.
  } on MissingPluginException {
    // Host previews still display the fullscreen stage.
  }
}

Animation<double> _lyricsReveal(Animation<double> animation) =>
    animation.drive(CurveTween(curve: Curves.easeOutCubic));

Widget _lyricsMotion(Animation<double> progress, Widget child) {
  // Move the opaque stage as one scene. Fractional opacity would rasterize
  // the entire lyrics surface and its live glass into an offscreen texture.
  return ClipRect(
    child: SlideTransition(
      position: progress.drive(
        Tween(begin: const Offset(0, 1), end: Offset.zero),
      ),
      child: child,
    ),
  );
}

/// Expand lyrics within the player while retaining cover, queue and transport.
/// A portrait entry shows the full cover before Android rotates the window.
class FullscreenLyricsTransition extends StatefulWidget {
  const FullscreenLyricsTransition({
    required this.visible,
    required this.enteringFromPortrait,
    required this.returningToPortrait,
    required this.onExit,
    required this.onExitTo,
    required this.child,
    super.key,
  });
  final bool visible;
  final bool enteringFromPortrait;
  final bool returningToPortrait;
  final VoidCallback onExit;
  final ValueChanged<Orientation> onExitTo;
  final Widget child;

  @override
  State<FullscreenLyricsTransition> createState() =>
      _FullscreenLyricsTransitionState();
}

class _FullscreenLyricsTransitionState extends State<FullscreenLyricsTransition>
    with SingleTickerProviderStateMixin {
  late final _transition = AnimationController(
    vsync: this,
    value: widget.visible ? 1 : 0,
  )..addStatusListener(_updateEndpoint);
  late final _reveal = _lyricsReveal(_transition);
  late final _uncoveredPlayer = _UncoveredPlayerClip(_reveal);
  late bool _coverOnly = widget.returningToPortrait;

  void _updateEndpoint(AnimationStatus status) {
    if (status == AnimationStatus.completed ||
        status == AnimationStatus.dismissed) {
      setState(() {});
    }
  }

  @override
  void didUpdateWidget(covariant FullscreenLyricsTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Keep the same covered scene through the dismiss animation.
    if (widget.visible) _coverOnly = widget.returningToPortrait;
    if (oldWidget.visible == widget.visible) return;
    final duration = PlayerMotionPolicy.durationOf(context, _fullscreenMotion);
    _transition.duration = duration;
    if (duration == Duration.zero ||
        (widget.visible && widget.enteringFromPortrait)) {
      // The rotation request follows this paint. A partial slide here can
      // leave the system holding a frame with both scenes visible.
      _transition.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      _transition.forward(from: _transition.value == 0 ? .04 : null);
    } else {
      _transition.reverse(from: _transition.value == 1 ? .96 : null);
    }
  }

  @override
  void dispose() {
    _transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // SlideTransition owns the animation ticks. Only the endpoints change
    // which scene is mounted, so intermediate frames retain the lyric tree.
    final rotatingFromPlayer =
        widget.visible &&
        widget.enteringFromPortrait &&
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final covered =
        widget.visible && _transition.isCompleted && !rotatingFromPlayer;
    return Stack(
      fit: StackFit.expand,
      children: [
        Offstage(
          offstage: covered,
          child: TickerMode(
            enabled: !covered,
            child: IgnorePointer(
              ignoring: widget.visible,
              child: ExcludeSemantics(
                excluding: widget.visible,
                child: ClipRect(
                  clipBehavior:
                      !rotatingFromPlayer &&
                          (widget.visible || !_transition.isDismissed)
                      ? Clip.hardEdge
                      : Clip.none,
                  clipper: _uncoveredPlayer,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
        if (widget.visible || !_transition.isDismissed)
          IgnorePointer(
            ignoring: !widget.visible,
            child: ExcludeSemantics(
              excluding: !widget.visible,
              child: _lyricsMotion(
                _reveal,
                FullscreenLyricsStage(
                  onExit: widget.onExit,
                  animation: _transition,
                  requireLandscape: true,
                  coverOnly: _coverOnly,
                  showPlayerDuringRotation: rotatingFromPlayer,
                  onExitTo: widget.onExitTo,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// The lyric scene covers the lower part of the player as it slides in.
/// Clipping the hidden player pixels keeps their blur out of the frame.
class _UncoveredPlayerClip extends CustomClipper<Rect> {
  _UncoveredPlayerClip(this.reveal) : super(reclip: reveal);

  final Animation<double> reveal;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width, size.height * (1 - reveal.value));

  @override
  bool shouldReclip(covariant _UncoveredPlayerClip oldClipper) =>
      oldClipper.reveal != reveal;
}

/// A 3D presentation of the player's adjusted timeline. The existing playback
/// service keeps ownership of timing and audio while the stage owns gestures.
class FullscreenLyricsStage extends ConsumerStatefulWidget {
  const FullscreenLyricsStage({
    required this.onExit,
    this.onExitTo,
    this.animation,
    this.requireLandscape = false,
    this.coverOnly = false,
    this.showPlayerDuringRotation = false,
    super.key,
  });
  final VoidCallback onExit;
  final ValueChanged<Orientation>? onExitTo;
  final Animation<double>? animation;
  final bool requireLandscape, coverOnly, showPlayerDuringRotation;

  @override
  ConsumerState<FullscreenLyricsStage> createState() =>
      _FullscreenLyricsStageState();
}

class _FullscreenLyricsStageState extends ConsumerState<FullscreenLyricsStage> {
  Animation<double>? _motion;
  ModalRoute<dynamic>? _route;
  Timer? _rotationDeadline;
  bool _initialFrameDrawn = false;
  bool _lyricsFrameDrawn = false;
  bool _revealQueued = false;
  int _rotationRevision = 0;
  bool _rotationDelayed = false;

  bool get _waitingForLandscape =>
      widget.requireLandscape &&
      MediaQuery.orientationOf(context) != Orientation.landscape;

  bool get _showLyrics =>
      _initialFrameDrawn && !_waitingForLandscape && !widget.coverOnly;

  // Hero measurement can mark the route completed before its visible entrance.
  bool get _entranceComplete =>
      _route?.offstage != true &&
      (_motion?.status == null || _motion!.isCompleted);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _initialFrameDrawn = true);
    });
  }

  void _attachAnimation() {
    _route = widget.animation == null ? ModalRoute.of(context) : null;
    final animation = widget.animation ?? _route?.animation;
    if (animation == _motion) return;
    _motion?.removeStatusListener(_status);
    _motion = animation;
    animation?.addStatusListener(_status);
  }

  void _updateRotationState() {
    final waiting = _waitingForLandscape;
    if (waiting || widget.coverOnly) {
      _lyricsFrameDrawn = false;
      _revealQueued = false;
      _rotationRevision++;
    }
    if (waiting && !widget.coverOnly) {
      _rotationDeadline ??= Timer(fullscreenRotationTimeout, () {
        if (mounted) setState(() => _rotationDelayed = true);
      });
    } else {
      _rotationDeadline?.cancel();
      _rotationDeadline = null;
      _rotationDelayed = false;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attachAnimation();
    _updateRotationState();
  }

  @override
  void didUpdateWidget(covariant FullscreenLyricsStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    _attachAnimation();
    _updateRotationState();
  }

  void _status(AnimationStatus status) => setState(() {});

  @override
  void dispose() {
    _rotationDeadline?.cancel();
    _motion?.removeStatusListener(_status);
    super.dispose();
  }

  void _selectMenu(String action) {
    switch (action) {
      case 'lyric-visuals':
        showLyricVisualOptions(context, ref);
      case 'return-portrait':
        widget.onExitTo?.call(Orientation.portrait);
      case 'return-landscape':
        widget.onExitTo?.call(Orientation.landscape);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showLyrics = _showLyrics;
    if (showLyrics && !_lyricsFrameDrawn && !_revealQueued) {
      _revealQueued = true;
      final revision = _rotationRevision;
      // Paint a stable landscape frame before fading the cover. Animating the
      // cover alone avoids re-rasterizing the live lyric and WebView textures.
      unawaited(
        waitForPlayerTransitionFrames().then((_) {
          if (!mounted || revision != _rotationRevision) return;
          setState(() {
            _revealQueued = false;
            _lyricsFrameDrawn = _showLyrics;
          });
        }),
      );
    }
    final showVisuals = showLyrics && _entranceComplete;
    final revealed = showLyrics && _lyricsFrameDrawn;
    final track = ref.watch(currentTrackProvider);
    final cover = RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Color(0xff101620)),
          PlayerAlbumBackdrop(track: track),
        ],
      ),
    );
    final content = Stack(
      key: const ValueKey('fullscreen-lyric-stage'),
      fit: StackFit.expand,
      children: [
        if (!widget.showPlayerDuringRotation) const LyricStageBackdrop(),
        if (showLyrics)
          LyricStageContent(
            showVisuals: showVisuals,
            animateVisuals: showVisuals,
            useStageBackdrop: true,
          ),
        if (!widget.showPlayerDuringRotation)
          IgnorePointer(
            child: AnimatedOpacity(
              opacity: revealed ? 0 : 1,
              duration: showLyrics
                  ? PlayerMotionPolicy.durationOf(context, _fullscreenMotion)
                  : Duration.zero,
              curve: Curves.easeOutCubic,
              child: cover,
            ),
          ),
        if (_rotationDelayed)
          const Center(
            child: Text('当前窗口无法切换横屏', style: TextStyle(color: Colors.white)),
          ),
        if (!widget.showPlayerDuringRotation || _rotationDelayed)
          SafeArea(
            minimum: const EdgeInsets.fromLTRB(12, 6, 12, 0),
            child: Align(
              alignment: AlignmentDirectional.topEnd,
              child: showLyrics
                  ? _stageControls()
                  : IconButton(
                      icon: const Icon(Icons.fullscreen_exit_rounded),
                      color: Colors.white,
                      tooltip: '退出全屏歌词',
                      onPressed: widget.onExit,
                    ),
            ),
          ),
      ],
    );
    final motion = _motion;
    return widget.animation != null && motion != null
        ? GlassTransitionActivity(animation: motion, child: content)
        : content;
  }

  Widget _stageControls() => easy.LiquidGlassBatch(
    blurMethod: easy.LiquidGlassBlurMethod.shader,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        PlayerMoreMenu(
          key: const ValueKey('fullscreen-lyric-menu'),
          foreground: Colors.white,
          shareBackdrop: true,
          groups: [
            const [
              PlayerMenuAction(
                'lyric-visuals',
                '歌词特效',
                Icons.auto_awesome_outlined,
              ),
            ],
            if (widget.onExitTo != null)
              const [
                PlayerMenuAction(
                  'return-portrait',
                  '返回竖屏播放器',
                  Icons.stay_current_portrait_rounded,
                ),
                PlayerMenuAction(
                  'return-landscape',
                  '返回横屏播放器',
                  Icons.stay_current_landscape_rounded,
                ),
              ],
          ],
          dismissImmediatelyOnSelection: (action) => action != 'lyric-visuals',
          onSelected: _selectMenu,
        ),
        PlayerGlassButton(
          icon: Icons.fullscreen_exit_rounded,
          label: '退出全屏歌词',
          foreground: Colors.white,
          onPressed: widget.onExit,
          shareBackdrop: true,
        ),
      ],
    ),
  );
}
