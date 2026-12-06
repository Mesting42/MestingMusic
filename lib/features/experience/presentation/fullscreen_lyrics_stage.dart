import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../app/windows/desktop_glass.dart';
import '../../../app/windows/desktop_window_chrome.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;

import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/desktop_back_shortcuts.dart';
import '../../lyrics/visuals/lyric_stage_content.dart';
import '../../lyrics/visuals/lyric_stage_options.dart';
import '../../themes/glass_interaction.dart';
import '../../themes/glass_rendering_mode.dart';
import 'player_glass_button.dart';
import 'player_more_menu.dart';
import 'player_orientation_transition.dart';

/// Marks the desktop lyrics route for the shared window caption.
const desktopFullscreenLyricsRouteName = 'desktop-fullscreen-lyrics';

const _fullscreenMotion = Duration(milliseconds: 240);
const _desktopStageMotion = Duration(milliseconds: 280);
const _desktopStageExit = Duration(milliseconds: 195);
const fullscreenRotationTimeout = Duration(seconds: 3);
const fullscreenLandscapeOrientations = [
  DeviceOrientation.landscapeLeft,
  DeviceOrientation.landscapeRight,
];

/// Keep the standalone lyrics entry on the same cover until landscape arrives.
Future<void> openFullscreenLyricsRoute(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final desktop = isWindowsDesktop;
  final duration = PlayerMotionPolicy.durationOf(
    context,
    desktop ? _desktopStageMotion : _fullscreenMotion,
  );
  final rotate =
      !desktop && MediaQuery.orientationOf(context) == Orientation.portrait;
  final route = PageRouteBuilder<void>(
    settings: desktop
        ? const RouteSettings(name: desktopFullscreenLyricsRouteName)
        : null,
    fullscreenDialog: true,
    opaque: !desktop,
    // Keep the underlying player paintable until the desktop stage is ready.
    // Android can capture the outgoing window before a Flutter slide finishes.
    // Show the entire cover first when this entry needs a window rotation.
    transitionDuration: rotate ? Duration.zero : duration,
    reverseTransitionDuration: desktop
        ? PlayerMotionPolicy.durationOf(context, _desktopStageExit)
        : duration,
    pageBuilder: (_, animation, _) => Scaffold(
      backgroundColor: desktop ? Colors.transparent : null,
      body: desktop
          ? DesktopBackShortcuts(
              onBack: () => navigator.maybePop(),
              onEscape: () => navigator.maybePop(),
              child: FullscreenLyricsStage(
                desktopEntry: _lyricsReveal(animation),
                waitForDesktopFrame: true,
                onExit: () => navigator.pop(),
              ),
            )
          : FullscreenLyricsStage(
              onExit: () => navigator.pop(),
              requireLandscape: true,
            ),
    ),
    transitionsBuilder: (_, animation, _, child) => desktop
        ? child
        : GlassTransitionActivity(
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
    this.onExitTo,
    required this.child,
    super.key,
  });
  final bool visible;
  final bool enteringFromPortrait;
  final bool returningToPortrait;
  final VoidCallback onExit;
  final ValueChanged<Orientation>? onExitTo;
  final Widget child;

  @override
  State<FullscreenLyricsTransition> createState() =>
      _FullscreenLyricsTransitionState();
}

