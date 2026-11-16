import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'dart:math' as math;
import 'dart:async';
import 'package:flutter/rendering.dart';
import 'beta_popover_anchor.dart';
import 'package:flutter/material.dart';
import 'beta_glass_rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../../features/experience/presentation/beta_bottom_bar.dart';
import '../../core/haptics/app_haptics.dart';

const betaMenuOpenDuration = Duration(milliseconds: 400);
const betaMenuCloseDuration = Duration(milliseconds: 240);
const double betaMenuAnchorGap = 8;
const double _menuSeparationProgress = .72;

/// Form selectors can reserve room below their trigger before opening.
enum BetaMenuPlacement { automatic, below }

/// A morph can take the place of a small trigger. A persistent accessory
/// instead launches its own menu from the edge while keeping its content live.
enum BetaMenuAnchorBehavior { replace, keepVisible }

/// Motion is selected by the surface that owns the menu. Text editing keeps its
/// established timings and geometry; the player's tall menu needs a quicker
/// reveal and a dismissal that begins moving immediately instead of reversing
/// an ease-out curve from its nearly motionless end.
class BetaMenuMotion {
  const BetaMenuMotion({
    this.openDuration = betaMenuOpenDuration,
    this.closeDuration = betaMenuCloseDuration,
    this.progressCurve = Curves.linear,
    this.reverseProgressCurve = Curves.linear,
    this.geometryCurve = Curves.easeOutCubic,
    this.foregroundCurve = const Interval(.22, .76, curve: Curves.easeOutCubic),
    this.separationProgress = _menuSeparationProgress,
  });

  static const standard = BetaMenuMotion();
  static const player = BetaMenuMotion(
    openDuration: Duration(milliseconds: 320),
    closeDuration: Duration(milliseconds: 220),
    progressCurve: Curves.easeOutCubic,
    reverseProgressCurve: Curves.easeInCubic,
    geometryCurve: Curves.linear,
    foregroundCurve: Interval(.12, .72, curve: Curves.easeOutCubic),
    separationProgress: .90,
  );

  final Duration openDuration, closeDuration;
  final Curve progressCurve,
      reverseProgressCurve,
      geometryCurve,
      foregroundCurve;
  final double separationProgress;
}

/// The pill's optical material, shared by playback and editing menus.
/// Foreground choices need a stronger tint than the navigation pill so text
/// from the covered page stays visually separate from the available actions.
class BetaGlassMenuSurface extends StatelessWidget {
  const BetaGlassMenuSurface({
    required this.child,
    this.radius = 24,
    this.visibility = 1,
    this.grouped = false,
    this.matchesPlayerTrigger = false,
    super.key,
  });
  final Widget child;
  final double radius;
  final double visibility;
  final bool grouped, matchesPlayerTrigger;

  /// The stationary player buttons and the morph use the same tint at the
  /// moment the route borrows or returns the trigger.
  static Color tint(Brightness brightness, {required bool lite}) =>
      brightness == Brightness.dark
      ? Color(lite ? 0xF5252528 : 0xDB252528)
      : Color(lite ? 0xF5F7F7FA : 0xD9F7F7FA);

  @override
  Widget build(BuildContext context) {
    final settings = BetaGlassRendering.tune(
      context,
      betaMusicPillGlass(context).copyWith(
        blur: 2.5,
        glassColor: tint(
          Theme.of(context).brightness,
          lite: BetaGlassRendering.performanceOf(context),
        ),
        visibility: visibility,
      ),
      minimumOpacity: matchesPlayerTrigger ? 0xF5 / 255 : .985,
    );
    return GlassContainer(
      key: const ValueKey('beta13-glass-menu-surface'),
      quality: BetaGlassRendering.chromeOf(context),
      useOwnLayer: !grouped,
      settings: settings,
      shape: LiquidRoundedRectangle(borderRadius: radius),
      clipBehavior: Clip.hardEdge,
      child: Material(type: MaterialType.transparency, child: child),
    );
  }
}

/// Shares the requested state and the actual spring completion. Closing does
/// not use a guessed route duration: the trigger is returned only after Easy's
/// last draining frame, including a dismissal during the opening spring.
class BetaMenuController extends ValueNotifier<bool> {
  BetaMenuController() : super(true);
  Completer<void>? _closed;
  Future<void> close() {
    final pending = _closed ??= Completer<void>();
    value = false;
    return pending.future;
  }

