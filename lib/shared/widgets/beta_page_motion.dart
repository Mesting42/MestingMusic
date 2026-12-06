import '../../features/themes/glass_rendering_mode.dart';
import '../../features/themes/glass_interaction.dart';
import '../../features/experience/presentation/player_dismiss_motion.dart';
import 'beta_edge_back.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/cupertino.dart' show CupertinoPageRoute;
import '../../core/platform/distribution_channel.dart';
import '../../core/platform/windows_desktop.dart';
import '../../app/windows/desktop_page_motion.dart';
import '../../app/windows/desktop_window_chrome.dart';

/// The opaque surface moves with the content. A stationary full-screen cover
/// hid the parent until route disposal and produced a visible final-frame cut.
/// Linear interaction follows the finger; programmatic entry/pop ease symmetrically.
class BetaPageMotion extends StatelessWidget {
  const BetaPageMotion({
    required this.animation,
    required this.child,
    this.linear = false,
    this.desktopLift = desktopPageLift,
    this.desktopFullBleed = false,
    this.secondaryAnimation = kAlwaysDismissedAnimation,
    super.key,
  });
  final Animation<double> animation;
  final Widget child;
  final bool linear;
  final double desktopLift;
  final bool desktopFullBleed;
  final Animation<double> secondaryAnimation;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surface;
    if (isWindowsDesktop) {
      return DesktopPageMotion(
        animation: animation,
        backdrop: color,
        lift: desktopLift,
        // Full-bleed pages paint the title-bar backing themselves and inset
        // their controls inside it.
        child: desktopFullBleed
            ? RepaintBoundary(child: child)
            : DesktopTitleBarInset(child: RepaintBoundary(child: child)),
      );
    }
    final surface = RepaintBoundary(
      child: ColoredBox(
        key: const ValueKey('beta10-route-surface'),
        color: color,
        child: child,
      ),
    );
    if (MediaQuery.disableAnimationsOf(context)) return surface;
    return GlassTransitionActivity(
      animation: animation,
      child: _BetaRouteTranslation(
        primary: animation,
        secondary: secondaryAnimation,
        curve: linear ? Curves.linear : Curves.easeInOutCubic,
        clipToVisible: true,
        child: surface,
      ),
    );
  }
}

BetaContentRoute<T> betaContentRoute<T>(
  Widget page, {
  double desktopLift = desktopPageLift,
  bool desktopFullBleed = false,
}) => BetaContentRoute<T>(
  allowSnapshotting: false,
  pageBuilder: (_, _, _) => BetaEdgeBack(child: page),
  transitionDuration: const Duration(milliseconds: 360),
  reverseTransitionDuration: const Duration(milliseconds: 320),
  transitionsBuilder: (context, animation, secondary, child) => BetaPageMotion(
    animation: animation,
    secondaryAnimation: secondary,
    desktopLift: desktopLift,
    desktopFullBleed: desktopFullBleed,
    child: child,
  ),
);

/// Two legacy feature entries use Cupertino routes on Stable. On the current
/// music UI they must join the same horizontal stack as every ordinary page.
Route<T> mestingCupertinoRoute<T>(Widget page) => DistributionChannel.isBeta
    ? betaContentRoute<T>(page)
    : CupertinoPageRoute<T>(builder: (_) => page);

/// GoRouter and Navigator share the same live, reversible surface. Keeping the
/// route unsnapshotted is essential for inherited glass and retained list state.
class BetaContentTransitionPage<T> extends Page<T> {
  const BetaContentTransitionPage({
    required this.child,
    this.desktopFullBleed = false,
    super.key,
    super.name,
  });
  final Widget child;
  final bool desktopFullBleed;
  @override
  Route<T> createRoute(BuildContext context) => BetaContentRoute<T>(
    settings: this,
    allowSnapshotting: false,
    pageBuilder: (_, _, _) => child,
    transitionDuration: const Duration(milliseconds: 360),
    reverseTransitionDuration: const Duration(milliseconds: 320),
    transitionsBuilder: (_, animation, secondary, child) => BetaPageMotion(
      animation: animation,
      secondaryAnimation: secondary,
      desktopFullBleed: desktopFullBleed,
      child: child,
    ),
  );
}

