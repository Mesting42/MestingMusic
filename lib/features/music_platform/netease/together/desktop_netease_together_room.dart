import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/windows/windows_playback_bar.dart';
import '../../../../core/audio/playback_providers.dart';
import '../../../../shared/widgets/music_notice.dart';
import '../../../../shared/widgets/track_artwork.dart';
import '../../../experience/presentation/beta_now_playing_page.dart';
import '../../../experience/presentation/immersive_lyrics.dart';
import '../../../experience/presentation/player_album_backdrop.dart';
import '../../../experience/presentation/player_surface_theme.dart';
import '../../../player/presentation/now_playing_route.dart';
import '../../../themes/glass_rendering_mode.dart';
import 'netease_together_controller.dart';
import 'netease_together_panel.dart';
import 'together_room_members.dart';

/// Accept directly from the foreground banner or private message. The route
/// beneath the room remains the same one the listener was using.
Future<void> acceptDesktopNeteaseTogetherInvitation(
  BuildContext context,
  WidgetRef ref,
  String invitation,
) async {
  final controller = ref.read(neteaseTogetherControllerProvider);
  if (controller == null) return;
  final joined = await controller.acceptInvitation(invitation);
  if (!context.mounted || !controller.current) return;
  if (!joined) {
    showMusicNotice(
      context,
      icon: CupertinoIcons.exclamationmark_circle,
      title: '暂时无法加入一起听',
      message: controller.error ?? '请确认邀请仍有效后重试。',
    );
    return;
  }
  await showDesktopNeteaseListeningDialog(context);
}

/// Closing this route only dismisses its controls. The application controller
/// continues to own room playback independently of the navigation stack.
Future<void> showDesktopNeteaseTogetherRoom(
  BuildContext context,
  WidgetRef ref,
) async {
  final controller = ref.read(neteaseTogetherControllerProvider);
  if (controller?.active != true) {
    await showNeteaseTogetherPanel(context);
    return;
  }
  await showDesktopNeteaseListeningDialog(context);
}

Future<void> showDesktopNeteaseListeningDialog(BuildContext context) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final themes = InheritedTheme.capture(from: context, to: navigator.context);
  // A non-opaque page keeps dialog dismissal and lets the root navigator
  // transfer the artwork to the full player and back.
  await navigator.push<void>(
    PageRouteBuilder(
      opaque: false,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.black54,
      allowSnapshotting: false,
      transitionDuration: PlayerMotionPolicy.durationOf(
        context,
        const Duration(milliseconds: 180),
      ),
      reverseTransitionDuration: PlayerMotionPolicy.durationOf(
        context,
        const Duration(milliseconds: 160),
      ),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
      pageBuilder: (_, _, _) => themes.wrap(
        const Dialog(
          key: ValueKey('desktop-together-room-dialog'),
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: EdgeInsets.all(18),
          child: _DesktopListeningRoom(),
        ),
      ),
    ),
  );
}

class _DesktopListeningRoom extends ConsumerWidget {
  const _DesktopListeningRoom();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.watch(neteaseTogetherControllerProvider);
    final track = ref.watch(currentTrackProvider);
    final theme = playerAppearanceTheme(
      Theme.of(context),
      PlayerSurfaceAppearance.dark,
    );
    void close() => Navigator.of(context).pop();
    void expand() {
      if (ModalRoute.isCurrentOf(context) != true) return;
      // Push above the dialog so Back restores it without opening a new room.
      final navigator = Navigator.of(context, rootNavigator: true);
      final panel = context.findRenderObject();
      final overlay = navigator.overlay?.context.findRenderObject();
      final bounds = panel is RenderBox && panel.hasSize && overlay is RenderBox
          ? panel.localToGlobal(Offset.zero, ancestor: overlay) & panel.size
          : null;
      navigator.push<void>(
        NowPlayingTransitionPage(
          desktopExpansionFrom: bounds,
          child: const BetaNowPlayingPage(desktopTogetherRoom: true),
        ).createRoute(context),
      );
    }

    return Theme(
      data: theme,
      child: Material(
        color: const Color(0xff181b24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: Color(0x42ffffff)),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: 880,
          child: Stack(
            children: [
              Positioned.fill(
                child: ExcludeSemantics(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      PlayerAlbumBackdrop(track: track),
                      const ColoredBox(color: Color(0xa2191d26)),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(26, 16, 26, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  spacing: 10,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: Text(
                            '一起听',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                              fontSize: 23,
                            ),
                          ),
                        ),
                        if (controller != null) ...[
                          Flexible(
                            flex: 2,
                            child: Align(
                              alignment: AlignmentDirectional.centerEnd,
                              child: SizedBox(
                                width: 156,
                                child: TogetherPlaybackPresence(
                                  controller: controller,
                                  size: 29,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: '展开一起听',
                            onPressed: expand,
                            icon: const Icon(
                              Icons.open_in_full_rounded,
                              size: 17,
                            ),
                          ),
                        ],
                        IconButton(
                          tooltip: '关闭房间小窗',
                          onPressed: close,
                          icon: const Icon(CupertinoIcons.xmark, size: 18),
                        ),
                      ],
                    ),
                    LayoutBuilder(
                      builder: (context, bounds) {
                        final wide = bounds.maxWidth >= 460;
                        final side = (MediaQuery.sizeOf(context).height * .34)
                            .clamp(105.0, wide ? 280.0 : 160.0);
                        final cover = ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: TrackArtwork(
                            track: track,
                            width: side,
                            height: side,
                          ),
                        );
                        final song = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          spacing: 4,
                          children: [
                            DesktopTogetherCover(
                              trackId: track.id,
                              child: cover,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              track.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                                fontSize: 19,
                              ),
                            ),
                            Text(
                              track.artist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ],
                        );
                        const lyrics = ImmersiveLyrics(
                          key: ValueKey('desktop-together-mini-lyrics'),
                          referenceDesign: true,
                          desktopEditorial: true,
                          blurInactiveLines: false,
                        );
                        return Row(
                          spacing: wide ? 34 : 14,
                          children: [
                            Expanded(flex: 4, child: song),
                            Expanded(
                              flex: 5,
                              child: SizedBox(height: side, child: lyrics),
                            ),
                          ],
                        );
                      },
                    ),
                    const WindowsSeekBar(ink: Colors.white, smallThumb: true),
                    const Center(
                      child: WindowsTransport(
                        ink: Colors.white,
                        accent: Color(0xff8dbaff),
                        compact: true,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