  void settledClosed() {
    if (!value && _closed?.isCompleted == false) _closed!.complete();
  }

  @override
  void dispose() {
    if (_closed?.isCompleted == false) _closed!.complete();
    super.dispose();
  }
}

/// Photos Library's one keyed control-to-menu fluid morph. Source and target
/// use their measured rectangles in one bounded field, not a maximum-height
/// phantom menu or an empty seed over a still-visible trigger.
class BetaLiquidMenu extends StatefulWidget {
  const BetaLiquidMenu({
    this.animation,
    this.controller,
    required this.layout,
    required this.child,
    this.sourceForeground,
    this.sourceTextStyle,
    this.sourceRadius = 24,
    this.onSourceReady,
    this.motion = BetaMenuMotion.standard,
    super.key,
  });
  final Animation<double>? animation;
  final BetaMenuController? controller;
  final BetaMenuLayout layout;
  final Widget child;
  final Widget? sourceForeground;
  final TextStyle? sourceTextStyle;
  final double sourceRadius;
  final VoidCallback? onSourceReady;
  final BetaMenuMotion motion;
  @override
  State<BetaLiquidMenu> createState() => _BetaLiquidMenuState();
}

class _BetaLiquidMenuState extends State<BetaLiquidMenu> {
  Size? _menuSize;
  bool _ready = false, _open = false, _everOpened = false;
  final _menuKey = GlobalKey();
  bool get _requested =>
      widget.controller?.value ??
      (widget.animation?.status != AnimationStatus.reverse &&
          widget.animation?.status != AnimationStatus.dismissed);

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_request);
    widget.animation?.addStatusListener(_status);
  }

  void _status(AnimationStatus _) => _request();
  void _request() {
    if (!mounted || !_ready) return;
    if (_requested != _open) {
      setState(() {
        _open = _requested;
        _everOpened |= _open;
      });
    }
    if (!_open && !_everOpened) widget.controller?.settledClosed();
  }

  void _measured(Size size) {
    if (!mounted || size == _menuSize) return;
    setState(() => _menuSize = size);
    if (!_ready) {
      // Measurement arrives after layout. Borrow the original lens before
      // the next paint so the closed morph never stacks on top of it.
      if (_requested) widget.onSourceReady?.call();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _ready) return;
        _ready = true;
        _request();
      });
    }
  }

  @override
  void didUpdateWidget(covariant BetaLiquidMenu old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.removeListener(_request);
      widget.controller?.addListener(_request);
    }
    if (old.animation != widget.animation) {
      old.animation?.removeStatusListener(_status);
      widget.animation?.addStatusListener(_status);
    }
    _request();
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_request);
    widget.animation?.removeStatusListener(_status);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final lite = BetaGlassRendering.performanceOf(context);
    if (reduced) {
      if (!_requested) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => widget.controller?.settledClosed(),
        );
      }
      return CustomSingleChildLayout(
        delegate: widget.layout,
        child: BetaGlassMenuSurface(
          matchesPlayerTrigger: widget.motion == BetaMenuMotion.player,
          child: widget.child,
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, bounds) {
        final limits = widget.layout.getConstraintsForChild(bounds);
        // The measuring render box itself follows the content into the morph.
        // It retains its first size report instead of measuring a second copy.
        Widget content() => _MenuMeasure(
          key: _menuKey,
          onSize: _measured,
          child: ConstrainedBox(
            constraints: limits,
            child: SizedBox(
              width: limits.maxWidth,
              child: Material(
                type: MaterialType.transparency,
                // Cache the stationary labels/icons while the surrounding lens
                // morphs. The boundary does not capture or freeze its backdrop.
                child: RepaintBoundary(child: widget.child),
              ),
            ),
          ),
        );
        final size = _menuSize;
        if (size == null) return Offstage(child: content());
        final target =
            widget.layout.getPositionForChild(bounds.biggest, size) & size;
        final source = widget.sourceForeground != null
            ? widget.layout.anchor
            : Rect.fromCenter(
                center: Offset(
                  widget.layout.anchor.center.dx,
                  widget.layout.above
                      ? widget.layout.anchor.top + 4
                      : widget.layout.anchor.bottom - 4,
                ),
                width: 1,
                height: 1,
              );
        final field = target.expandToInclude(source);
        final localTarget = target.shift(-field.topLeft);
        final localSource = source.shift(-field.topLeft);
        final dark = Theme.of(context).brightness == Brightness.dark;
        final morph = Stack(
          clipBehavior: Clip.none,
          children: [
            if (!_everOpened) Offstage(child: content()),
            Positioned.fromRect(
              rect: field,
              child: easy.LiquidGlassBatch.exclude(
                child: easy.LiquidGlassMorph(
                  key: const ValueKey('easy122-anchored-menu-morph'),
                  alignment: easy.LiquidGlassMorph.alignmentFor(
                    _open ? localTarget : localSource,
                    Offset.zero & field.size,
                  ),
                  // Full glass uses Photos Library's fluid preset. Lite uses
                  // the library's single-lens spring with an unblurred foreground.
                  motion: lite
                      ? easy.LiquidGlassMorphMotion.fluid.copyWith(
                          advanced: easy.LiquidGlassMorphMotion.fluid.advanced
                              .copyWith(contentBlur: 0),
                        )
                      : easy.LiquidGlassMorphMotion.fluid,
                  smoothness: 28,
                  style: easy.LiquidGlassStyle(
                    liteGlass: lite,
                    shape: easy.LiquidGlassShape.continuousRoundedRectangle(
                      cornerRadius: _open ? 28 : widget.sourceRadius,
                    ),
                    // Lite has no blur to separate underlying text. A stronger
                    // frost keeps labels legible without a new backdrop pass.
                    color: BetaGlassMenuSurface.tint(
                      dark ? Brightness.dark : Brightness.light,
                      lite: lite,
                    ),
                    blur: lite ? 0 : 2.5,
                    refractionIndex: 1.08,
                    refractionWidth: lite ? 0 : 24,
                    specular: const easy.LiquidGlassLight.specular(
                      thickness: 1.4,
                      intensity: .85,
                    ),
                    shadow: lite
                        ? null
                        : const easy.LiquidGlassShadow(
                            blur: 8,
                            opacity: .18,
                            offset: Offset(0, 4),
                          ),
                  ),
                  onEnd: () {
                    if (!_open) widget.controller?.settledClosed();
                  },
                  child: _open
                      ? SizedBox(
                          key: const ValueKey('menu-open'),
                          width: size.width,
                          child: content(),
                        )
                      : SizedBox(
                          key: const ValueKey('menu-closed'),
                          width: source.width,
                          height: source.height,
                          child: widget.sourceForeground == null
                              ? null
                              : ExcludeSemantics(
                                  child: IgnorePointer(
                                    child: Material(
                                      // The borrowed Text leaves its route's
                                      // Material. Preserve the actual trigger
                                      // style across both halves of the swap.
                                      type: MaterialType.transparency,
                                      textStyle: widget.sourceTextStyle,
                                      child: widget.sourceForeground,
                                    ),
                                  ),
                                ),
                        ),
                ),
              ),
            ),
          ],
        );
        if (widget.sourceForeground != null) return morph;
        // A persistent capsule has no borrowed source lens. Drain into its
        // real edge, behind this clip, instead of leaving an empty glass seed
        // above it until the spring's final subpixel oscillations have stopped.
        return ClipRect(
          clipper: _PersistentAnchorClipper(
            widget.layout.anchor,
            widget.layout.above,
          ),
          child: morph,
        );
      },
    );
  }
}