/// Material routes used by imported platform pages share the same coverage
/// and lifecycle instead of falling back to a second, default transition.
class BetaPageTransitionsBuilder extends PageTransitionsBuilder {
  const BetaPageTransitionsBuilder();
  @override
  Duration get transitionDuration =>
      isWindowsDesktop ? desktopPageEntrance : super.transitionDuration;
  @override
  Duration get reverseTransitionDuration =>
      isWindowsDesktop ? desktopPageExit : super.reverseTransitionDuration;
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => BetaPageMotion(
    animation: animation,
    linear: route.popGestureInProgress,
    secondaryAnimation: secondaryAnimation,
    child: BetaEdgeBack(child: child),
  );
}

/// The viewport owns Tab selection motion; the root route itself has no entry
/// animation. The
/// shell must participate as the parent of pages pushed above its Navigator.
/// Otherwise returning from a subpage remounts an apparently forward-moving
/// destination while the real parent remains static beneath it.
class BetaRootTransitionPage<T> extends Page<T> {
  const BetaRootTransitionPage({required this.child, super.key});
  final Widget child;
  @override
  Route<T> createRoute(BuildContext context) => BetaContentRoute<T>(
    settings: this,
    allowSnapshotting: false,
    // Root motion belongs to BetaRootTabViewport. A nonzero primary
    // duration can freeze the newly selected branch's readiness TickerMode.
    transitionDuration: Duration.zero,
    reverseTransitionDuration: Duration.zero,
    pageBuilder: (_, _, _) => child,
    transitionsBuilder: (_, _, secondary, child) =>
        BetaParentPageMotion(animation: secondary, child: child),
  );
}

class BetaParentPageMotion extends StatelessWidget {
  const BetaParentPageMotion({
    required this.animation,
    required this.child,
    this.linear = false,
    super.key,
  });
  final Animation<double> animation;
  final Widget child;
  final bool linear;
  @override
  Widget build(BuildContext context) =>
      isWindowsDesktop || MediaQuery.disableAnimationsOf(context)
      ? child
      : _BetaRouteTranslation(
          primary: kAlwaysCompleteAnimation,
          secondary: animation,
          curve: linear ? Curves.linear : Curves.easeInOutCubic,
          clipToVisible: true,
          child: child,
        );
}

/// Compose both offsets in the same paint pass. The child stays live for
/// refraction, pointer mapping and edge-back; transition ticks don't rebuild
/// the slide wrappers or lay out either page again.
class _BetaRouteTranslation extends SingleChildRenderObjectWidget {
  const _BetaRouteTranslation({
    required this.primary,
    required this.secondary,
    required this.curve,
    this.clipToVisible = false,
    required super.child,
  });
  final Animation<double> primary, secondary;
  final Curve curve;
  final bool clipToVisible;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderBetaRouteTranslation(primary, secondary, curve, clipToVisible);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderBetaRouteTranslation renderObject,
  ) => renderObject.update(primary, secondary, curve, clipToVisible);
}

class _RenderBetaRouteTranslation extends RenderFractionalTranslation {
  _RenderBetaRouteTranslation(
    this._primary,
    this._secondary,
    this._curve,
    this._clipToVisible,
  ) : super(translation: Offset.zero) {
    _changed();
  }

  Animation<double> _primary, _secondary;
  Curve _curve;
  bool _clipToVisible;
  final _clip = LayerHandle<ClipRectLayer>();
  void _changed() {
    translation = Offset(
      1 - _curve.transform(_primary.value) - _curve.transform(_secondary.value),
      0,
    );
  }

  void _listen() {
    _primary.addListener(_changed);
    if (_secondary != _primary) _secondary.addListener(_changed);
  }

  void _unlisten() {
    _primary.removeListener(_changed);
    if (_secondary != _primary) _secondary.removeListener(_changed);
  }

  void update(
    Animation<double> primary,
    Animation<double> secondary,
    Curve curve,
    bool clipToVisible,
  ) {
    if (primary != _primary || secondary != _secondary) {
      if (attached) _unlisten();
      _primary = primary;
      _secondary = secondary;
      if (attached) _listen();
    }
    _curve = curve;
    if (_clipToVisible != clipToVisible) {
      _clipToVisible = clipToVisible;
      markNeedsPaint();
    }
    _changed();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _listen();
    _changed();
  }

  @override
  void detach() {
    _unlisten();
    super.detach();
  }

