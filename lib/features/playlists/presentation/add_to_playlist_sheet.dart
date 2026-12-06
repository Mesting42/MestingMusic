import 'package:flutter/cupertino.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/database/app_database.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/mesting_loading_indicator.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../library/presentation/library_access.dart';
import '../../library/data/library_repository.dart';
import '../../library/library_providers.dart';
import '../../themes/music_theme_tokens.dart';
import '../../music_platform/data/cloud_library_repository.dart';
import '../../music_platform/data/platform_library_repository.dart';
import '../../music_platform/netease/netease_library_repository.dart';
import '../../themes/beta_appearance.dart';
import 'playlist_editor_dialog.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../themes/music_typography.dart';

Future<void> showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final allowed = await ensureLibraryAccess(
    context,
    ref,
    reason: '登录后才能创建和保存个人歌单，歌单内容会跟随账号同步。',
    redirect: '/music?view=playlists',
  );
  if (!allowed || !context.mounted) return;
  final repository = ref.read(libraryRepositoryProvider);
  bool isFavorite;
  try {
    isFavorite =
        repository is CloudLibraryRepository ||
        await repository.isFavorite(track.id);
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
    return;
  }
  if (!context.mounted) return;
  if (!isFavorite) {
    showMusicNotice(
      context,
      icon: Icons.favorite_border_rounded,
      title: '请先收藏这首歌',
      message: '个人歌单只收录“我的喜欢”中的歌曲',
    );
    return;
  }
  final selectedName = await showLiquidGlassBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    followKeyboard: true,
    builder: (sheetContext) => _AddToPlaylistSheet(track: track),
  );
  if (selectedName != null && context.mounted) {
    showMusicNotice(
      context,
      icon: Icons.check_rounded,
      title: '已加入「$selectedName」',
      message: track.title,
      solidSurface: true,
    );
  }
}

class _AddToPlaylistSheet extends ConsumerStatefulWidget {
  const _AddToPlaylistSheet({required this.track});
  final Track track;

  @override
  ConsumerState<_AddToPlaylistSheet> createState() =>
      _AddToPlaylistSheetState();
}

class _AddToPlaylistSheetState extends ConsumerState<_AddToPlaylistSheet> {
  late final _repository = ref.read(libraryRepositoryProvider);
  bool _busy = false;
  String _query = '';

  bool get _current =>
      mounted && identical(ref.read(libraryRepositoryProvider), _repository);

