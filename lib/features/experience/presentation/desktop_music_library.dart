import '../../../shared/widgets/beta_anchored_menu.dart';
import '../../../shared/widgets/desktop_back_shortcuts.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:pinyin/pinyin.dart';

import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../../shared/widgets/playlist_play_count_badge.dart';
import '../../library/data/playlist_directory_window.dart';
import '../../library/library_providers.dart';
import '../../music_platform/data/cloud_library_repository.dart';
import '../../music_platform/data/platform_library_repository.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/netease/netease_library_repository.dart';
import '../../music_platform/presentation/personal_library_sections.dart';
import '../../music_platform/presentation/platform_design.dart';
import '../../music_platform/presentation/playlist_artwork.dart';
import '../../music_platform/qishui/qishui_browse_providers.dart';
import '../../music_platform/qishui/qishui_models.dart';
import '../../themes/beta_appearance.dart';
import '../../themes/desktop_music_typography.dart';
import 'editorial_widgets.dart';

const _libraryGutter = 24.0;

/// Compact desktop navigation above the existing song and history views.
class DesktopLibraryHeader extends StatelessWidget {
  const DesktopLibraryHeader({
    required this.selected,
    required this.showBack,
    required this.onSelected,
    required this.more,
    super.key,
  });

  final int selected;
  final bool showBack;
  final ValueChanged<int> onSelected;
  final Widget more;

