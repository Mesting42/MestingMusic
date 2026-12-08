import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/artwork_loading_motion.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../library/library_providers.dart';
import '../../library/presentation/favorite_toggle_button.dart';
import '../../music_platform/data/music_platform_api.dart';
import '../../music_platform/data/platform_artwork.dart';
import '../../music_platform/listening_sync/kugou_history_cloud.dart';
import '../../music_platform/listening_sync/listening_sync_models.dart';
import '../../music_platform/listening_sync/listening_sync_providers.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../music_platform/presentation/song_actions_sheet.dart';
import '../kugou_queue_history.dart';
import '../kugou_song_history.dart';

export '../kugou_song_history.dart' show kugouQueueSongHistoryProvider;

/// Keep system text scaling and a scrollable minimum cell width, so the
/// native glass segments cannot paint neighbouring Chinese labels together.
class KugouQueueHistoryTabs extends StatelessWidget {
  const KugouQueueHistoryTabs({
    required this.selected,
    required this.onChanged,
    super.key,
  });
  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    const labels = ['正在播放', '单曲足迹', '歌单足迹'];
    final labelStyle = Theme.of(context).textTheme.labelLarge!;
    // Leave color to the glass adapter, which switches selected ink for its
    // light thumb independently of the page's light/dark foreground.
    final style = TextStyle(
      fontSize: labelStyle.fontSize,
      fontFamily: labelStyle.fontFamily,
      fontFamilyFallback: labelStyle.fontFamilyFallback,
      letterSpacing: labelStyle.letterSpacing,
      fontWeight: labelStyle.fontWeight,
    );
    var widest = 0.0;
    for (final label in labels) {
      final painter = TextPainter(
        text: TextSpan(
          text: label,
          style: style.copyWith(fontWeight: FontWeight.w600),
        ),
        textScaler: MediaQuery.textScalerOf(context),
        textDirection: Directionality.of(context),
      )..layout();
      widest = math.max(widest, painter.width);
      painter.dispose();
    }
    return LayoutBuilder(
      builder: (context, bounds) => SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: math.max(bounds.maxWidth, (widest + 24) * labels.length + 8),
          child: MusicGlassSegments<int>(
            groupValue: selected,
            children: {
              for (var index = 0; index < labels.length; index++)
                index: Text(labels[index], style: style),
            },
            onValueChanged: (value) {
              if (value != null) onChanged(value);
            },
          ),
        ),
      ),
    );
  }
}

class KugouQueueHistoryView extends ConsumerWidget {
  const KugouQueueHistoryView({
    required this.playlists,
    required this.onSong,
    this.recent = false,
    this.localQueueActions = true,
    super.key,
  });
  final bool playlists, recent;