  Future<void> _create() async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    final id = 'playlist_${DateTime.now().microsecondsSinceEpoch}';
    try {
      await showPlaylistEditorDialog(
        context,
        onSave: (draft) async {
          if (!_current) throw StateError('账号已变化，请重新打开歌单选择');
          await _repository.createPlaylist(
            id: id,
            name: draft.name,
            description: draft.description,
            coverAsset: draft.coverAsset,
          );
        },
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add(UserPlaylist playlist, bool liked) async {
    if (_busy || !_current) return;
    setState(() => _busy = true);
    try {
      // The liked folder is a platform favorite operation, not a playlist edit.
      if (liked) {
        if (ref.read(favoriteTrackIdsProvider).contains(widget.track.id)) {
          return;
        }
        final result = await ref
            .read(favoriteMutationsProvider)
            .toggle(widget.track, wasFavorite: false);
        if (result != true) return;
      } else {
        await _repository.addTrackToPlaylist(playlist.id, widget.track);
      }
      if (mounted && _current) Navigator.of(context).pop(playlist.name);
    } on FavoriteTrackRequiredException {
      if (mounted && _current) {
        showMusicNotice(
          context,
          icon: Icons.favorite_border_rounded,
          title: '请先收藏这首歌',
          message: '收藏状态已变化，请返回后重试',
          solidSurface: true,
        );
      }
    } catch (error) {
      if (mounted && _current) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!identical(ref.watch(libraryRepositoryProvider), _repository)) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Text('账号已变化，请重新打开歌单选择'),
      );
    }
    final theme = Theme.of(context);
    final tokens = context.musicThemeTokens;
    final playlists = ref.watch(playlistsProvider);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(18, 0, 18, 10),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .73,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('加入歌单', style: theme.textTheme.headlineSmall),
                ),
                BetaGlassButton(
                  height: 44,
                  onPressed: _busy ? null : _create,
                  child: Text(
                    '创建歌单',
                    style: TextStyle(
                      color: _busy
                          ? tokens.textSecondary
                          : BetaAppearance.systemRed(theme.brightness),
                    ),
                  ),
                ),
              ],
            ),
            Text(
              '${widget.track.title} · ${widget.track.artist}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: tokens.textSecondary),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 44,
              child: CupertinoSearchTextField(
                placeholder: '搜索歌单',
                onChanged: (query) =>
                    setState(() => _query = query.trim().toLowerCase()),
              ),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: playlists.when(
                loading: () => const Padding(
                  padding: EdgeInsets.symmetric(vertical: 22),
                  child: Center(
                    child: MestingLoadingIndicator(
                      key: ValueKey('add-to-playlist-loading-animation'),
                      size: 52,
                      semanticLabel: '正在加载个人歌单',
                    ),
                  ),
                ),
                error: (_, _) => TextButton(
                  onPressed: () {
                    ref.invalidate(playlistDirectoryWindowProvider);
                    ref.invalidate(playlistsProvider);
                  },
                  child: const Text('歌单读取失败，点击重试'),
                ),
                data: _list,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _list(List<UserPlaylist> all) {
    final repository = _repository;
    final cloud = repository is CloudLibraryRepository ? repository : null;
    final likedId = switch (cloud) {
      final NeteaseLibraryRepository netease => netease.likedPlaylistId,
      final PlatformLibraryRepository kugou => kugou.likedPlaylist?.id,
      _ => null,
    };
    final window = ref.exists(playlistDirectoryWindowProvider)
        ? ref.watch(playlistDirectoryWindowProvider)
        : null;
    final items = [
      for (final item in all)
        if (item.name.toLowerCase().contains(_query) &&
            (cloud == null || item.id == likedId || cloud.canManage(item.id)))
          item,
    ];
    return AutomaticSongPaging(
      enabled:
          window != null &&
          window.hasMore &&
          !window.loading &&
          window.error == null,
      onLoadMore: () async {
        await window?.loadMore();
      },
      child: ListView.builder(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 10),
        itemCount: items.length + 1,
        itemBuilder: (context, index) {
          if (index < items.length) {
            final playlist = items[index];
            return _PlaylistTargetRow(
              key: ValueKey(playlist.id),
              playlist: playlist,
              track: widget.track,
              liked: playlist.id == likedId,
              cloud: cloud,
              onAdd: _busy
                  ? null
                  : () => _add(playlist, playlist.id == likedId),
            );
          }
          if (window?.error != null) {
            return TextButton(
              onPressed: window!.loadMore,
              child: const Text('更多歌单读取失败，点击重试'),
            );
          }
          if (window?.loading == true || window?.hasMore == true) {
            return const Padding(
              padding: EdgeInsets.all(14),
              child: Center(child: BetaActivityIndicator()),
            );
          }
          return items.isNotEmpty
              ? const SizedBox.shrink()
              : Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(_query.isEmpty ? '还没有个人歌单' : '没有匹配的歌单'),
                  ),
                );
        },
      ),
    );
  }
}

/// The directory owns cloud counts so the picker does not fetch every playlist.
class _PlaylistTargetRow extends ConsumerWidget {
  const _PlaylistTargetRow({
    required this.playlist,
    required this.track,
    required this.liked,
    required this.cloud,
    required this.onAdd,
    super.key,
  });
  final UserPlaylist playlist;
  final Track track;
  final bool liked;
  final CloudLibraryRepository? cloud;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tokens = context.musicThemeTokens;
    final local = cloud == null
        ? ref.watch(playlistTracksProvider(playlist.id)).value
        : null;
    final contains = liked
        ? ref.watch(
            favoriteTrackIdsProvider.select((ids) => ids.contains(track.id)),
          )
        : local?.any((item) => item.id == track.id) ?? false;
    final count = cloud?.playlistTrackCount(playlist.id) ?? local?.length;
    return Column(
      children: [
        ListTile(
          contentPadding: const EdgeInsets.symmetric(
            vertical: 5,
            horizontal: 4,
          ),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(11),
            child: ArtworkImage(
              uri: playlist.coverAsset ?? local?.firstOrNull?.coverAsset ?? '',
              width: 48,
              height: 48,
            ),
          ),
          title: Text(
            playlist.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tokens.textPrimary,
              fontWeight: MusicTypography.titleWeight,
            ),
          ),
          subtitle: count == null
              ? null
              : Text(
                  '$count 首歌曲',
                  style: TextStyle(color: tokens.textSecondary),
                ),
          trailing: Icon(
            contains
                ? CupertinoIcons.check_mark_circled_solid
                : CupertinoIcons.add,
            semanticLabel: contains ? '已加入' : '加入',
            color: contains
                ? BetaAppearance.systemRed(theme.brightness)
                : tokens.textSecondary,
          ),
          onTap: contains ? null : onAdd,
        ),
        Divider(height: 1, indent: 64, color: theme.colorScheme.outlineVariant),
      ],
    );
  }
}
