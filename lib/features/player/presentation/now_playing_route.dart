import 'dart:ui';
import 'package:flutter/material.dart';
import '../../../shared/widgets/retained_page_translation.dart';
import '../../../core/platform/distribution_channel.dart';
import '../../../shared/widgets/beta_edge_back.dart';
import '../../experience/presentation/player_dismiss_motion.dart';
import '../../themes/glass_interaction.dart';
import '../../themes/glass_rendering_mode.dart';
import 'now_playing_transition.dart';

class NowPlayingTransitionPage extends Page<void> {
  const NowPlayingTransitionPage({required this.child, super.key});

  final Widget child;

  @override
  Route<void> createRoute(BuildContext context) {
    late final _NowPlayingRoute route;
    route = _NowPlayingRoute(
      settings: this,
      // Beta keeps both live surfaces in the scene. Its delegated transition
      // clips the previous route to the part exposed by the sliding player.
      // Stable keeps its coordinated vinyl and underlay transition.
      allowSnapshotting: !DistributionChannel.isBeta,
      opaque: false,
      transitionDuration: DistributionChannel.isBeta
          ? PlayerMotionPolicy.durationOf(context, nowPlayingTransitionDuration)
          : nowPlayingTransitionDuration,
      reverseTransitionDuration: DistributionChannel.isBeta
          ? PlayerMotionPolicy.durationOf(
              context,
              nowPlayingReverseTransitionDuration,
            )
          : nowPlayingReverseTransitionDuration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          DistributionChannel.isBeta ? BetaEdgeBack(child: child) : child,
      // The player animates its vinyl and chrome from the route animation.
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          DistributionChannel.isBeta
          ? GlassTransitionActivity(
              animation: animation,
              // Cull the part still below the screen while retaining the
              // live vinyl flight and the underlying playback chrome.
              child: ClipRect(
                child: RetainedPageTranslation(
                  motion: Listenable.merge([
                    animation,
                    route.playerDismissMotion,
                  ]),
                  fraction: () => Offset(
                    0,
                    _playerTopFraction(animation, route.playerDismissMotion),
                  ),
                  child: RepaintBoundary(child: child),
                ),
              ),
            )
          : child,
    );
    return route;
  }
}

double _playerTopFraction(
  Animation<double> animation,
  PlayerDismissMotion motion,
) {
  final curve = motion.dragDriven
      ? Curves.linear
      : animation.status == AnimationStatus.reverse
      ? Curves.easeInCubic
      : Curves.easeOutCubic;
  return 1 - curve.transform(animation.value);
}

class _PlayerUnderlayClip extends CustomClipper<Rect> {
  _PlayerUnderlayClip(this.motion, this.edgeOverlap)
    : super(reclip: Listenable.merge([motion.controller, motion]));

  final PlayerDismissMotion motion;
  final double edgeOverlap;

  @override
  Rect getClip(Size size) {
    final fraction = _playerTopFraction(motion.controller, motion);
    if (fraction <= 0) return Rect.zero;
    // Keep one extra physical pixel under the moving edge so hard clipping
    // cannot expose a seam when its translated edge lands between pixels.
    final height = (size.height * fraction + edgeOverlap).clamp(
      0.0,
      size.height,
    );
    return Rect.fromLTWH(0, 0, size.width, height);
  }

  @override
  bool shouldReclip(_PlayerUnderlayClip oldClipper) =>
      motion != oldClipper.motion || edgeOverlap != oldClipper.edgeOverlap;
}

class _NowPlayingRoute extends PageRouteBuilder<void>
    implements PlayerDismissRoute {
  _NowPlayingRoute({
    required super.pageBuilder,
    required super.transitionsBuilder,
    required super.transitionDuration,
    required super.reverseTransitionDuration,
    required super.opaque,
    required super.allowSnapshotting,
    super.settings,
  });

  @override
  late final PlayerDismissMotion playerDismissMotion;

  @override
  void install() {
    super.install();
    playerDismissMotion = PlayerDismissMotion(controller!);
  }

  @override
  bool didPop(void result) {
    playerDismissMotion.markPopped();
    return super.didPop(result);
  }

  @override
  void dispose() {
    playerDismissMotion.dispose();
    super.dispose();
  }

  @override
  DelegatedTransitionBuilder get delegatedTransition =>
      (context, animation, secondaryAnimation, allowSnapshotting, child) {
        if (child == null) return null;
        // Keep the previous route composited as the player moves. The clip
        // follows the same animation and finger position as the opaque cover.
        if (DistributionChannel.isBeta) {
          return ClipRect(
            key: const ValueKey('beta-player-underlay-clip'),
            clipper: _PlayerUnderlayClip(
              playerDismissMotion,
              1 / MediaQuery.devicePixelRatioOf(context),
            ),
            child: child,
          );
        }
        return AnimatedBuilder(
          animation: secondaryAnimation,
          child: child,
          builder: (context, child) {
            final progress = secondaryAnimation.value;
            return Opacity(
              opacity: nowPlayingUnderlayOpacity(progress),
              child: Transform.translate(
                offset: Offset(0, nowPlayingUnderlayOffset(progress)),
                child: Transform.scale(
                  scale: nowPlayingUnderlayScale(progress),
                  alignment: Alignment.bottomCenter,
                  child: ImageFiltered(
                    imageFilter: ImageFilter.blur(
                      sigmaX: nowPlayingUnderlayBlurSigma(progress),
                      sigmaY: nowPlayingUnderlayBlurSigma(progress),
                    ),
                    child: child,
                  ),
                ),
              ),
            );
          },
        );
      };
}