  @override
  void dispose() {
    _clip.layer = null;
    super.dispose();
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    // At rest the translated page already fills its own route. The visible
    // strip clip is only needed while part of that page is outside the route.
    if (!_clipToVisible || translation == Offset.zero) {
      _clip.layer = null;
      super.paint(context, offset);
      return;
    }
    final dx = translation.dx * size.width;
    if (dx.abs() >= size.width) {
      _clip.layer = null;
      return;
    }
    // Both endpoints are opaque. Layers outside their translated rectangles
    // can be rejected before composing the live backdrop effects.
    final exposed = Rect.fromLTRB(
      dx > 0 ? dx : 0,
      0,
      dx < 0 ? size.width + dx : size.width,
      size.height,
    );
    _clip.layer = context.pushClipRect(
      needsCompositing,
      offset,
      exposed,
      super.paint,
      oldLayer: _clip.layer,
    );
  }
}

/// Retain Material route semantics on Stable and the existing Beta transition
/// theme, while opting glass-heavy Beta pages out of Android route snapshots.
class MestingPageRoute<T> extends MaterialPageRoute<T> {
  MestingPageRoute({
    required super.builder,
    super.settings,
    super.maintainState,
    super.fullscreenDialog,
    super.requestFocus,
  }) : super(allowSnapshotting: !DistributionChannel.isBeta);

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      DistributionChannel.isBeta
      ? nextRoute is BetaContentRoute ||
            nextRoute is MestingPageRoute ||
            nextRoute is PlayerDismissRoute
      : super.canTransitionTo(nextRoute);

  // Keep the reciprocal ordinary-page contract explicit for mixed stacks.
  @override
  bool canTransitionFrom(TransitionRoute<dynamic> previousRoute) =>
      DistributionChannel.isBeta
      ? previousRoute is BetaContentRoute || previousRoute is MestingPageRoute
      : super.canTransitionFrom(previousRoute);

  // Flutter's Material route supplies a delegated builder even when the theme
  // has no delegated transition. Flutter then proxies the previous route's
  // secondary animation to zero, including when that builder returns null.
  // Beta already coordinates both layers in BetaPageMotion; advertising no
  // delegate preserves the real secondary animation for every route family.
  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      DistributionChannel.isBeta ? null : super.delegatedTransition;
}

/// Only ordinary page pairs share a horizontal parent motion. Player vinyl,
/// avatar zooms, search expansion and modal sheets own their special underlay;
/// feeding those into the parent slide would change their approved entry.
class BetaContentRoute<T> extends PageRouteBuilder<T> {
  BetaContentRoute({
    required super.pageBuilder,
    required super.transitionsBuilder,
    super.settings,
    super.allowSnapshotting = false,
    super.transitionDuration = const Duration(milliseconds: 360),
    super.reverseTransitionDuration = const Duration(milliseconds: 320),
  });
  bool _sharedParentMotion = false;

  /// Production platform selection is above the root shell. A standalone
  /// Material route in an embed or test does not translate with this route.
  bool get hasSharedParentMotion => _sharedParentMotion;

  @override
  Duration get transitionDuration {
    final full = super.transitionDuration;
    final context = navigator?.context;
    return full == Duration.zero || context == null
        ? full
        : PlayerMotionPolicy.durationOf(
            context,
            isWindowsDesktop ? desktopPageEntrance : full,
          );
  }

  @override
  Duration get reverseTransitionDuration {
    final full = super.reverseTransitionDuration;
    final context = navigator?.context;
    return full == Duration.zero || context == null
        ? full
        : PlayerMotionPolicy.durationOf(
            context,
            isWindowsDesktop ? desktopPageExit : full,
          );
  }

  @override
  void didChangePrevious(Route<dynamic>? previousRoute) {
    _sharedParentMotion =
        previousRoute is BetaContentRoute &&
        previousRoute.canTransitionTo(this);
    super.didChangePrevious(previousRoute);
  }

  @override
  bool canTransitionTo(TransitionRoute<dynamic> nextRoute) =>
      nextRoute is BetaContentRoute ||
      nextRoute is MestingPageRoute ||
      (DistributionChannel.isBeta && nextRoute is PlayerDismissRoute);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    // Navigator updates a declarative Route's settings while retaining its
    // State. A constructor closure captures the FIRST page forever, including
    // a StatefulNavigationShell with its original tab index. Read the latest
    // Page instead, as GoRouter's own CustomTransitionPage route does.
    final page = settings;
    if (page is BetaRootTransitionPage) return page.child;
    if (page is BetaContentTransitionPage) return page.child;
    return super.buildPage(context, animation, secondaryAnimation);
  }
}