class _FullscreenLyricsTransitionState extends State<FullscreenLyricsTransition>
    with SingleTickerProviderStateMixin {
  late final _transition = AnimationController(
    vsync: this,
    value: widget.visible && !isWindowsDesktop ? 1 : 0,
    duration: _desktopStageMotion,
    reverseDuration: _desktopStageExit,
  )..addStatusListener(_updateEndpoint);
  late final _reveal = _lyricsReveal(_transition);
  late final _uncoveredPlayer = _UncoveredPlayerClip(_reveal);
  late bool _coverOnly = widget.returningToPortrait;
  bool _stageDisplayable = false;

  void _onStageDisplayable() {
    if (!mounted || !widget.visible || _stageDisplayable) return;
    setState(() => _stageDisplayable = true);
    _transition.duration = PlayerMotionPolicy.durationOf(
      context,
      _desktopStageMotion,
    );
    _transition.forward();
  }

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
    final duration = PlayerMotionPolicy.durationOf(
      context,
      isWindowsDesktop ? _desktopStageMotion : _fullscreenMotion,
    );
    _transition.duration = duration;
    if (isWindowsDesktop) {
      _transition.reverseDuration = PlayerMotionPolicy.durationOf(
        context,
        _desktopStageExit,
      );
      if (widget.visible && _transition.isDismissed) {
        // Ask the retained renderer to confirm the preset and cover again.
        // Its first presentation can only start once that revision is ready.
        _stageDisplayable = false;
        return;
      }
    }
    if (duration == Duration.zero ||
        (widget.visible && widget.enteringFromPortrait)) {
      // The rotation request follows this paint. A partial slide here can
      // leave the system holding a frame with both scenes visible.
      _transition.value = widget.visible ? 1 : 0;
    } else if (widget.visible) {
      // Retain the outgoing player until the configured stage has painted.
      _transition.forward(
        from: !isWindowsDesktop && _transition.value == 0 ? .04 : null,
      );
    } else {
      _transition.reverse(
        from: !isWindowsDesktop && _transition.value == 1 ? .96 : null,
      );
    }
  }

  @override
  void dispose() {
    _transition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final covered = widget.visible && _transition.isCompleted;
    final desktop = isWindowsDesktop;
    final showing = widget.visible || !_transition.isDismissed;
    final stage = FullscreenLyricsStage(
      onExit: widget.onExit,
      animation: desktop ? null : _transition,
      desktopEntry: desktop ? _reveal : null,
      desktopActive: showing,
      requireLandscape: !desktop,
      coverOnly: _coverOnly,
      onExitTo: widget.onExitTo,
      onDisplayable: desktop ? _onStageDisplayable : null,
    );
    if (desktop) {
      final takesFocus = widget.visible && _stageDisplayable;
      // Keep the exiting player opaque until a rendered stage can be
      // composited over it. Lyrics and the visualization enter as one surface.
      return Stack(
        fit: StackFit.expand,
        children: [
          Offstage(
            offstage: covered,
            child: TickerMode(
              enabled: !covered,
              child: IgnorePointer(
                ignoring: takesFocus,
                child: ExcludeFocus(
                  excluding: takesFocus,
                  child: ExcludeSemantics(
                    excluding: takesFocus,
                    child: widget.child,
                  ),
                ),
              ),
            ),
          ),
          Offstage(
            offstage: !showing,
            child: IgnorePointer(
              ignoring: !takesFocus,
              child: ExcludeFocus(
                excluding: !takesFocus,
                child: ExcludeSemantics(
                  excluding: !takesFocus,
                  child: FadeTransition(
                    key: const ValueKey('desktop-stage-player-dissolve'),
                    opacity: _reveal,
                    // Retain the ready stage through the reverse transition.
                    // A slight zoom from above 1 keeps its matte over the window.
                    child: ScaleTransition(
                      scale: _reveal.drive(Tween<double>(begin: 1.025, end: 1)),
                      child: RepaintBoundary(child: stage),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }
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
                  clipBehavior: widget.visible || !_transition.isDismissed
                      ? Clip.hardEdge
                      : Clip.none,
                  clipper: _uncoveredPlayer,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
        if (showing)
          IgnorePointer(
            ignoring: !widget.visible,
            child: ExcludeSemantics(
              excluding: !widget.visible,
              child: _lyricsMotion(_reveal, stage),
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
    this.onDisplayable,
    this.animation,
    this.desktopEntry,
    this.desktopActive = true,
    this.waitForDesktopFrame = false,
    this.requireLandscape = false,
    this.coverOnly = false,
    super.key,
  });
  final VoidCallback onExit;
  final ValueChanged<Orientation>? onExitTo;
  final Animation<double>? animation;
  final Animation<double>? desktopEntry;
  final VoidCallback? onDisplayable;
  final bool requireLandscape, coverOnly, desktopActive, waitForDesktopFrame;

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
  bool _rotationDelayed = false;
  bool _desktopFrameReady = false;

  void _presentDesktopFrame() {
    if (!mounted) return;
    if (widget.waitForDesktopFrame && !_desktopFrameReady) {
      setState(() => _desktopFrameReady = true);
    }
    widget.onDisplayable?.call();
  }

  bool get _waitingForLandscape =>
      !isWindowsDesktop &&
      widget.requireLandscape &&
      MediaQuery.orientationOf(context) != Orientation.landscape;

  bool get _showLyrics =>
      (isWindowsDesktop || _initialFrameDrawn) &&
      !_waitingForLandscape &&
      !widget.coverOnly;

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
    final animation =
        widget.desktopEntry ?? widget.animation ?? _route?.animation;
    if (animation == _motion) return;
    _motion?.removeStatusListener(_status);
    _motion = animation;
    animation?.addStatusListener(_status);
  }

  void _updateRotationState() {
    final waiting = _waitingForLandscape;
    if (waiting || widget.coverOnly) _lyricsFrameDrawn = false;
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
    final desktopEntry = widget.desktopEntry;
    final desktop = isWindowsDesktop;
    final showLyrics = _showLyrics && (!desktop || widget.desktopActive);
    if (!desktop && showLyrics && !_lyricsFrameDrawn) {
      // Let the resized window draw its lyrics before starting the renderer,
      // including when portrait entry bypassed the slide animation.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _showLyrics) {
          setState(() => _lyricsFrameDrawn = true);
        }
      });
    }
    final showVisuals = desktop || (_lyricsFrameDrawn && _entranceComplete);
    // The cover is the first painted frame and stays below the lyric scene
    // through the resize and until the visualization has a frame to present.
    final content = Stack(
      key: const ValueKey('fullscreen-lyric-stage'),
      fit: StackFit.expand,
      children: [
        if (!desktop || showLyrics) const LyricStageBackdrop(),
        if (desktop || showLyrics)
          LyricStageContent(
            key: const ValueKey('fullscreen-stage-content'),
            showVisuals: showVisuals,
            animateVisuals: showVisuals && showLyrics,
            showTimedLyrics: showLyrics,
            useStageBackdrop: !desktop,
            desktopEntry: desktopEntry,
            onDisplayable: desktop ? _presentDesktopFrame : null,
          ),
        if (_rotationDelayed)
          const Center(
            child: Text('当前窗口无法切换横屏', style: TextStyle(color: Colors.white)),
          ),
        if (desktop && showLyrics)
          FadeTransition(
            opacity: desktopEntry ?? kAlwaysCompleteAnimation,
            child: SafeArea(
              minimum: EdgeInsets.fromLTRB(
                DesktopWindowChrome.usesWindowsButtons(context) ? 20 : 94,
                14,
                20 + DesktopWindowChrome.toolbarTrailingInsetOf(context),
                0,
              ),
              child: Align(
                alignment: Alignment.topCenter,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DesktopGlass(
                      edgeHighlight: true,
                      child: TextButton.icon(
                        onPressed: widget.onExit,
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 42),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        icon: const Icon(Icons.arrow_back_rounded, size: 18),
                        label: const Text('返回播放器'),
                      ),
                    ),
                    const Spacer(),
                    if (showLyrics) ...[
                      const _DesktopStagePlayback(),
                      const SizedBox(width: 8),
                      PlayerGlassButton(
                        icon: Icons.auto_awesome_outlined,
                        label: '歌词特效',
                        foreground: Colors.white,
                        onPressed: () => _selectMenu('lyric-visuals'),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else if (!desktop)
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
    if (desktop && widget.waitForDesktopFrame) {
      return IgnorePointer(
        ignoring: !_desktopFrameReady,
        child: ExcludeSemantics(
          excluding: !_desktopFrameReady,
          child: AnimatedOpacity(
            duration: PlayerMotionPolicy.durationOf(
              context,
              _desktopStageMotion,
            ),
            opacity: _desktopFrameReady ? 1 : 0,
            curve: Curves.easeOutCubic,
            child: FadeTransition(
              opacity: desktopEntry ?? kAlwaysCompleteAnimation,
              child: content,
            ),
          ),
        ),
      );
    }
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

class _DesktopStagePlayback extends ConsumerWidget {
  const _DesktopStagePlayback();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasTrack = ref.watch(
      currentMediaItemProvider.select((state) => state.value != null),
    );
    if (!hasTrack) return const SizedBox.shrink();
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing == true),
    );
    final handler = ref.read(audioHandlerProvider);
    return PlayerGlassButton(
      icon: playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
      label: playing ? '暂停' : '播放',
      foreground: Colors.white,
      onPressed: playing ? handler.pause : handler.play,
    );
  }
}