class _PersistentAnchorClipper extends CustomClipper<Rect> {
  const _PersistentAnchorClipper(this.anchor, this.above);
  final Rect anchor;
  final bool above;
  @override
  Rect getClip(Size size) => above
      ? Rect.fromLTRB(0, 0, size.width, anchor.top.clamp(0, size.height))
      : Rect.fromLTRB(
          0,
          anchor.bottom.clamp(0, size.height),
          size.width,
          size.height,
        );
  @override
  bool shouldReclip(_PersistentAnchorClipper old) =>
      anchor != old.anchor || above != old.above;
}

/// Reports natural layout only when it changes; no per-frame post-frame loop.
class _MenuMeasure extends SingleChildRenderObjectWidget {
  const _MenuMeasure({required this.onSize, required super.child, super.key});
  final ValueChanged<Size> onSize;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MenuMeasureBox(onSize);
  @override
  void updateRenderObject(BuildContext context, _MenuMeasureBox box) =>
      box.onSize = onSize;
}

class _MenuMeasureBox extends RenderProxyBox {
  _MenuMeasureBox(this.onSize);
  ValueChanged<Size> onSize;
  Size? _reported;
  @override
  void performLayout() {
    super.performLayout();
    if (size == _reported) return;
    _reported = size;
    final measured = size;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onSize(measured);
    });
  }
}