  /// Room history selection is owned by the room controller. Its menu must
  /// not expose the ordinary handler's independent 'play next' mutation.
  final bool localQueueActions;
  final Future<bool> Function(
    Track, {
    List<Track>? playAll,
    KugouQueueCollection? collection,
  })
  onSong;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (playlists || recent) {
      final saved = ref.watch(kugouQueueHistoryProvider);
      final items =
          (recent
                  ? saved.take(5)
                  : saved.where((entry) => entry.collection != null))
              .toList();
      return Column(
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 4),
            child: Text('本机播放记录'),
          ),
          Expanded(
            child: items.isEmpty
                ? Center(child: Text(recent ? '暂无最近播放队列' : '暂无歌单足迹'))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      final item = items[index];
                      return ListTile(
                        leading: _HistoryCover(item.cover),
                        title: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${item.tracks.length} 首 · 播放到 ${item.current.title}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => unawaited(
                          onSong(
                            item.current,
                            playAll: item.tracks,
                            collection: item.collection,
                          ),
                        ),
                        trailing: IconButton(
                          tooltip: '移除本机记录',
                          onPressed: () => ref
                              .read(kugouQueueHistoryProvider.notifier)
                              .remove(item),
                          icon: const Icon(CupertinoIcons.xmark),
                        ),
                      );
                    },
                  ),
          ),
        ],
      );
    }
    final ownerId = ref.watch(platformAccountProvider).value?.ownerId;
    final history = ref.watch(kugouQueueSongHistoryProvider);
    return history.when(
      loading: () => LayoutBuilder(
        builder: (context, constraints) => MusicSkeletonLoading(
          label: '单曲足迹',
          onRetry: () => ref.invalidate(kugouQueueSongHistoryProvider),
          child: ArtworkLoadingScope(
            child: MusicSkeletonRows(
              count: (constraints.maxHeight / 74).floor().clamp(0, 6),
            ),
          ),
        ),
      ),
      error: (error, _) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('酷狗单曲足迹读取失败', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: () => ref.invalidate(kugouQueueSongHistoryProvider),
              child: const Text('重试'),
            ),
          ],
        ),
      ),
      data: (items) => items.isEmpty
          ? const Center(child: Text('还没有官方单曲足迹'))
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              itemCount: items.length,
              itemBuilder: (context, index) => _HistoryRow(
                items[index],
                key: ValueKey('history-$ownerId-${items[index].recordingId}'),
                localQueueActions: localQueueActions,
                onSong: (track) => onSong(track),
              ),
            ),
    );
  }
}

class _HistoryRow extends ConsumerStatefulWidget {
  const _HistoryRow(
    this.item, {
    required this.onSong,
    required this.localQueueActions,
    super.key,
  });
  final OfficialHistoryFact item;
  final Future<bool> Function(Track) onSong;
  final bool localQueueActions;

  @override
  ConsumerState<_HistoryRow> createState() => _HistoryRowState();
}

