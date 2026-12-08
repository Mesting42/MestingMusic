import '../../core/platform/windows_desktop.dart';
import '../../app/windows/desktop_glass.dart';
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
import '../../features/themes/glass_interaction.dart';

const betaMenuOpenDuration = Duration(milliseconds: 400);
const betaMenuCloseDuration = Duration(milliseconds: 240);
const double betaMenuAnchorGap = 8;
const double _menuSeparationProgress = .72;

// The fluid preset also blurs the outgoing and incoming foreground. Menus
// keep its spring, foreground fade and scale without filtering a whole list.
final _menuFluidMotion = easy.LiquidGlassMorphMotion.fluid.copyWith(
  advanced: easy.LiquidGlassMorphMotion.fluid.advanced.copyWith(contentBlur: 0),
);

/// Form selectors can reserve room below their trigger before opening.
enum BetaMenuPlacement { automatic, below, center }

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
/// Tint keeps menu labels readable over album art and text on the page below.
class BetaGlassMenuSurface extends StatelessWidget {
  const BetaGlassMenuSurface({
    required this.child,
    this.radius = 24,
    this.visibility = 1,
    this.grouped = false,
    this.matchesPlayerTrigger = false,
    this.surfaceTint,
    super.key,
  });
  final Widget child;
  final double radius;
  final double visibility;
  final bool grouped, matchesPlayerTrigger;
  final Color? surfaceTint;

  /// The stationary player buttons and the morph use the same tint at the
  /// moment the route borrows or returns the trigger.
  static Color tint(Brightness brightness, {required bool lite}) =>
      brightness == Brightness.dark
      ? Color(lite ? 0xF5252528 : 0xA8252528)
      : Color(lite ? 0xF5F7F7FA : 0x94F7F7FA);

  static const double backdropBlur = 2.5;

