import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../core/platform/windows_desktop.dart';
import '../../shared/widgets/artwork_image.dart';
import '../../shared/widgets/liquid_glass_sheet.dart';
import '../../shared/widgets/artwork_loading_motion.dart';
import '../../shared/widgets/music_skeleton.dart';
import 'kugou_friend_listen_controller.dart';
import 'together_models.dart';
import '../queue/presentation/kugou_queue_history_view.dart';
import '../queue/presentation/playback_mode_button.dart';

/// The shared room list owns song selection. It never replaces the local queue
/// first, so a rejected or stale room write cannot diverge the participants.
Future<void> showKugouFriendQueueSheet(
  BuildContext context,
  KugouFriendListenController controller,
) => showLiquidGlassBottomSheet<void>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  isScrollControlled: true,
  sheetAnimationStyle: isWindowsDesktop
      ? AnimationStyle(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 250),
          reverseDuration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 190),
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        )
      : null,
  // Let the tab own vertical gestures even when its list is too short to scroll.
  // The header button and system Back still close the sheet.
  enableDrag: false,
  retainInteractiveContent: true,
  builder: (_) => _FriendQueueSheet(controller),
);

class _FriendQueueSheet extends StatefulWidget {
  const _FriendQueueSheet(this.controller);
  final KugouFriendListenController controller;
  @override
  State<_FriendQueueSheet> createState() => _FriendQueueSheetState();
}

class _FriendQueueSheetState extends State<_FriendQueueSheet> {
  int _tab = 0;
  bool _editing = false;
  late bool _initialRefresh;

  @override
  void initState() {
    super.initState();
    _initialRefresh = widget.controller.songs.isEmpty;
    // A confirmed queue is already observed through room polling. Reopening
    // the sheet should not start a second request or change its scroll layout.
    if (!_initialRefresh) return;
    // Opening the sheet builds before the underlying room has finished its
    // frame. Refresh may notify that room synchronously, so defer it a frame.
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await widget.controller.refreshPlaylist();
      if (mounted) setState(() => _initialRefresh = false);
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final songs = controller.songs;
      final displayedVersion = controller.playlistVersion;
      final current = controller.playback.current;
      final playing = current == null ? null : TogetherSong.fromTrack(current);
      return SizedBox(
        height: MediaQuery.sizeOf(context).height * .65,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '一起听待播列表（${songs.length}）',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (!isWindowsDesktop)
                    IconButton(
                      tooltip: '收起播放列表',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    ),
                ],
              ),
            ),
            if (controller.error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(controller.error),
              ),
            if (_tab != 3)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: KugouQueueHistoryTabs(
                  selected: _tab,
                  onChanged: (value) => setState(() => _tab = value),
                ),
              ),
            Expanded(
              child: _tab != 0
                  ? KugouQueueHistoryView(
                      playlists: _tab == 2,
                      recent: _tab == 3,
                      localQueueActions: false,
                      onSong: (track, {playAll, collection}) =>
                          controller.queueHistorySong(track, playAll: playAll),
                    )
                  : songs.isEmpty
                  ? controller.busy || _initialRefresh
                        ? LayoutBuilder(
                            builder: (context, constraints) =>
                                MusicSkeletonLoading(
                                  label: '待播列表',
                                  onRetry: () =>
                                      unawaited(controller.refreshPlaylist()),
                                  child: ArtworkLoadingScope(
                                    child: MusicSkeletonRows(
                                      count: (constraints.maxHeight / 74)
                                          .floor()
                                          .clamp(1, 6),
                                    ),
                                  ),
                                ),
                          )
                        : const Center(child: Text('暂时没有待播歌曲'))
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(8, 8, 8, 24),
                      itemCount: songs.length,
                      itemBuilder: (context, index) {
                        final song = songs[index];
                        final selected =
                            playing != null &&
                            song.matches(playing.hash, playing.mixId);
                        return ListTile(
                          key: ValueKey(
                            'kugou-room-song-${song.hash}:${song.mixId}',
                          ),
                          selected: selected,
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: ArtworkImage(
                              uri: song.track.coverAsset,
                              width: 48,
                              height: 48,
                            ),
                          ),
                          title: Text(
                            song.track.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            song.track.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: _editing
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (index > 0)
                                      IconButton(
                                        tooltip: '上移',
                                        icon: const Icon(
                                          CupertinoIcons.chevron_up,
                                        ),
                                        onPressed: controller.busy
                                            ? null
                                            : () {
                                                unawaited(
                                                  controller.editPlaylist(
                                                    songs[index - 1],
                                                    after: song,
                                                    displayedVersion:
                                                        displayedVersion,
                                                  ),
                                                );
                                              },
                                      ),
                                    if (index + 1 < songs.length)
                                      IconButton(
                                        tooltip: '下移',
                                        icon: const Icon(
                                          CupertinoIcons.chevron_down,
                                        ),
                                        onPressed: controller.busy
                                            ? null
                                            : () {
                                                unawaited(
                                                  controller.editPlaylist(
                                                    song,
                                                    after: songs[index + 1],
                                                    displayedVersion:
                                                        displayedVersion,
                                                  ),
                                                );
                                              },
                                      ),
                                    IconButton(
                                      tooltip: '移除',
                                      icon: const Icon(
                                        CupertinoIcons.minus_circle,
                                      ),
                                      onPressed: controller.busy
                                          ? null
                                          : () {
                                              unawaited(
                                                controller.editPlaylist(
                                                  song,
                                                  displayedVersion:
                                                      displayedVersion,
                                                ),
                                              );
                                            },
                                    ),
                                  ],
                                )
                              : selected
                              ? const Icon(Icons.graphic_eq_rounded)
                              : null,
                          onTap:
                              controller.busy ||
                                  controller.room == null ||
                                  _editing
                              ? null
                              : () => unawaited(controller.selectSong(song)),
                        );
                      },
                    ),
            ),
            if (_tab == 0 || _tab == 3)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (_tab == 0)
                      PlaybackModeButton(
                        mode: controller.roomPlaybackMode,
                        compact: true,
                        choices: controller.availableRoomModes,
                        onSelected: (mode) =>
                            unawaited(controller.setRoomMode(mode)),
                      ),
                    if (_tab == 0) ...[
                      TextButton(
                        style: TextButton.styleFrom(
                          textStyle: Theme.of(
                            context,
                          ).textTheme.labelLarge?.copyWith(fontSize: 17),
                        ),
                        onPressed: () => setState(() => _editing = !_editing),
                        child: Text(_editing ? '完成' : '编辑'),
                      ),
                    ],
                    if (_tab == 0 || _tab == 3)
                      TextButton(
                        style: TextButton.styleFrom(
                          textStyle: Theme.of(
                            context,
                          ).textTheme.labelLarge?.copyWith(fontSize: 17),
                        ),
                        onPressed: () =>
                            setState(() => _tab = _tab == 3 ? 0 : 3),
                        child: Text(_tab == 3 ? '返回待播' : '最近'),
                      ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}