class _HistoryRowState extends ConsumerState<_HistoryRow> {
  Track? _resolved;
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    final owner = ref.read(platformAccountProvider).value;
    setState(() => _busy = true);
    bool current() =>
        mounted && identical(ref.read(platformAccountProvider).value, owner);
    try {
      await action();
    } catch (error) {
      if (mounted && current()) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _withTrack(Future<void> Function(Track) action) =>
      _run(() async {
        final owner = ref.read(platformAccountProvider).value;
        final track =
            _resolved ??
            await ref.read(kugouHistoryRecordingProvider).resolve(widget.item);
        if (!mounted ||
            !identical(ref.read(platformAccountProvider).value, owner)) {
          return;
        }
        _resolved = track;
        await action(track);
      });

  Future<void> _favorite(Track track) async {
    final owner = ref.read(platformAccountProvider).value;
    final was = ref.read(favoriteTrackIdsProvider).contains(track.id);
    final next = await ref
        .read(favoriteMutationsProvider)
        .toggle(track, wasFavorite: was);
    if (mounted &&
        next != null &&
        identical(ref.read(platformAccountProvider).value, owner)) {
      showMusicNotice(
        context,
        icon: next ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
        title: next ? '已添加到喜欢' : '已取消喜欢',
        message: '',
        iconColor: favoriteFeedbackColor(context),
      );
    }
  }

  Future<void> _more() async {
    final owner = ref.read(platformAccountProvider).value;
    if (owner == null || _busy) return;
    final canDelete = owner.kugouStandardToken.isNotEmpty;
    ModalRoute<dynamic>? route;
    final choice = await showLiquidGlassBottomSheet<bool>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      builder: (sheet) {
        route = ModalRoute.of(sheet);
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(CupertinoIcons.music_note_2),
                title: const Text('歌曲详情与操作'),
                onTap: () => Navigator.pop(sheet, false),
              ),
              if (canDelete)
                ListTile(
                  leading: const Icon(CupertinoIcons.trash),
                  title: const Text('删除单曲足迹'),
                  textColor: Theme.of(sheet).colorScheme.error,
                  iconColor: Theme.of(sheet).colorScheme.error,
                  onTap: () => Navigator.pop(sheet, true),
                ),
            ],
          ),
        );
      },
    );
    await route?.completed;
    if (!mounted ||
        choice == null ||
        !identical(ref.read(platformAccountProvider).value, owner)) {
      return;
    }
    if (!choice) {
      await _withTrack(
        (track) => showSongActions(
          context,
          ref,
          track,
          playable: widget.localQueueActions,
        ),
      );
      return;
    }
    final item = widget.item;
    final count = item.playCount ?? 1;
    if (count < 0) return;
    final confirmed = await showCupertinoDialog<bool>(
      context: context,
      builder: (dialog) => CupertinoAlertDialog(
        title: const Text('删除这条酷狗单曲足迹？'),
        content: const Text('将向酷狗账号提交这条记录的删除操作。'),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('取消'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted ||
        confirmed != true ||
        !identical(ref.read(platformAccountProvider).value, owner)) {
      return;
    }
    await _run(() async {
      final KugouHistoryDeletionResult result;
      try {
        final cloud = ref.read(kugouQueueHistoryCloudProvider);
        result = await ref
            .read(platformListeningSyncStoreProvider)
            .deleteKugouHistory(
              owner.ownerId,
              item.recordingId,
              trackId:
                  _resolved?.id ??
                  (item.hash.isEmpty ? '' : 'kugou_${item.hash}'),
              now: DateTime.now(),
              delete: () => cloud.delete(owner, item.recordingId, count),
            );
      } on Object {
        throw const MusicPlatformException('未能确认删除结果，请先刷新足迹');
      }
      if (!mounted ||
          !identical(ref.read(platformAccountProvider).value, owner)) {
        return;
      }
      showMusicNotice(
        context,
        icon: CupertinoIcons.trash,
        title: result == KugouHistoryDeletionResult.confirmed
            ? '已删除单曲足迹'
            : '酷狗已接收删除请求',
        message: result == KugouHistoryDeletionResult.confirmed ? '' : '正在刷新足迹',
      );
      ref.invalidate(kugouQueueSongHistoryProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final title =
        _resolved?.title ??
        (item.title.isEmpty ? '酷狗歌曲 ${item.recordingId}' : item.title);
    final cover =
        _resolved?.coverAsset ?? PlatformArtwork.normalize(item.cover);
    final count = item.playCount;
    final artist =
        _resolved?.artist ?? (item.artist.isEmpty ? '酷狗官方记录' : item.artist);
    final favorite = ref
        .watch(favoriteTrackIdsProvider)
        .contains(
          _resolved?.id ?? (item.hash.isEmpty ? '' : 'kugou_${item.hash}'),
        );
    return ListTile(
      onTap: _busy
          ? null
          : () => unawaited(
              _withTrack((track) async {
                await widget.onSong(track);
              }),
            ),
      leading: _HistoryCover(cover),
      title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        count == null ? artist : '$artist · $count 次',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: _busy
          ? const SizedBox.square(
              dimension: 32,
              child: Padding(
                padding: EdgeInsets.all(5),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: favorite ? '取消收藏' : '收藏歌曲',
                  onPressed: () => unawaited(_withTrack(_favorite)),
                  icon: Icon(
                    favorite ? CupertinoIcons.heart_fill : CupertinoIcons.heart,
                    color: favorite ? favoriteFeedbackColor(context) : null,
                  ),
                ),
                IconButton(
                  tooltip: '歌曲操作',
                  onPressed: () => unawaited(_more()),
                  icon: const Icon(CupertinoIcons.ellipsis),
                ),
              ],
            ),
    );
  }
}

class _HistoryCover extends StatelessWidget {
  const _HistoryCover(this.uri);
  final String uri;

  @override
  Widget build(BuildContext context) => uri.isEmpty
      ? const SizedBox.square(
          dimension: 48,
          child: Icon(CupertinoIcons.music_note_2),
        )
      : ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: ArtworkImage(uri: uri, width: 48, height: 48),
        );
}