  @override
  Widget build(BuildContext context) {
    if (isWindowsDesktop) {
      final colors = Theme.of(context).colorScheme;
      return DesktopGlass(
        key: const ValueKey('beta13-glass-menu-surface'),
        radius: radius,
        tint: colors.surfaceContainerHigh.withValues(alpha: .84),
        lens: false,
        edgeHighlight: true,
        child: child,
      );
    }
    final settings = BetaGlassRendering.tune(
      context,
      betaMusicPillGlass(context).copyWith(
        blur: backdropBlur,
        glassColor:
            surfaceTint ??
            tint(
              Theme.of(context).brightness,
              lite:
                  BetaGlassRendering.performanceOf(context) ||
                  MediaQuery.highContrastOf(context),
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

  /// Keep the same morph alive when the source is hit during its return.
  void reopen() {
    final pending = _closed;
    _closed = null;
    value = true;
    if (pending?.isCompleted == false) pending!.complete();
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
    this.sourceTint,
    this.onSourceReady,
    this.boundMotionToContent = false,
    this.blurInShader = false,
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
  final Color? sourceTint;
  final VoidCallback? onSourceReady;
  final bool boundMotionToContent;
  final bool blurInShader;
  final BetaMenuMotion motion;
  @override
  State<BetaLiquidMenu> createState() => _BetaLiquidMenuState();
}

class _BetaLiquidMenuState extends State<BetaLiquidMenu> {
  Size? _menuSize;
  bool _ready = false, _open = false, _everOpened = false;
  bool _presentedOpen = false;
  final _menuKey = GlobalKey();
  GlassInteraction? _glassActivity;
  bool _springMoving = false;
  bool _reducedMotion = false;

  void _setSpringMoving(bool moving) {
    _springMoving = moving && !_reducedMotion;
    _glassActivity?.setMoving(this, _springMoving);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final activity = GlassInteractionScope.of(context);
    if (activity != _glassActivity) {
      _glassActivity?.setMoving(this, false);
      _glassActivity = activity;
    }
    _reducedMotion = MediaQuery.disableAnimationsOf(context);
    _setSpringMoving(_springMoving || (!_ready && _requested));
  }

  bool get _requested =>
      widget.controller?.value ??
      (widget.animation?.status != AnimationStatus.reverse &&
          widget.animation?.status != AnimationStatus.dismissed);

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_request);
    widget.animation?.addStatusListener(_status);
    _request();
  }

  void _status(AnimationStatus _) => _request();
  void _request() {
    if (!mounted) return;
    if (!_requested && !_presentedOpen) {
      // A back swipe may arrive before measurement or before the first
      // morph frame. There is no visible popup to drain on that path.
      widget.controller?.settledClosed();
    }
    if (!_ready) return;
    if (_requested != _open) {
      _setSpringMoving(true);
      setState(() {
        _open = _requested;
        _everOpened |= _open;
      });
    }
  }

  void _measured(Size size) {
    if (!mounted || size == _menuSize) return;
    if (_open && _menuSize != null) _setSpringMoving(true);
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
    _setSpringMoving(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final performance = BetaGlassRendering.performanceOf(context);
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
        final menuConstraints = limits.tighten(width: limits.maxWidth);
        // The measuring render box itself follows the content into the morph.
        // Use the same layout constraints while staging, opening and draining.
        Widget content() => _MenuMeasure(
          key: _menuKey,
          onSize: _measured,
          measure: menuConstraints,
          child: Material(
            type: MaterialType.transparency,
            child: RepaintBoundary(child: widget.child),
          ),
        );
        final size = _menuSize;
        if (size == null) return Offstage(child: content());
        _presentedOpen |= _open;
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
        // Stable selectors only need the measured endpoints. Disclosures that
        // change size in place keep a stable field for the entire open route.
        final fieldSize = widget.boundMotionToContent ? size : limits.biggest;
        final field =
            (widget.layout.getPositionForChild(bounds.biggest, fieldSize) &
                    fieldSize)
                .expandToInclude(source);
        final localTarget = target.shift(-field.topLeft);
        final localSource = source.shift(-field.topLeft);
        final destination = _open ? localTarget : localSource;
        final morph = Stack(
          clipBehavior: Clip.none,
          children: [
            if (!_everOpened) Offstage(child: content()),
            Positioned.fromRect(
              key: const ValueKey('beta-menu-morph-field'),
              rect: field,
              child: easy.LiquidGlassBatch.exclude(
                child: GlassMotionMaterial(
                  builder: (context, quality, _) {
                    // Keep the same Morph and borrowed anchor across changes
                    // in optical budget. Its actual spring owns the lease.
                    final lite =
                        performance ||
                        _springMoving && _glassActivity != null ||
                        quality == 0 ||
                        MediaQuery.highContrastOf(context);
                    final brightness = Theme.of(context).brightness;
                    return easy.LiquidGlassMorph(
                      key: const ValueKey('easy122-anchored-menu-morph'),
                      // Both endpoints are already known. Supplying them lets
                      // the spring start on the swap frame itself.
                      width: destination.width,
                      height: destination.height,
                      alignment: easy.LiquidGlassMorph.alignmentFor(
                        destination,
                        Offset.zero & field.size,
                      ),
                      motion: _menuFluidMotion,
                      smoothness: 28,
                      // A single bounded backdrop read supplies both effects
                      // for selectors that use the morph's own blur shader.
                      useEngineBlur:
                          !lite &&
                          !widget.blurInShader &&
                          widget.motion != BetaMenuMotion.player,
                      collapsedColor: widget.sourceTint,
                      style: easy.LiquidGlassStyle(
                        liteGlass: lite,
                        shape: easy.LiquidGlassShape.continuousRoundedRectangle(
                          cornerRadius: _open ? 28 : widget.sourceRadius,
                        ),
                        // Lite has no blur to separate underlying text. A stronger
                        // frost keeps labels legible without a new backdrop pass.
                        color: BetaGlassMenuSurface.tint(
                          brightness,
                          lite: lite,
                        ),
                        blur: lite
                            ? 0
                            : BetaGlassMenuSurface.backdropBlur * quality,
                        saturation: lite ? 1 : 1.16,
                        // Windows keeps the same spring and blur with a quiet
                        // even rim. Sampling a diagonal highlight from the
                        // backdrop made the near two edges read as a seam.
                        refractionIndex: lite || isWindowsDesktop ? 1 : 1.08,
                        refractionWidth: lite || isWindowsDesktop ? 0 : 24,
                        specular: isWindowsDesktop
                            ? const easy.LiquidGlassLight.specular(
                                thickness: 1,
                                spread: 1,
                                intensity: .42,
                                color: Color(0xffdde2eb),
                              )
                            : lite
                            ? const easy.LiquidGlassLight.specular(
                                thickness: 1.4,
                                intensity: .85,
                              )
                            : const easy.LiquidGlassLight.specular(
                                thickness: 1.8,
                                intensity: 1.05,
                              ),
                        shadow: lite
                            ? null
                            : const easy.LiquidGlassShadow(
                                blur: 8,
                                opacity: .18,
                                offset: Offset(0, 4),
                              ),
                      ),
                      // Once the closing outlines are within one visible
                      // edge of the real anchor, restore its own material and
                      // remove the input barrier. Subpixel settling is idle.
                      handoffTolerance: _open ? null : 1.5,
                      onEnd: () {
                        _setSpringMoving(false);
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
                    );
                  },
                ),
              ),
            ),
          ],
        );
        if (widget.sourceForeground != null) {
          return morph;
        }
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
  const _MenuMeasure({
    required this.onSize,
    required this.measure,
    required super.child,
    super.key,
  });
  final ValueChanged<Size> onSize;
  final BoxConstraints measure;
  @override
  RenderObject createRenderObject(BuildContext context) =>
      _MenuMeasureBox(onSize, measure);
  @override
  void updateRenderObject(BuildContext context, _MenuMeasureBox box) => box
    ..onSize = onSize
    ..measure = measure;
}

class _MenuMeasureBox extends RenderProxyBox {
  _MenuMeasureBox(this.onSize, this._measure);
  ValueChanged<Size> onSize;
  BoxConstraints _measure;
  Size? _reported;

  set measure(BoxConstraints next) {
    if (_measure == next) return;
    _measure = next;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    // The outgoing menu still needs its open constraints when Easy retargets
    // to the much smaller trigger. Its lens clips the outgoing pixels.
    child?.layout(_measure, parentUsesSize: true);
    final measured = child?.size ?? Size.zero;
    size = constraints.constrain(measured);
    if (measured == _reported) return;
    _reported = measured;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached && _reported == measured) onSize(measured);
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
    this.keepWidth = false,
    super.key,
  });

  final Animation<double> animation;
  final Alignment origin;
  final Widget child;
  final bool keepWidth;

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
              widthFactor: widget.keepWidth ? 1 : .82 + .18 * stretch,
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
  Color? barrierColor,
}) async {
  final reduced = MediaQuery.disableAnimationsOf(context);
  final route = RawDialogRoute<T>(
    barrierDismissible: barrierDismissible,
    barrierLabel: label,
    barrierColor: barrierColor ?? Colors.black.withValues(alpha: .36),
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

/// The profile and playlist action menus share the same reversible route.
Future<T?> showBetaProfileMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required WidgetBuilder builder,
  double width = 300,
  bool animateGeometry = true,
  ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
}) => showBetaGlassPopover<T>(
  context: context,
  anchor: anchor,
  width: width,
  animateGeometry: animateGeometry,
  dismissImmediatelyOnSelection: (_) => !isWindowsDesktop,
  reopenDuringClose: animateGeometry && isWindowsDesktop,
  onRouteCreated: onRouteCreated,
  builder: builder,
);

/// Positions from the measured trigger, then animates only the bounded menu.
/// Menu selections normally wait for the glass to settle. Navigation menus
/// can release the source on selection and start the destination immediately.
Future<T?> showBetaGlassPopover<T>({
  required BuildContext context,
  required Rect anchor,
  required WidgetBuilder builder,
  double width = 300,
  double maxHeight = double.infinity,
  String label = '关闭菜单',
  bool fromInnerEdge = false,
  bool requestFocus = true,
  BetaMenuPlacement placement = BetaMenuPlacement.automatic,
  bool centerHorizontally = false,
  BetaMenuMotion motion = BetaMenuMotion.standard,
  BetaMenuAnchorBehavior anchorBehavior = BetaMenuAnchorBehavior.replace,
  bool animateGeometry = true,
  bool animatePanel = false,
  bool reopenDuringClose = false,
  bool boundMotionToContent = false,
  bool blurInShader = false,
  bool Function(T selection)? dismissImmediatelyOnSelection,
  // The caller may lease this exact installed route for cancellation/cleanup.
  // It must not infer the owner from a nested page's Navigator or visible text.
  ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  if (_activePopover[navigator] == true) return null;
  if (animateGeometry || animatePanel) {
    GlassInteractionScope.of(context)?.expectMotion();
  }
  final media = MediaQuery.of(context);
  final overlay = navigator.overlay?.context.findRenderObject();
  // The route paints in the navigator's overlay. A constrained host can
  // report a larger MediaQuery, so use the actual canvas to clamp the menu.
  final viewport = overlay is RenderBox && overlay.attached && overlay.hasSize
      ? media.copyWith(size: overlay.size)
      : media;
  final theme = Theme.of(context);
  final replaceAnchor = anchorBehavior == BetaMenuAnchorBehavior.replace;
  final lease =
      replaceAnchor &&
          (animatePanel || (animateGeometry && !media.disableAnimations))
      ? BetaPopoverAnchor.claim(anchor)
      : null;
  final control = BetaMenuController();
  final layout = BetaMenuLayout(
    anchor: anchor,
    media: viewport,
    width: width,
    maxHeight: maxHeight,
    fromInnerEdge: fromInnerEdge,
    placement: placement,
    centerHorizontally: centerHorizontally,
    coverAnchor: lease != null,
  );
  final canReverse = animateGeometry && reopenDuringClose && lease != null;
  final panelMotion = animatePanel && !media.disableAnimations ? motion : null;
  late final _BetaGlassPopoverRoute<T> route;
  route = _BetaGlassPopoverRoute<T>(
    requestFocus: requestFocus,
    label: label,
    reduceMotion: media.disableAnimations || !animateGeometry,
    panelMotion: panelMotion,
    control: control,
    dismissImmediatelyOnSelection: dismissImmediatelyOnSelection,
    restoreTrigger: lease?.release,
    borrowTrigger: canReverse ? lease.activate : null,
    pageBuilder: (dialog, animation, _) => Theme(
      data: theme,
      // Async lists can change size after the route opens. The stationary
      // surface keeps dismissal independent of backdrop captures and springs.
      child: !animateGeometry
          ? CustomSingleChildLayout(
              delegate: layout,
              child: panelMotion == null
                  ? BetaGlassMenuSurface(child: builder(dialog))
                  : BetaGlassMenuTransition(
                      animation: animation,
                      origin: layout.motionOrigin,
                      keepWidth: true,
                      child: builder(dialog),
                    ),
            )
          : Stack(
              fit: StackFit.expand,
              children: [
                BetaLiquidMenu(
                  controller: control,
                  layout: layout,
                  motion: motion,
                  sourceForeground: lease?.foreground,
                  sourceTextStyle: lease?.textStyle,
                  sourceRadius: lease?.radius ?? 24,
                  sourceTint: lease?.surfaceTint,
                  onSourceReady: lease?.activate,
                  boundMotionToContent: boundMotionToContent,
                  blurInShader: blurInShader,
                  // A menu scroll belongs to this overlay. It must not switch
                  // the stationary buttons behind it to a different material.
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (_) => true,
                    child: builder(dialog),
                  ),
                ),
                if (canReverse)
                  Positioned.fromRect(
                    rect: anchor,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: control,
                      builder: (_, open, _) => open || !route.canReopen
                          ? const SizedBox.shrink()
                          : Semantics(
                              button: true,
                              label: '重新展开选项',
                              child: GestureDetector(
                                key: const ValueKey(
                                  'beta-popover-reopen-anchor',
                                ),
                                behavior: HitTestBehavior.opaque,
                                onTap: route.reopen,
                              ),
                            ),
                    ),
                  ),
              ],
            ),
    ),
  );
  _activePopover[navigator] = true;
  try {
    appHaptic(context, AppHapticEvent.impact);
    final pending = navigator.push<T>(route);
    // A wide panel animates its clip in place. Keep the real trigger hidden
    // until this route has closed so the selected value appears once.
    if (animatePanel) lease?.activate();
    onRouteCreated?.call(route);
    final value = await pending;
    if (value == null || dismissImmediatelyOnSelection?.call(value) != true) {
      await route.completed;
    }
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
    required this.panelMotion,
    required this.control,
    required this.dismissImmediatelyOnSelection,
    this.restoreTrigger,
    this.borrowTrigger,
  }) : super(
         barrierDismissible: true,
         barrierLabel: label,
         barrierColor: Colors.black.withValues(alpha: .08),
         transitionDuration: panelMotion?.openDuration ?? Duration.zero,
         transitionBuilder: (_, _, _, child) => child,
       );
  final bool reduceMotion;
  final BetaMenuMotion? panelMotion;
  @override
  Duration get reverseTransitionDuration =>
      panelMotion?.closeDuration ?? super.reverseTransitionDuration;

  final BetaMenuController control;
  final bool Function(T selection)? dismissImmediatelyOnSelection;
  final VoidCallback? restoreTrigger;
  final VoidCallback? borrowTrigger;
  bool _drained = false, _closing = false, _disposed = false;
  bool _dismissedWithoutChoice = false;
  int _closeGeneration = 0;

  bool get canReopen =>
      borrowTrigger != null && _closing && !_drained && _dismissedWithoutChoice;

  void reopen() {
    if (!canReopen) return;
    ++_closeGeneration;
    _closing = false;
    borrowTrigger?.call();
    control.reopen();
  }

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
    if (result != null && dismissImmediatelyOnSelection?.call(result) == true) {
      restoreTrigger?.call();
      return super.didPop(result);
    }
    if (!_closing) {
      _closing = true;
      _dismissedWithoutChoice = result == null;
      // Easy normally settles the close spring and calls settledClosed. Keep
      // the route dismissible when a platform renderer drops that final
      // callback, which otherwise leaves the barrier intercepting every tap.
      unawaited(_drainAndPop(result, ++_closeGeneration));
    }
    return false;
  }

