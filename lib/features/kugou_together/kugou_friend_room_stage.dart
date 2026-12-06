import '../experience/presentation/desktop_player_layout.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../shared/widgets/beta_edge_back.dart';
import '../../shared/widgets/beta_music_chrome_scope.dart';
import '../music_platform/presentation/platform_design.dart';
import '../themes/glass_rendering_mode.dart';
import 'kugou_friend_room_motion.dart';

/// The live stage fills its own viewport behind the status bar. Chat owns
/// the keyboard inset so the stage keeps the same geometry while typing.
class KugouFriendRoomFrame extends StatelessWidget {
  const KugouFriendRoomFrame({
    required this.background,
    required this.child,
    super.key,
  });
  final Widget background, child;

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
              child: Scaffold(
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
  desktopLyrics,
  desktopActions,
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
    this.desktopLyrics,
    this.desktopActions,
    super.key,
  });

  final KugouRoomMotion motion;
  final Widget header, members, status, artwork, lyrics, song, compactSong;
  final Widget playbackDock;
  final Widget? desktopLyrics, desktopActions;

  static bool fitsDesktop(BoxConstraints constraints) =>
      constraints.maxWidth >= 960 && constraints.maxHeight >= 590;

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
          desktop: desktopLyrics != null,
        ),
        children:
            [
                  SizedBox(height: 52, child: header),
                  SizedBox(
                    key: const ValueKey('kugou-room-members'),
                    height: 90,
                    child: members,
                  ),
                  status,
                  artwork,
                  _FittedRoomLyrics(child: lyrics),
                  song,
                  compactSong,
                  playbackDock,
                  desktopLyrics,
                  desktopActions,
                ].indexed
                .where((entry) => entry.$2 != null)
                .map(
                  (entry) => LayoutId(
                    id: _StageSlot.values[entry.$1],
                    child: AnimatedBuilder(
                      animation: motion,
                      child: RepaintBoundary(child: entry.$2!),
                      builder: (context, child) {
                        final t = motion.value.clamp(0.0, 1.0);
                        final slot = _StageSlot.values[entry.$1];
                        final moving =
                            slot == _StageSlot.artwork ||
                            slot == _StageSlot.lyrics && desktopLyrics == null;
                        final opacity = moving
                            ? PlayerMotionPolicy.disabledOf(context)
                                  ? (2 * t - 1).abs()
                                  : 1.0
                            : slot == _StageSlot.chatSong ||
                                  slot == _StageSlot.lyrics
                            ? ((t - .25) / .75).clamp(0.0, 1.0)
                            : (1 - t * 2).clamp(0.0, 1.0);
                        return ExcludeSemantics(
                          excluding: opacity <= 0,
                          child: IgnorePointer(
                            ignoring: opacity <= 0,
                            child: Opacity(opacity: opacity, child: child),
                          ),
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
    required this.desktop,
    required this.lyricHeight,
  }) : super(relayout: motion);
  final KugouRoomMotion motion;
  final bool reduced;
  final double lyricHeight;
  final bool desktop;

  @override
  void performLayout(Size size) {
    if (desktop) {
      _layoutDesktop(size);
      return;
    }
    final width = (size.width - 32).clamp(0.0, size.width);
    final fullWidth = BoxConstraints.tightFor(width: width);
    final header = layoutChild(_StageSlot.header, fullWidth);
    final members = layoutChild(
      _StageSlot.members,
      fullWidth.copyWith(maxHeight: size.height < 730 ? 70 : 90),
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
    final side = math.min(
      math.min(width * .66, 260.0),
      math.max(0.0, freeHeight - lyricSlot - 8),
    );
    final art = layoutChild(
      _StageSlot.artwork,
      BoxConstraints.tight(Size(side * 1.34, side)),
    );
    final gap = math.max(0.0, (freeHeight - art.height - lyricSlot) / 3);
    final artY = stageTop + math.min(20.0, gap);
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

  void _layoutDesktop(Size size) {
    final right = size.width * .515;
    final leftWidth = (size.width * .33).clamp(300.0, 540.0);
    final margin = ((right - leftWidth) * .5).clamp(32.0, 320.0);
    final left = BoxConstraints.tightFor(width: leftWidth);
    final rightInset = (size.width * .036).clamp(28.0, 64.0);
    final rightWidth = size.width - right - rightInset;
    final spacing = ((size.height - 630) / 394).clamp(0.0, 1.0);
    final header = layoutChild(
      _StageSlot.header,
      BoxConstraints.tightFor(width: size.width - 32),
    );
    final members = layoutChild(
      _StageSlot.members,
      left.copyWith(maxHeight: 62 + 28 * spacing),
    );
    final status = layoutChild(_StageSlot.status, left);
    final song = layoutChild(_StageSlot.song, left);
    final dock = layoutChild(_StageSlot.dock, left);
    final membersTop = header.height + 12 + 28 * spacing;
    final artGap = 7 + 8 * spacing;
    final artworkTop = membersTop + members.height + status.height + artGap;
    final songGap = 12 + 8 * spacing;
    const dockGap = 8.0;
    final bottomInset = (size.height * .052).clamp(20.0, 64.0);
    final artworkBudget =
        size.height -
        artworkTop -
        songGap -
        song.height -
        dockGap -
        dock.height -
        bottomInset;
    final side = math.max(0.0, math.min(leftWidth / 1.34, artworkBudget));
    // Keep the members, artwork and transport together when the cover has
    // reached its width limit. Center their block in the extra stage height.
    final remaining = math.max(0.0, artworkBudget - side);
    final membersY = membersTop + remaining / 2;
    final statusY = membersY + members.height;
    final artworkY = artworkTop + remaining / 2;
    final art = layoutChild(
      _StageSlot.artwork,
      BoxConstraints.tight(Size(side * 1.34, side)),
    );
    final artworkX = margin + (leftWidth - art.width) / 2;
    // The visible record extends right of the square sleeve. Align the
    // participants to the sleeve itself so the disc cannot pull them right.
    final membersX = artworkX + (side - leftWidth) / 2;
    final songY = artworkY + art.height + songGap;
    final dockY = songY + song.height + dockGap;
    final compactWidth = math.min(size.width * .55, 680.0);
    final compact = BoxConstraints.tightFor(width: compactWidth);
    final chatSong = layoutChild(_StageSlot.chatSong, compact);
    final lyric = layoutChild(_StageSlot.lyrics, compact);
    final chatLyricY = math.max(96.0, chatSong.height + 24);
    motion.reportHeaderExtent(math.max(196.0, chatLyricY + lyric.height + 14));

    final lyricTop = header.height + 22 + 46 * spacing;
    layoutChild(
      _StageSlot.desktopLyrics,
      BoxConstraints.tight(Size(rightWidth, size.height - lyricTop - 82)),
    );
    positionChild(_StageSlot.desktopLyrics, Offset(right, lyricTop));
    if (hasChild(_StageSlot.desktopActions)) {
      final actions = layoutChild(
        _StageSlot.desktopActions,
        BoxConstraints.loose(Size(rightWidth, 56)),
      );
      positionChild(
        _StageSlot.desktopActions,
        Offset(
          size.width - actions.width - DesktopPlayerLayout.detailRightInset,
          size.height - actions.height - DesktopPlayerLayout.detailBottomInset,
        ),
      );
    }
    positionChild(_StageSlot.header, const Offset(16, 0));
    positionChild(_StageSlot.members, Offset(membersX, membersY));
    positionChild(_StageSlot.status, Offset(membersX, statusY));
    positionChild(_StageSlot.song, Offset(margin, songY));
    positionChild(_StageSlot.dock, Offset(margin, dockY));
    final chatX = (size.width - compactWidth) / 2;
    positionChild(_StageSlot.chatSong, Offset(chatX, 12));
    positionChild(_StageSlot.lyrics, Offset(chatX, chatLyricY));
    // Move the same record into the chat header and keep the lyrics scroller
    // mounted, so returning from chat restores the previous scroll position.
    final t = motion.value.clamp(0.0, 1.0);
    positionChild(
      _StageSlot.artwork,
      Offset.lerp(
        Offset(artworkX, artworkY),
        Offset(size.width - 34 - art.height * .89, -art.height * .54),
        reduced ? (t < .5 ? 0 : 1) : t,
      )!,
    );
  }

  @override
  bool shouldRelayout(_RoomStageDelegate oldDelegate) =>
      oldDelegate.motion != motion ||
      oldDelegate.reduced != reduced ||
      oldDelegate.lyricHeight != lyricHeight ||
      oldDelegate.desktop != desktop;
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
