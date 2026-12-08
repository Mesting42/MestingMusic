import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/widgets/beta_edge_back.dart';
import '../../shared/widgets/beta_music_chrome_scope.dart';
import '../music_platform/presentation/platform_design.dart';
import '../themes/glass_rendering_mode.dart';
import 'kugou_friend_room_motion.dart';

const kugouFriendRoomSurface = Color(0xff151821);

/// The live stage fills its own viewport behind the status bar. Chat owns
/// the keyboard inset so the stage keeps the same geometry while typing.
class KugouFriendRoomFrame extends StatelessWidget {
  const KugouFriendRoomFrame({
    required this.background,
    required this.child,
    this.onDismiss,
    super.key,
  });
  final Widget background, child;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final application = Theme.of(context);
    final scheme = application.brightness == Brightness.dark
        ? application.colorScheme
        : ColorScheme.fromSeed(
            seedColor: const Color(0xff469fff),
            brightness: Brightness.dark,
          );
    // The artwork player has its own contrast, independent of the shell.
    return BetaMusicChromeCover(
      child: Theme(
        data: application.copyWith(
          brightness: Brightness.dark,
          colorScheme: scheme,
          textTheme: application.textTheme.apply(
            bodyColor: scheme.onSurface,
            displayColor: scheme.onSurface,
          ),
        ),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: PlatformStyle(
            artworkReadiness: false,
            child: BetaEdgeBack(
              onBack: onDismiss,
              child: Scaffold(
                backgroundColor: kugouFriendRoomSurface,
                resizeToAvoidBottomInset: false,
                body: Stack(
                  fit: StackFit.expand,
                  children: [
                    background,
                    SafeArea(top: false, child: child),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum _StageSlot {
  header,
  members,
  status,
  artwork,
  lyrics,
  song,
  chatSong,
  dock,
}

/// Stable children for the normal room and compact chat header. The delegate
/// moves their existing render boxes; unchanged constraints reuse child layout.
/// Opening chat never remounts artwork or resets the active lyric/particle state.
class KugouFriendRoomStage extends StatelessWidget {
  const KugouFriendRoomStage({
    required this.motion,
    required this.header,
    required this.members,
    required this.status,
    required this.artwork,
    required this.lyrics,
    required this.song,
    required this.compactSong,
    required this.playbackDock,
    super.key,
  });

  final KugouRoomMotion motion;
  final Widget header, members, status, artwork, lyrics, song, compactSong;
  final Widget playbackDock;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: SafeArea(
      bottom: false,
      child: CustomMultiChildLayout(
        key: const ValueKey('kugou-room-stage'),
        delegate: _RoomStageDelegate(
          motion,
          reduced: PlayerMotionPolicy.disabledOf(context),
          lyricHeight: MediaQuery.textScalerOf(context).scale(22) * 3 + 34,
        ),
        children:
            [
                  SizedBox(height: 52, child: header),
                  SizedBox(height: 90, child: members),
                  status,
                  artwork,
                  _FittedRoomLyrics(child: lyrics),
                  song,
                  compactSong,
                  playbackDock,
                ].indexed
                .map(
                  (entry) => LayoutId(
                    id: _StageSlot.values[entry.$1],
                    child: AnimatedBuilder(
                      animation: motion,
                      child: RepaintBoundary(child: entry.$2),
                      builder: (context, child) {
                        final t = motion.value.clamp(0.0, 1.0);
                        final moving = entry.$1 == 3 || entry.$1 == 4;
                        final opacity = moving
                            ? PlayerMotionPolicy.disabledOf(context)
                                  ? (2 * t - 1).abs()
                                  : 1.0
                            : entry.$1 == 6
                            ? ((t - .25) / .75).clamp(0.0, 1.0)
                            : (1 - t * 2).clamp(0.0, 1.0);
                        // Opacity alone keeps hit testing active. The invisible
                        // compact song sits over the top-left return button in
                        // the normal stage; let touches reach the visible slot.
                        return IgnorePointer(
                          ignoring: opacity == 0,
                          child: Opacity(opacity: opacity, child: child),
                        );
                      },
                    ),
                  ),
                )
                .toList(growable: false),
      ),
    ),
  );
}

class _RoomStageDelegate extends MultiChildLayoutDelegate {
  _RoomStageDelegate(
    this.motion, {
    required this.reduced,
    required this.lyricHeight,
  }) : super(relayout: motion);
  final KugouRoomMotion motion;
  final bool reduced;
  final double lyricHeight;

  @override
  void performLayout(Size size) {
    final width = (size.width - 32).clamp(0.0, size.width);
    final fullWidth = BoxConstraints.tightFor(width: width);
    final header = layoutChild(_StageSlot.header, fullWidth);
    final members = layoutChild(
      _StageSlot.members,
      fullWidth.copyWith(maxHeight: size.height < 730 ? 62 : 80),
    );
    final status = layoutChild(_StageSlot.status, fullWidth);
    final song = layoutChild(_StageSlot.song, fullWidth);
    final chatSong = layoutChild(
      _StageSlot.chatSong,
      BoxConstraints.tightFor(width: width * .7),
    );
    final dock = layoutChild(_StageSlot.dock, fullWidth);
    final dockY = size.height - dock.height;
    final songY = dockY - song.height - 4;
    final statusY = header.height + members.height;
    final stageTop = statusY + status.height;
    // The sleeve and disc keep their frame across lyric changes. Wrap and
    // fit the text within its own viewport, even at large text sizes.
    final freeHeight = math.max(0.0, songY - stageTop);
    final lyricSlot = math.min(lyricHeight, freeHeight * .48);
    final lyric = layoutChild(
      _StageSlot.lyrics,
      fullWidth.copyWith(maxHeight: lyricSlot),
    );
    final artClearance = math.min(14.0, freeHeight * .08);
    final side = math.min(
      math.min(width * .66, 260.0),
      math.max(0.0, freeHeight - lyricSlot - artClearance),
    );
    final art = layoutChild(
      _StageSlot.artwork,
      BoxConstraints.tight(Size(side * 1.34, side)),
    );
    final gap = math.max(0.0, (freeHeight - art.height - lyricSlot) / 3);
    final artY = stageTop + math.max(artClearance, math.min(20.0, gap));
    final lyricY =
        math.max(artY + art.height, songY - lyricSlot - gap) +
        (lyricSlot - lyric.height) / 2;
    final artX = (size.width - art.width) / 2;
    final compactLyricY = math.max(96.0, chatSong.height + 24);
    final compactExtent = compactLyricY + lyric.height + 14;
    motion.reportHeaderExtent(math.max(196.0, compactExtent));

    final t = motion.value.clamp(0.0, 1.0);
    // Reduced motion switches positions while faded instead of traversing the
    // screen, while preserving the same objects and final compact geometry.
    final geometry = reduced ? (t < .5 ? 0.0 : 1.0) : t;
    positionChild(_StageSlot.header, const Offset(16, 0));
    positionChild(_StageSlot.members, Offset(16, header.height));
    positionChild(_StageSlot.status, Offset(16, statusY));
    positionChild(_StageSlot.song, Offset(16, songY));
    positionChild(_StageSlot.dock, Offset(16, dockY));
    positionChild(_StageSlot.chatSong, const Offset(16, 12));

    // The record keeps its size. Moving most of it above the viewport leaves
    // the existing disc peeking from the upper-right, as the sleeve fades.
    final compactArtX = size.width - 34 - art.height * .89;
    final compactArtY = -art.height * .54;
    positionChild(
      _StageSlot.artwork,
      Offset(
        artX + (compactArtX - artX) * geometry,
        artY + (compactArtY - artY) * geometry,
      ),
    );
    positionChild(
      _StageSlot.lyrics,
      Offset(16, lyricY + (compactLyricY - lyricY) * geometry),
    );
  }

  @override
  bool shouldRelayout(_RoomStageDelegate oldDelegate) =>
      oldDelegate.motion != motion ||
      oldDelegate.reduced != reduced ||
      oldDelegate.lyricHeight != lyricHeight;
}

/// A very long wrapped line scales only within its reserved area. It never
/// shifts the rest of the player or turns the stage into a scrolling page.
class _FittedRoomLyrics extends StatelessWidget {
  const _FittedRoomLyrics({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(width: bounds.maxWidth, child: child),
    ),
  );
}