/// One motion contract for editing and playback menus. The trigger-facing edge
/// stays anchored as the glass stretches into place with a small spring settle.
/// Dismissal uses a shorter, non-overshooting contraction toward the same edge.
class BetaGlassMenuTransition extends StatefulWidget {
  const BetaGlassMenuTransition({
    required this.animation,
    required this.origin,
    required this.child,
    super.key,
  });

  final Animation<double> animation;
  final Alignment origin;
  final Widget child;

  @override
  State<BetaGlassMenuTransition> createState() =>
      _BetaGlassMenuTransitionState();
}

class _BetaGlassMenuTransitionState extends State<BetaGlassMenuTransition> {
  late CurvedAnimation _stretch;
  late CurvedAnimation _reveal;

  void _bindAnimation() {
    _stretch = CurvedAnimation(
      parent: widget.animation,
      curve: const _MenuSpringCurve(),
      reverseCurve: Curves.easeInOutCubic,
    );
    _reveal = CurvedAnimation(
      parent: widget.animation,
      curve: const Interval(0, .45, curve: Curves.easeOutCubic),
      reverseCurve: Curves.easeOutCubic,
    );
  }

  @override
  void initState() {
    super.initState();
    _bindAnimation();
  }

  @override
  void didUpdateWidget(covariant BetaGlassMenuTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      _stretch.dispose();
      _reveal.dispose();
      _bindAnimation();
    }
  }

  @override
  void dispose() {
    _stretch.dispose();
    _reveal.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // Premium glass reads the scene BEHIND the menu. An ancestor opacity layer
    // instead gives Impeller a transparent offscreen texture whose origin is
    // the menu's bounds, while the shader still uses the scene's coordinates.
    // The resulting double offset is the displaced black rectangle reported on
    // Android. Keep optics in the scene pass; fade only the foreground content.
    // GlassContainer already owns its renderer's scale-safe repaint boundary.
    return BetaGlassMenuSurface(
      child: AnimatedBuilder(
        animation: widget.animation,
        child: FadeTransition(
          opacity: reduceMotion ? kAlwaysCompleteAnimation : _reveal,
          child: widget.child,
        ),
        builder: (context, child) {
          final stretch = reduceMotion ? 1.0 : _stretch.value;
          return ClipRect(
            child: Align(
              alignment: widget.origin,
              widthFactor: .82 + .18 * stretch,
              heightFactor: .16 + .84 * stretch,
              child: child,
            ),
          );
        },
      ),
    );
  }
}

/// A lightly damped growth, calibrated to the supplied Music menu reference.
/// These are application parameters, not claims about Apple's private physics.
class _MenuSpringCurve extends Curve {
  const _MenuSpringCurve();
  @override
  double transformInternal(double t) =>
      1 - math.exp(-9 * t) * (math.cos(11 * t) + 9 / 11 * math.sin(11 * t));
}

/// Dialogs containing live glass must not inherit Material's default fade:
/// that fade creates the same offscreen sampling problem as an opacity-wrapped
/// menu. A short translation keeps the real scene visible to the shader.
Future<T?> showBetaGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  String label = '关闭',
}) async {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final route = RawDialogRoute<T>(
    barrierDismissible: barrierDismissible,
    barrierLabel: label,
    barrierColor: Colors.black.withValues(alpha: .36),
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 220),
    pageBuilder: (dialog, _, _) =>
        Theme(data: Theme.of(context), child: builder(dialog)),
    transitionBuilder: (_, animation, _, child) => reduced
        ? child
        : SlideTransition(
            position:
                Tween<Offset>(
                  begin: const Offset(0, .025),
                  end: Offset.zero,
                ).animate(
                  CurvedAnimation(
                    parent: animation,
                    curve: Curves.easeOutCubic,
                  ),
                ),
            child: child,
          ),
  );
  final result = await Navigator.of(context, rootNavigator: true).push(route);
  await route.completed;
  return result;
}

// One popover per root navigator covers shared triggers with no local open
// flag, including forms that are tapped again during a reverse animation.
final _activePopover = Expando<bool>('active glass popover');