  static const _tabs = [(0, '歌曲'), (1, '歌单'), (2, '最近播放')];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final selectionColor = BetaAppearance.feature(
      context,
      BetaFeatureTone.music,
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(_libraryGutter, 12, _libraryGutter, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            runSpacing: 2,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (showBack && !DesktopShellBack.isVisibleOf(context)) ...[
                    const BetaGlassBackButton(),
                    const SizedBox(width: 8),
                  ],
                  Semantics(
                    header: true,
                    child: Text(
                      '音乐库',
                      style: DesktopMusicTypography.pageTitle.copyWith(
                        color: colors.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              more,
            ],
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 16,
            children: [
              for (final (index, title) in _tabs)
                Semantics(
                  selected: selected == index,
                  child: DecoratedBox(
                    position: DecorationPosition.foreground,
                    decoration: BoxDecoration(
                      border: Border(
                        bottom: BorderSide(
                          color: selected == index
                              ? selectionColor
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                    child: TextButton(
                      onPressed: () => onSelected(index),
                      style: TextButton.styleFrom(
                        foregroundColor: selected == index
                            ? colors.onSurface
                            : colors.onSurfaceVariant,
                        minimumSize: const Size(0, 39),
                        padding: const EdgeInsets.symmetric(horizontal: 7),
                        textStyle: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: selected == index
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      child: Text(title),
                    ),
                  ),
                ),
            ],
          ),
          const Divider(height: 1),
        ],
      ),
    );
  }
}

// Name ordering needs the entire directory. Only subscribe to the existing
// complete read when the user chooses that order. Default browsing stays lazy.
final _completePlaylistDirectory = StreamProvider.autoDispose(
  (ref) => ref.watch(libraryRepositoryProvider).watchPlaylists(),
);

enum _PlaylistFilter {
  all('全部', '还没有歌单'),
  created('我创建的', '还没有创建的歌单'),
  saved('我收藏的', '还没有收藏的歌单');

  const _PlaylistFilter(this.label, this.emptyMessage);
  final String label, emptyMessage;
}

enum _PlaylistOrder {
  directory('默认顺序'),
  name('按名称');

  const _PlaylistOrder(this.label);
  final String label;
}

class _PlaylistCover {
  const _PlaylistCover({
    required this.id,
    required this.title,
    required this.buildArtwork,
    required this.open,
    this.group,
    this.trackCount,
  });

  final String id, title;
  final _PlaylistFilter? group;
  final Widget Function(double size) buildArtwork;
  final VoidCallback open;
  final int? Function()? trackCount;

  String? get subtitle {
    final count = trackCount?.call();
    final label = group?.label;
    if (label == null) return count == null ? null : '$count 首';
    return count == null ? label : '$label · $count 首';
  }
}

/// The Windows grid reads the same owner-scoped directory and artwork as the
/// existing playlist views. Its filter and order are local presentation state.
class DesktopLibraryPlaylists extends ConsumerStatefulWidget {
  const DesktopLibraryPlaylists({required this.onOpenQishui, super.key});

  final void Function(QishuiPlaylist playlist, bool owned) onOpenQishui;

  @override
  ConsumerState<DesktopLibraryPlaylists> createState() =>
      _DesktopLibraryPlaylistsState();
}

class _DesktopLibraryPlaylistsState
    extends ConsumerState<DesktopLibraryPlaylists>
    with SingleTickerProviderStateMixin {
  _PlaylistFilter _filter = _PlaylistFilter.all;
  _PlaylistOrder _order = _PlaylistOrder.directory;
  late final _filterMotion = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 135),
  );
  late final _filterOpacity = _filterMotion.drive(
    Tween<double>(begin: .3, end: 1).chain(CurveTween(curve: Curves.easeOut)),
  );

  void _selectFilter(_PlaylistFilter? filter) {
    if (filter == null || filter == _filter) return;
    setState(() => _filter = filter);
    if (MediaQuery.disableAnimationsOf(context)) {
      _filterMotion.value = 1;
    } else {
      _filterMotion.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _filterMotion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(platformAccountProvider).value;
    if (account?.platform == MusicPlatform.qishui) {
      final provider = qishuiBrowseProvider('playlists');
      void reload() => ref.invalidate(provider);
      return _browse(
        ref
            .watch(provider)
            .whenData(
              (value) => (value as List)
                  .whereType<QishuiPlaylist>()
                  .map((playlist) => _qishuiCover(playlist, account!.userId))
                  .toList(),
            ),
        onRefresh: () async => reload(),
        onRetry: reload,
      );
    }

    final library = ref.watch(libraryRepositoryProvider);
    final cloud = library is CloudLibraryRepository ? library : null;
    final defaultOrder = _order == _PlaylistOrder.directory;
    final playlists = defaultOrder
        ? ref.watch(playlistsProvider)
        : ref.watch(_completePlaylistDirectory);
    final directory =
        defaultOrder && ref.exists(playlistDirectoryWindowProvider)
        ? ref.watch(playlistDirectoryWindowProvider)
        : null;
    final likedId = switch (library) {
      NeteaseLibraryRepository repo => repo.likedPlaylistId,
      PlatformLibraryRepository repo => repo.likedPlaylist?.id,
      _ => null,
    };
    return _browse(
      playlists.whenData(
        (rows) => [
          for (final playlist in rows)
            if (playlist.id != likedId)
              _PlaylistCover(
                id: playlist.id,
                title: playlist.name,
                group: cloud == null || cloud.canManage(playlist.id)
                    ? _PlaylistFilter.created
                    : _PlaylistFilter.saved,
                trackCount: cloud == null
                    ? null
                    : () => cloud.playlistTrackCount(playlist.id),
                buildArtwork: (size) => PlaylistArtwork(
                  playlist: playlist,
                  width: size,
                  height: size,
                ),
                open: () => context.push(
                  '/music/playlists/${Uri.encodeComponent(playlist.id)}',
                ),
              ),
        ],
      ),
      directory: directory,
      onRefresh: () => library.synchronize(forcePull: true),
      onRetry: () {
        if (defaultOrder) {
          ref.invalidate(playlistDirectoryWindowProvider);
          ref.invalidate(playlistsProvider);
        } else {
          ref.invalidate(_completePlaylistDirectory);
        }
      },
    );
  }

  _PlaylistCover _qishuiCover(QishuiPlaylist playlist, String userId) {
    final liked = playlist.kind == 1;
    final owned = playlist.ownerId.isNotEmpty && playlist.ownerId == userId;
    // Keep the platform's built-in favorites accessible from All. Playlists
    // with insufficient ownership metadata remain visible there as well.
    final group = switch ((liked, owned)) {
      (true, _) => null,
      (false, true) => _PlaylistFilter.created,
      _ when playlist.collected == true || playlist.ownerId.isNotEmpty =>
        _PlaylistFilter.saved,
      _ => null,
    };
    return _PlaylistCover(
      id: playlist.id,
      title: playlist.name,
      group: group,
      trackCount: () => playlist.count,
      buildArtwork: (size) => Stack(
        fit: StackFit.expand,
        children: [
          PlaylistPlayCountOverlay(
            count: playlist.playCount,
            child: ArtworkImage(uri: playlist.cover, width: size, height: size),
          ),
          if (liked)
            const Icon(
              Icons.favorite_rounded,
              color: Colors.white,
              shadows: [Shadow(blurRadius: 12)],
            ),
        ],
      ),
      open: () => widget.onOpenQishui(playlist, liked || owned),
    );
  }

  Widget _browse(
    AsyncValue<List<_PlaylistCover>> data, {
    required Future<void> Function() onRefresh,
    required VoidCallback onRetry,
    PlaylistDirectoryWindow? directory,
  }) {
    final rows = data.value ?? const <_PlaylistCover>[];
    final visible = rows
        .where((row) => _filter == _PlaylistFilter.all || row.group == _filter)
        .toList();
    if (_order == _PlaylistOrder.name) {
      // Precompute pinyin once per title before sorting so comparisons stay
      // cheap and names sort naturally for the library's Chinese interface.
      final keys = {
        for (final row in visible)
          row.id: PinyinHelper.getPinyin(
            row.title,
            separator: ' ',
            format: PinyinFormat.WITHOUT_TONE,
          ).toLowerCase(),
      };
      visible.sort((a, b) {
        final byName = keys[a.id]!.compareTo(keys[b.id]!);
        return byName == 0 ? a.id.compareTo(b.id) : byName;
      });
    }
    final hasMore = directory?.hasMore == true;
    final showCounts = data.hasValue && !hasMore;
    final loadMore = directory?.loadMore;
    final view = EditorialScroll(
      key: ValueKey(_order),
      includeTopInset: false,
      onRefresh: onRefresh,
      footer: hasMore && data.hasValue
          ? Center(
              child: directory!.loading
                  ? const PlatformFeedbackState(loading: true)
                  : TextButton(
                      onPressed: loadMore,
                      child: Text(
                        directory.error == null ? '加载更多歌单' : '加载未完成，点击重试',
                      ),
                    ),
            )
          : const SizedBox(height: 12),
      children: [
        _toolbar(rows, showCounts: showCounts),
        if (!data.hasValue && data.isLoading)
          const PlatformFeedbackState(loading: true)
        else if (!data.hasValue && data.hasError)
          EditorialEmpty('歌单暂时无法加载', onRetry: onRetry)
        else if (visible.isNotEmpty || !hasMore)
          EditorialSliver(
            sliver: SliverFadeTransition(
              opacity: _filterOpacity,
              sliver: visible.isNotEmpty
                  ? _PlaylistCoverGrid(visible)
                  : SliverToBoxAdapter(
                      child: EditorialEmpty(_filter.emptyMessage),
                    ),
            ),
          ),
      ],
    );
    // A sparse filter can leave the current page empty. Keep the directory's
    // normal paging and its explicit load action until the filter is complete.
    return AutomaticSongPaging(
      enabled:
          hasMore &&
          data.hasValue &&
          !directory!.loading &&
          directory.error == null,
      onLoadMore: loadMore ?? () async {},
      child: view,
    );
  }

  Widget _toolbar(List<_PlaylistCover> rows, {required bool showCounts}) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final counts = {
      _PlaylistFilter.all: rows.length,
      for (final filter in [_PlaylistFilter.created, _PlaylistFilter.saved])
        filter: rows.where((row) => row.group == filter).length,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(_libraryGutter, 8, _libraryGutter, 11),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 4,
        children: [
          CupertinoSlidingSegmentedControl<_PlaylistFilter>(
            groupValue: _filter,
            backgroundColor: colors.surfaceContainerHigh,
            thumbColor: colors.secondaryContainer,
            onValueChanged: _selectFilter,
            children: {
              for (final filter in _PlaylistFilter.values)
                filter: Padding(
                  key: ValueKey('desktop-playlist-filter-${filter.label}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  child: Text(
                    showCounts
                        ? '${filter.label}  ${counts[filter]}'
                        : filter.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium,
                  ),
                ),
            },
          ),
          BetaAnchoredMenu<_PlaylistOrder>(
            tooltip: '歌单排序',
            value: _order,
            values: _PlaylistOrder.values,
            label: (order) => order.label,
            onSelected: (order) {
              if (order != _order) setState(() => _order = order);
            },
          ),
        ],
      ),
    );
  }
}

class _PlaylistCoverGrid extends StatelessWidget {
  const _PlaylistCoverGrid(this.rows);

  final List<_PlaylistCover> rows;

  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: _libraryGutter),
    sliver: SliverLayoutBuilder(
      builder: (context, constraints) {
        const gap = 16.0;
        final scaler = MediaQuery.textScalerOf(context);
        final minCover = 156 + (scaler.scale(14) - 14).clamp(0.0, 44.0) * 2;
        final available = constraints.crossAxisExtent;
        final columns = ((available + gap) / (minCover + gap)).floor().clamp(
          1,
          4,
        );
        final size = (available - gap * (columns - 1)) / columns;
        return SliverGrid.builder(
          itemCount: rows.length,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            crossAxisSpacing: gap,
            mainAxisSpacing: 18,
            mainAxisExtent: size + scaler.scale(55),
          ),
          itemBuilder: (context, index) {
            final row = rows[index];
            return ProfilePlaylistCard(
              key: ValueKey('desktop-library-playlist:${row.id}'),
              title: row.title,
              subtitle: row.subtitle,
              artwork: row.buildArtwork(size),
              onOpen: row.open,
            );
          },
        );
      },
    ),
  );
}
