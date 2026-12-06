import 'dart:ui';
import 'package:flutter/material.dart';
import '../../../core/platform/distribution_channel.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_edge_back.dart';
import '../../experience/presentation/player_dismiss_motion.dart';
import '../../themes/glass_interaction.dart';
import '../../themes/glass_rendering_mode.dart';
import 'now_playing_transition.dart';

/// The mini room and expanded room share this one artwork during navigation.
class DesktopTogetherCover extends StatelessWidget {
  const DesktopTogetherCover({
    required this.trackId,
    required this.child,
    super.key,
  });

  final String trackId;
  final Widget child;

  @override
  Widget build(BuildContext context) => HeroMode(
    enabled: !MediaQuery.disableAnimationsOf(context),
    child: Hero(
      tag: ('desktop-together-cover', trackId),
      createRectTween: (begin, end) => RectTween(begin: begin, end: end),
      child: child,
    ),
  );
}

class NowPlayingTransitionPage extends Page<void> {
  const NowPlayingTransitionPage({
    required this.child,
    this.desktopExpansionFrom,
    super.key,
  });

  final Widget child;
  final Rect? desktopExpansionFrom;

  @override
  Route<void> createRoute(BuildContext context) {
    final desktop = isWindowsDesktop;
    late final _NowPlayingRoute route;
    route = _NowPlayingRoute(
      settings: this,
      // Beta keeps both live surfaces in the scene. Its delegated transition
      // clips the previous route to the part exposed by the sliding player.
      // Stable keeps its coordinated vinyl and underlay transition.
      allowSnapshotting: !DistributionChannel.isBeta,
      opaque: desktop,
      transitionDuration: desktop
          ? PlayerMotionPolicy.durationOf(
              context,
              Duration(milliseconds: desktopExpansionFrom == null ? 270 : 300),
            )
          : DistributionChannel.isBeta
          ? PlayerMotionPolicy.durationOf(context, nowPlayingTransitionDuration)
          : nowPlayingTransitionDuration,
      reverseTransitionDuration: desktop
          ? PlayerMotionPolicy.durationOf(
              context,
              Duration(milliseconds: desktopExpansionFrom == null ? 210 : 260),
            )
          : DistributionChannel.isBeta
          ? PlayerMotionPolicy.durationOf(
              context,
              nowPlayingReverseTransitionDuration,
            )
          : nowPlayingReverseTransitionDuration,
      pageBuilder: (context, animation, secondaryAnimation) =>
          !desktop && DistributionChannel.isBeta
          ? BetaEdgeBack(child: child)
          : child,
      // The player animates its vinyl and chrome from the route animation.
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          desktop
          ? desktopExpansionFrom != null
                ? _DesktopRoomExpansion(
                    animation: animation,
                    origin: desktopExpansionFrom!,
                    child: child,
                  )
                : _DesktopPlayerTransition(animation: animation, child: child)
          : DistributionChannel.isBeta
          ? GlassTransitionActivity(
              animation: animation,
              // Cull the part still below the screen while retaining the
              // live vinyl flight and the underlying playback chrome.
              child: ClipRect(
                child: AnimatedBuilder(
                  animation: Listenable.merge([
                    animation,
                    route.playerDismissMotion,
                  ]),
                  builder: (context, child) {
                    return FractionalTranslation(
                      translation: Offset(
                        0,
                        _playerTopFraction(
                          animation,
                          route.playerDismissMotion,
                        ),
                      ),
                      child: child,
                    );
                  },
                  child: RepaintBoundary(child: child),
                ),
              ),
            )
          : child,
    );
    return route;
  }
}

/// Grow from the actual mini-player bounds while the original dialog remains
/// below the route for the reverse transition.
class _DesktopRoomExpansion extends StatelessWidget {
  const _DesktopRoomExpansion({
    required this.animation,
    required this.origin,
    required this.child,
  });

  final Animation<double> animation;
  final Rect origin;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return LayoutBuilder(
      builder: (context, bounds) {
        final size = bounds.biggest;
        final full = Offset.zero & size;
        return AnimatedBuilder(
          animation: animation,
          child: RepaintBoundary(child: child),
          builder: (context, child) {
            final t = Curves.easeInOutCubic.transform(animation.value);
            final rect = Rect.lerp(origin, full, t)!;
            // Keep the destination laid out at its final size. Only its reveal
            // bounds change, so playback controls and lyrics keep their state.
            final opacity = const Interval(.06, .52).transform(animation.value);
            return Stack(
              clipBehavior: Clip.hardEdge,
              children: [
                Positioned.fromRect(
                  rect: rect,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22 * (1 - t)),
                    child: Opacity(
                      opacity: opacity,
                      child: OverflowBox(
                        minWidth: size.width,
                        maxWidth: size.width,
                        minHeight: size.height,
                        maxHeight: size.height,
                        child: child,
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Keep the browsing page behind the player during both directions. A small
/// scale and slide settle together so the cover never crosses a blank matte.
class _DesktopPlayerTransition extends StatelessWidget {
  const _DesktopPlayerTransition({
    required this.animation,
    required this.child,
  });

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final progress = animation.drive(CurveTween(curve: Curves.easeOutQuint));
    return ClipRect(
      child: FadeTransition(
        opacity: progress,
        child: SlideTransition(
          position: progress.drive(
            Tween(begin: const Offset(0, .022), end: Offset.zero),
          ),
          child: ScaleTransition(
            scale: progress.drive(Tween(begin: .983, end: 1.0)),
            child: RepaintBoundary(child: child),
          ),
        ),
      ),
    );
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
  DelegatedTransitionBuilder? get delegatedTransition => isWindowsDesktop
      ? null
      : (context, animation, secondaryAnimation, allowSnapshotting, child) {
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