/// Positions from the measured trigger, then animates only the bounded menu.
/// The underlying capsule stays in place. Await route.completed so a selected
/// action opens its next surface only after the downward dismissal finishes.
Future<T?> showBetaGlassPopover<T>({
  required BuildContext context,
  required Rect anchor,
  required WidgetBuilder builder,
  double width = 300,
  String label = '关闭菜单',
  bool fromInnerEdge = false,
  bool requestFocus = true,
  BetaMenuPlacement placement = BetaMenuPlacement.automatic,
  BetaMenuMotion motion = BetaMenuMotion.standard,
  BetaMenuAnchorBehavior anchorBehavior = BetaMenuAnchorBehavior.replace,
  // The caller may lease this exact installed route for cancellation/cleanup.
  // It must not infer the owner from a nested page's Navigator or visible text.
  ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_activePopover[navigator] == true) return null;
  final media = MediaQuery.of(context);
  final theme = Theme.of(context);
  final lease =
      media.disableAnimations ||
          anchorBehavior == BetaMenuAnchorBehavior.keepVisible
      ? null
      : BetaPopoverAnchor.claim(anchor);
  final control = BetaMenuController();
  final layout = BetaMenuLayout(
    anchor: anchor,
    media: media,
    width: width,
    fromInnerEdge: fromInnerEdge,
    placement: placement,
    coverAnchor: lease != null,
  );
  final route = _BetaGlassPopoverRoute<T>(
    requestFocus: requestFocus,
    label: label,
    reduceMotion: media.disableAnimations,
    control: control,
    restoreTrigger: lease?.release,
    pageBuilder: (dialog, _, _) => Theme(
      data: theme,
      child: BetaLiquidMenu(
        controller: control,
        layout: layout,
        motion: motion,
        sourceForeground: lease?.foreground,
        sourceTextStyle: lease?.textStyle,
        sourceRadius: lease?.radius ?? 24,
        onSourceReady: lease?.activate,
        child: builder(dialog),
      ),
    ),
  );
  _activePopover[navigator] = true;
  try {
    appHaptic(context, AppHapticEvent.impact);
    final pending = navigator.push<T>(route);
    onRouteCreated?.call(route);
    final value = await pending;
    await route.completed;
    return value;
  } finally {
    lease?.release();
    _activePopover[navigator] = null;
  }
}

/// A close request first drains the morph into its real trigger. It then pops
/// this route. No fixed 160/240ms timer can truncate the fluid spring halfway.
class _BetaGlassPopoverRoute<T> extends RawDialogRoute<T> {
  _BetaGlassPopoverRoute({
    required super.pageBuilder,
    super.requestFocus,
    required String label,
    required this.reduceMotion,
    required this.control,
    this.restoreTrigger,
  }) : super(
         barrierDismissible: true,
         barrierLabel: label,
         barrierColor: Colors.black.withValues(alpha: .08),
         transitionDuration: Duration.zero,
         transitionBuilder: (_, _, _, child) => child,
       );
  final bool reduceMotion;
  final BetaMenuController control;
  final VoidCallback? restoreTrigger;
  bool _drained = false, _closing = false, _disposed = false;

  @override
  Widget buildModalBarrier() => ValueListenableBuilder<bool>(
    valueListenable: control,
    builder: (context, open, _) => TweenAnimationBuilder<double>(
      // Fade the actual barrier colour, not an opaque page-sized layer. Its
      // former zero-duration removal brightened the whole page in one frame.
      tween: Tween(begin: 0, end: open ? .08 : 0),
      duration: reduceMotion
          ? Duration.zero
          : const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      builder: (context, opacity, _) => ModalBarrier(
        key: const ValueKey('beta-popover-scrim'),
        color: Colors.black.withValues(alpha: opacity),
        dismissible: barrierDismissible,
        semanticsLabel: barrierLabel,
        barrierSemanticsDismissible: semanticsDismissible,
        onDismiss: () => navigator?.maybePop(),
      ),
    ),
  );
  @override
  bool didPop(T? result) {
    if (reduceMotion || _drained) return super.didPop(result);
    if (!_closing) {
      _closing = true;
      control.close().then((_) {
        if (_disposed || navigator == null) return;
        _drained = true;
        restoreTrigger?.call();
        if (isCurrent) {
          navigator!.pop<T>(result);
        } else {
          navigator!.removeRoute(this, result);
        }
      });
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    control.dispose();
    super.dispose();
  }
}

/// Also used by selection toolbars, whose anchors are supplied by EditableText.
class BetaMenuLayout extends SingleChildLayoutDelegate {
  const BetaMenuLayout({
    required this.anchor,
    required this.media,
    required this.width,
    this.gap = betaMenuAnchorGap,
    this.fromInnerEdge = false,
    this.viewportOrigin = Offset.zero,
    this.coverAnchor = false,
    this.placement = BetaMenuPlacement.automatic,
  });
  final Rect anchor;
  final MediaQueryData media;
  final double width;
  final double gap;
  final bool fromInnerEdge;
  final bool coverAnchor;
  final BetaMenuPlacement placement;

