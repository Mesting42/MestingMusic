import '../../music_platform/presentation/song_actions_sheet.dart';
import '../../../shared/widgets/song_list_tools.dart';
import '../../../shared/models/track.dart';
import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import 'queue_track_duration.dart';
import 'playback_mode_button.dart';
import '../../themes/desktop_music_typography.dart';
import '../../themes/music_typography.dart';
import 'kugou_queue_history_view.dart';
import '../../player/presentation/beta_playback_actions.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/music_platform_providers.dart';

/// Shared sheet/player presentation. Never regroup rows into an order different
/// from the handler's authoritative queue, including automatic recommendations.
class BetaPlaybackQueue extends ConsumerStatefulWidget {
  const BetaPlaybackQueue({
    this.immersive = false,
    this.onClose,
    this.bottomClearance = 18,
    super.key,
  });
  final bool immersive;
  final VoidCallback? onClose;

  /// Only the full queue route has floating music chrome. Sheets and the
  /// player's inline queue keep their own existing viewport and safe area.
  final double bottomClearance;
  @override
  ConsumerState<BetaPlaybackQueue> createState() => _BetaPlaybackQueueState();
}

class _BetaPlaybackQueueState extends ConsumerState<BetaPlaybackQueue> {
  List<String>? _dragIds;
  int _tab = 0;
  bool _editing = false;
  @override
  Widget build(BuildContext context) {
    final immersive = widget.immersive;
    final isKugou =
        ref.exists(platformAccountProvider) &&
        ref.watch(platformAccountProvider).value?.platform ==
            MusicPlatform.kugou;
    final tab = isKugou ? _tab : 0;
    final onClose = widget.onClose;
    final handler = ref.watch(audioHandlerProvider);
    final items =
        ref.watch(upcomingQueueProvider).value ?? handler.upcomingQueue;
    final tracks = items
        .map((item) => handler.trackForId(item.id))
        .whereType<Track>()
        .toList(growable: false);
    final currentItem =
        ref.watch(currentMediaItemProvider).value ?? handler.mediaItem.value;
    final currentTrack = currentItem == null
        ? null
        : handler.trackForId(currentItem.id);
    final order =
        ref.watch(playbackOrderProvider).value ?? handler.playbackOrder;
    final colors = Theme.of(context).colorScheme;
    final ink = immersive ? Colors.white : colors.onSurface;
    final muted = immersive ? Colors.white70 : colors.onSurfaceVariant;
    final desktop = isWindowsDesktop;
    final trackTitle =
        (desktop
                ? DesktopMusicTypography.queueTitle
                : const TextStyle(
                    fontSize: MusicTypography.calloutSize,
                    fontWeight: MusicTypography.bodyWeight,
                  ))
            .copyWith(color: ink);
    final trackArtist =
        (desktop
                ? DesktopMusicTypography.detail
                : const TextStyle(fontSize: MusicTypography.captionSize))
            .copyWith(color: muted);
    final trackDuration =
        (desktop
                ? DesktopMusicTypography.duration
                : const TextStyle(fontSize: MusicTypography.smallCaptionSize))
            .copyWith(color: muted);
    Future<void> act(
      Future<void> Function() operation, [
      String Function()? text,
    ]) async {
      try {
        await operation();
        if (context.mounted && text != null) {
          showMusicNotice(
            context,
            icon: Icons.check_rounded,
            title: text(),
            message: '',
          );
        }
      } catch (error) {
        if (context.mounted) showPlatformFailure(context, error);
      }
    }

    final queueActions = [
      Text(
        '${items.length + (currentItem == null ? 0 : 1)} 首',
        style: TextStyle(color: muted, fontSize: MusicTypography.footnoteSize),
      ),
      if (tab == 0)
        CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          onPressed: () => setState(() => _editing = !_editing),
          child: Text(_editing ? '完成' : '编辑', style: TextStyle(color: ink)),
        ),
      if (isKugou)
        CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          onPressed: () => setState(() => _tab = tab == 3 ? 0 : 3),
          child: Text(tab == 3 ? '返回待播' : '最近', style: TextStyle(color: ink)),
        ),
    ];
    // History describes recorded state and cannot change the active queue.
    final modeButton = tab == 0
        ? PlaybackModeButton(
            mode: order.legacy,
            immersive: immersive,
            compact: true,
            onSelected: (mode) => unawaited(
              act(
                () => handler.setPlaybackMode(mode),
                () => '已切换为${handler.playbackOrder.label}',
              ),
            ),
          )
        : null;

    return SongListTools(
      listId: 'playback-queue',
      bookmarkEnabled: false,
      bottom: widget.bottomClearance,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, immersive ? 10 : 4, 20, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    immersive ? '待播列表' : '播放列表',
                    style: TextStyle(
                      color: ink,
                      fontSize: MusicTypography.titleSize,
                      fontWeight: MusicTypography.titleWeight,
                    ),
                  ),
                ),
                if (onClose != null)
                  CupertinoButton(
                    key: const ValueKey('beta-queue-close'),
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(48, 48),
                    onPressed: onClose,
                    child: Icon(
                      CupertinoIcons.xmark_circle_fill,
                      color: muted,
                      size: 30,
                    ),
                  ),
              ],
            ),
            if (immersive && modeButton != null)
              // Right-align the mode in the player. If the controls need an
              // extra line at large text sizes, the mode stays on that edge.
              OverflowBar(
                alignment: MainAxisAlignment.spaceBetween,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 8,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: queueActions,
                  ),
                  modeButton,
                ],
              )
            else
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [...queueActions, ?modeButton],
              ),
            if (isKugou && tab != 3)
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 8),
                child: KugouQueueHistoryTabs(
                  selected: tab,
                  onChanged: (value) => setState(() => _tab = value),
                ),
              ),
            if (tab == 0 && currentItem != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                selected: true,
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: ArtworkImage(
                    uri:
                        currentTrack?.coverAsset ??
                        currentItem.artUri?.toString() ??
                        '',
                    width: 48,
                    height: 48,
                  ),
                ),
                title: Text(
                  currentItem.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: desktop ? trackTitle : TextStyle(color: ink),
                ),
                subtitle: Text(
                  currentItem.artist ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: desktop ? trackArtist : TextStyle(color: muted),
                ),
                trailing: currentTrack == null
                    ? Icon(CupertinoIcons.waveform, color: ink)
                    : IconTheme.merge(
                        data: IconThemeData(color: ink),
                        child: SongActionsButton(
                          track: currentTrack,
                          inQueue: true,
                        ),
                      ),
                onTap: () => unawaited(act(handler.play)),
              ),
            Expanded(
              child: tab != 0
                  ? ListTileTheme.merge(
                      textColor: ink,
                      iconColor: muted,
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: ink),
                        child: KugouQueueHistoryView(
                          playlists: tab == 2,
                          recent: tab == 3,
                          onSong: (track, {playAll, collection}) =>
                              playBetaSelection(
                                context,
                                ref,
                                track,
                                playAll: playAll,
                                collection: collection,
                              ),
                        ),
                      ),
                    )
                  : items.isEmpty
                  ? Center(
                      child: Text(
                        currentItem == null ? '暂无待播歌曲' : '暂无其他待播歌曲',
                        style: TextStyle(color: muted),
                      ),
                    )
                  : ReorderableListView.builder(
                      key: const ValueKey('player-inline-queue'),
                      buildDefaultDragHandles: false,
                      padding: EdgeInsets.only(
                        top: 8,
                        bottom: widget.bottomClearance,
                      ),
                      proxyDecorator: (child, _, animation) => Material(
                        color: immersive
                            ? const Color(0xF0242529)
                            : colors.surfaceContainerHigh,
                        elevation: 6,
                        shadowColor: Colors.black26,
                        borderRadius: BorderRadius.circular(14),
                        child: child,
                      ),
                      onReorderStart: (index) =>
                          _dragIds = items.map((item) => item.id).toList(),
                      onReorder: (oldIndex, newIndex) {
                        // Rebase by identity: playback may advance while a drag is active.
                        final snapshot =
                            _dragIds ?? items.map((item) => item.id).toList();
                        _dragIds = null;
                        if (oldIndex >= snapshot.length) return;
                        final moved = snapshot.removeAt(oldIndex);
                        if (newIndex > oldIndex) newIndex--;
                        newIndex = newIndex.clamp(0, snapshot.length);
                        snapshot.insert(newIndex, moved);
                        final live = handler.upcomingQueue;
                        final liveIds = live.map((item) => item.id).toSet();
                        final candidates = snapshot
                            .skip(newIndex + 1)
                            .where(liveIds.contains);
                        final nextId = candidates.isEmpty
                            ? null
                            : candidates.first;
                        final from = live.indexWhere(
                          (item) => item.id == moved,
                        );
                        final before = nextId == null
                            ? live.length
                            : live.indexWhere((item) => item.id == nextId);
                        if (from >= 0 && before >= 0) {
                          unawaited(
                            act(() => handler.reorderUpcoming(from, before)),
                          );
                        }
                      },
                      itemCount: items.length,
                      itemBuilder: (context, index) {
                        final item = items[index];
                        final track = handler.trackForId(item.id);
                        Future<void> moveBy(int delta) async {
                          final live = handler.upcomingQueue;
                          final from = live.indexWhere(
                            (entry) => entry.id == item.id,
                          );
                          final to = from + delta;
                          if (from >= 0 && to >= 0 && to < live.length) {
                            await handler.reorderUpcoming(
                              from,
                              to > from ? to + 1 : to,
                            );
                          }
                        }

                        final row = Dismissible(
                          key: ValueKey('pending-${item.id}'),
                          direction: DismissDirection.endToStart,
                          // Confirm the mutation before dismissing; failure leaves the row.
                          confirmDismiss: (_) async {
                            try {
                              return await handler.removeFromUpcomingQueue(
                                item.id,
                              );
                            } catch (error) {
                              if (context.mounted) {
                                showPlatformFailure(context, error);
                              }
                              return false;
                            }
                          },
                          background: Container(
                            alignment: Alignment.centerRight,
                            padding: const EdgeInsets.only(right: 22),
                            decoration: BoxDecoration(
                              color: colors.error,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Icon(
                              CupertinoIcons.trash,
                              color: colors.onError,
                              size: 24,
                            ),
                          ),
                          child: Semantics(
                            label:
                                '${index == 0 ? '下一首' : '待播放'}，${item.title}，${item.artist ?? '未知歌手'}',
                            customSemanticsActions: {
                              const CustomSemanticsAction(
                                label: '从待播列表移除',
                              ): () => unawaited(
                                act(() async {
                                  await handler.removeFromUpcomingQueue(
                                    item.id,
                                  );
                                }),
                              ),
                              if (index > 0)
                                const CustomSemanticsAction(
                                  label: '上移一首',
                                ): () =>
                                    unawaited(act(() => moveBy(-1))),
                              if (index + 1 < items.length)
                                const CustomSemanticsAction(
                                  label: '下移一首',
                                ): () =>
                                    unawaited(act(() => moveBy(1))),
                            },
                            child: CupertinoButton(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              onPressed: () {
                                if (track != null) {
                                  SongListTools.remember(context, track);
                                }
                                unawaited(
                                  act(() => handler.playTrack(item.id)),
                                );
                              },
                              child: Row(
                                children: [
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(9),
                                    child: ArtworkImage(
                                      uri:
                                          track?.coverAsset ??
                                          item.artUri?.toString() ??
                                          '',
                                      width: 48,
                                      height: 48,
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: trackTitle,
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${item.artist ?? '未知歌手'}${handler.isAutomaticallyQueued(item.id) ? ' · 自动推荐' : ''}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: trackArtist,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  QueueTrackDuration(
                                    track: track,
                                    mediaDuration: item.duration,
                                    style: trackDuration,
                                  ),
                                  if (track != null)
                                    SongActionsButton(
                                      track: track,
                                      inQueue: true,
                                      extras: [
                                        SongMenuExtraAction(
                                          '从待播列表移除',
                                          CupertinoIcons.delete,
                                          () async {
                                            await handler
                                                .removeFromUpcomingQueue(
                                                  track.id,
                                                );
                                          },
                                          destructive: true,
                                        ),
                                      ],
                                    ),
                                  if (_editing)
                                    CupertinoButton(
                                      padding: EdgeInsets.zero,
                                      onPressed: () => unawaited(
                                        act(() async {
                                          await handler.removeFromUpcomingQueue(
                                            item.id,
                                          );
                                        }),
                                      ),
                                      child: Icon(
                                        CupertinoIcons.minus_circle,
                                        color: colors.error,
                                      ),
                                    ),
                                  ReorderableDragStartListener(
                                    key: ValueKey('queue-drag-${item.id}'),
                                    index: index,
                                    child: SizedBox(
                                      width: 48,
                                      height: 48,
                                      child: Icon(
                                        CupertinoIcons.line_horizontal_3,
                                        color: muted,
                                        size: 21,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                        return track == null
                            ? row
                            : SongListEntry(
                                key: ValueKey('queue-entry-${item.id}'),
                                track: track,
                                tracks: tracks,
                                child: row,
                              );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
