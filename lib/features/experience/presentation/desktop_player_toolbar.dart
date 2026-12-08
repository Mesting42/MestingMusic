import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/windows/desktop_glass.dart';
import '../../../app/windows/desktop_window_chrome.dart';
import '../../../app/windows/windows_playback_bar.dart';
import 'player_output_dialog.dart';

/// Share the player controls across the desktop player and both room stages.
class DesktopPlayerToolbar extends ConsumerWidget {
  const DesktopPlayerToolbar({
    required this.onBack,
    required this.onFullscreenLyrics,
    required this.ink,
    required this.wide,
    this.room = false,
    this.backIcon = CupertinoIcons.xmark,
    this.roomMenu,
    super.key,
  });

  final VoidCallback onBack, onFullscreenLyrics;
  final Widget? roomMenu;
  final Color ink;
  final bool wide, room;
  final IconData backIcon;

  Widget _action(
    String label,
    IconData glyph,
    VoidCallback? action, {
    Offset iconOffset = Offset.zero,
  }) => IconButton(
    tooltip: label,
    onPressed: action,
    style: IconButton.styleFrom(
      backgroundColor: Colors.transparent,
      foregroundColor: ink,
      disabledForegroundColor: ink.withValues(alpha: .36),
      overlayColor: ink.withValues(alpha: .10),
      fixedSize: const Size.square(38),
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      padding: EdgeInsets.zero,
    ),
    icon: Transform.translate(offset: iconOffset, child: Icon(glyph, size: 21)),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) => Stack(
    alignment: Alignment.center,
    children: [
      if (room && wide)
        IgnorePointer(
          child: Text(
            '一起听',
            style: TextStyle(color: ink, fontWeight: FontWeight.w600),
          ),
        ),
      Row(
        children: [
          if (!DesktopWindowChrome.usesWindowsButtons(context))
            SizedBox(
              width: DesktopWindowChrome.playerToolbarLeadingInsetOf(context),
            ),
          DesktopGlass.playerControl(
            key: const ValueKey('desktop-player-actions'),
            radius: 21,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _action(room ? '返回房间上一页' : '返回浏览', backIcon, onBack),
                  _action(
                    '全屏歌词',
                    Icons.picture_in_picture_alt_rounded,
                    onFullscreenLyrics,
                  ),
                ],
              ),
            ),
          ),
          const Spacer(),
          DesktopGlass.playerControl(
            child: SizedBox(
              height: 42,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (wide) ...[
                    if (room) const SizedBox(width: 4),
                    _action(
                      '音频输出',
                      Icons.airplay_rounded,
                      () => showPlayerOutputDialog(context, ref),
                      iconOffset: const Offset(4, 0),
                    ),
                    VerticalDivider(
                      width: 16,
                      indent: 10,
                      endIndent: 10,
                      color: ink.withValues(alpha: .28),
                    ),
                    SizedBox(
                      width: 190,
                      child: WindowsVolumeControl(
                        ink: ink,
                        speakerOffset: room ? const Offset(0, -1) : Offset.zero,
                      ),
                    ),
                  ] else ...[
                    _action(
                      '音频输出',
                      Icons.airplay_rounded,
                      () => showPlayerOutputDialog(context, ref),
                      iconOffset: const Offset(4, 0),
                    ),
                    WindowsVolumeControl(compact: true, ink: ink),
                  ],
                ],
              ),
            ),
          ),
          if (roomMenu != null) ...[const SizedBox(width: 8), roomMenu!],
          SizedBox(width: DesktopWindowChrome.toolbarTrailingInsetOf(context)),
        ],
      ),
    ],
  );
}