  Future<void> _drainAndPop(T? result, int generation) async {
    try {
      await control.close().timeout(const Duration(milliseconds: 1000));
    } on TimeoutException {
      // The visual spring has already been asked to close. The timeout only
      // releases the navigator when the renderer did not report completion.
    }
    if (_disposed || navigator == null || generation != _closeGeneration) {
      return;
    }
    restoreTrigger?.call();
    // Return the trigger and retire the coincident morph in the same frame.
    _drained = true;
    if (isCurrent) {
      navigator!.pop<T>(result);
    } else {
      navigator!.removeRoute(this, result);
    }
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
    this.maxHeight = double.infinity,
    this.gap = betaMenuAnchorGap,
    this.fromInnerEdge = false,
    this.viewportOrigin = Offset.zero,
    this.coverAnchor = false,
    this.placement = BetaMenuPlacement.automatic,
    this.centerHorizontally = false,
  });
  final Rect anchor;
  final MediaQueryData media;
  final double width;
  final double maxHeight;
  final double gap;
  final bool fromInnerEdge;
  final bool coverAnchor;
  final BetaMenuPlacement placement;
  final bool centerHorizontally;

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
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final safeHeight = math.max(0.0, bottom - top);
    final availableHeight = switch (placement) {
      BetaMenuPlacement.center => safeHeight,
      BetaMenuPlacement.below => availableBelow,
      BetaMenuPlacement.automatic => math.max(
        48.0,
        above
            ? (coverAnchor ? anchor.bottom : anchor.top - gap) - top
            : availableBelow,
      ),
    };
    return BoxConstraints(
      maxWidth: math.max(0, math.min(width, constraints.maxWidth - 24)),
      maxHeight: math.min(maxHeight, math.min(safeHeight, availableHeight)),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    // Horizontal alignment changes only the resting X coordinate. The menu
    // still starts at the trigger's level and borrows the same trigger lens.
    final leading = centerHorizontally
        ? viewportOrigin.dx + (media.size.width - childSize.width) / 2
        : coverAnchor && anchor.width < childSize.width
        ? anchor.center.dx < viewportOrigin.dx + media.size.width / 2
              ? anchor.left
              : anchor.right - childSize.width
        : anchor.center.dx - childSize.width / 2;
    return Offset(
      leading.clamp(
        viewportOrigin.dx + 12.0,
        viewportOrigin.dx +
            math.max(12, media.size.width - childSize.width - 12),
      ),
      (placement == BetaMenuPlacement.center
              ? top + (bottom - top - childSize.height) / 2
              : above
              ? (coverAnchor ? anchor.bottom : anchor.top - gap) -
                    childSize.height
              : (coverAnchor ? anchor.top : anchor.bottom + gap))
          .clamp(top, math.max(top, bottom - childSize.height)),
    );
  }

  @override
  bool shouldRelayout(BetaMenuLayout old) =>
      centerHorizontally != old.centerHorizontally ||
      coverAnchor != old.coverAnchor ||
      anchor != old.anchor ||
      media != old.media ||
      width != old.width ||
      maxHeight != old.maxHeight ||
      gap != old.gap ||
      fromInnerEdge != old.fromInnerEdge ||
      placement != old.placement ||
      viewportOrigin != old.viewportOrigin;
}