  /// Text-selection toolbars live under a moving CompositedTransformFollower.
  /// Their visible screen rectangle can start outside that follower's origin.
  final Offset viewportOrigin;

  /// The source stays inside the trigger's lens, on the side facing the menu.
  /// Selection toolbars retain their original centre-based geometry.
  Rect sourceBounds(Size parentSize, Size menuSize) {
    if (!fromInnerEdge) {
      return Rect.fromCenter(
        center: anchor.center,
        width: math.min(menuSize.width * .65, math.max(36, anchor.width * .48)),
        height: math.min(30, math.max(16, anchor.height * .48)),
      );
    }
    final target = getPositionForChild(parentSize, menuSize) & menuSize;
    final direction = target.center - anchor.center;
    final angle = math.atan2(direction.dy, direction.dx);
    final centre =
        anchor.center +
        Offset(
          math.cos(angle) * math.max(0, anchor.width / 2 - 10),
          math.sin(angle) * math.max(0, anchor.height / 2 - 9),
        );
    return Rect.fromCenter(
      center: centre,
      width: math.min(16, anchor.width * .34),
      height: math.min(12, anchor.height * .25),
    );
  }

  double get top => viewportOrigin.dy + media.padding.top + 12;
  double get bottom =>
      viewportOrigin.dy +
      media.size.height -
      math.max(media.viewInsets.bottom, media.padding.bottom) -
      12;
  double get availableBelow =>
      math.max(0.0, bottom - (coverAnchor ? anchor.top : anchor.bottom + gap));

  bool get above =>
      placement == BetaMenuPlacement.automatic &&
      (anchor.top - top >= bottom - anchor.bottom || anchor.top - top > 260);

  /// Match the real trigger even when the menu is clamped against screen edges.
  Alignment get motionOrigin {
    final menuWidth = math.max(1.0, math.min(width, media.size.width - 24));
    final left = (anchor.center.dx - menuWidth / 2).clamp(
      viewportOrigin.dx + 12.0,
      viewportOrigin.dx + math.max(12.0, media.size.width - menuWidth - 12),
    );
    return Alignment(
      ((anchor.center.dx - left) / menuWidth * 2 - 1).clamp(-1.0, 1.0),
      above ? 1 : -1,
    );
  }

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(
        maxWidth: math.max(0, math.min(width, constraints.maxWidth - 24)),
        maxHeight: math.max(
          0,
          math.min(
            math.max(0, bottom - top),
            placement == BetaMenuPlacement.below
                ? availableBelow
                : math.max(
                    48,
                    above
                        ? (coverAnchor ? anchor.bottom : anchor.top - gap) - top
                        : availableBelow,
                  ),
          ),
        ),
      );
  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (coverAnchor && anchor.width < childSize.width
            ? anchor.center.dx < viewportOrigin.dx + media.size.width / 2
                  ? anchor.left
                  : anchor.right - childSize.width
            : anchor.center.dx - childSize.width / 2)
        .clamp(
          viewportOrigin.dx + 12.0,
          viewportOrigin.dx +
              math.max(12, media.size.width - childSize.width - 12),
        ),
    (above
            ? (coverAnchor ? anchor.bottom : anchor.top - gap) -
                  childSize.height
            : (coverAnchor ? anchor.top : anchor.bottom + gap))
        .clamp(top, math.max(top, bottom - childSize.height)),
  );
  @override
  bool shouldRelayout(BetaMenuLayout old) =>
      coverAnchor != old.coverAnchor ||
      anchor != old.anchor ||
      media != old.media ||
      width != old.width ||
      gap != old.gap ||
      fromInnerEdge != old.fromInnerEdge ||
      placement != old.placement ||
      viewportOrigin != old.viewportOrigin;
}
