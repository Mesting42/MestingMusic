import '../../../shared/widgets/music_activity_indicator.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/windows/desktop_glass.dart';
import '../../../app/windows/desktop_profile_layout.dart';
import '../../../app/windows/desktop_search_field.dart';
import '../../../core/database/app_database.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../../history/listening_history_providers.dart';
import '../../library/library_providers.dart';
import '../data/cloud_library_repository.dart';
import '../data/platform_library_repository.dart';
import '../netease/netease_library_repository.dart';
import 'personal_library_sections.dart';
import 'playlist_artwork.dart';

enum _Section { owned, saved, recent }

/// The desktop profile reads the application's active library and history. Its
/// tabs and text filter change presentation without changing account ownership.
class DesktopProfileLibrary extends ConsumerStatefulWidget {
  const DesktopProfileLibrary({
    required this.signedIn,
    this.services,
    super.key,
  });

  final bool signedIn;
  final Widget? services;

  @override
  ConsumerState<DesktopProfileLibrary> createState() =>
      _DesktopProfileLibraryState();
}

class _DesktopProfileLibraryState extends ConsumerState<DesktopProfileLibrary> {
  final _search = TextEditingController();
  final _focus = FocusNode();
  _Section _section = _Section.owned;
  bool _searching = false;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _toggleSearch() => setState(() {
    _searching = !_searching;
    if (!_searching) _search.clear();
  });

  @override
  Widget build(BuildContext context) {
    final labels = {
      _Section.owned: widget.signedIn ? '我的歌单' : '本地歌单',
      if (widget.signedIn) _Section.saved: '收藏歌单',
      _Section.recent: '最近播放',
    };
    final selected = labels.containsKey(_section) ? _section : _Section.owned;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '我的音乐',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            if (selected != _Section.recent)
              DesktopProfileAction(
                icon: _searching ? CupertinoIcons.xmark : CupertinoIcons.search,
                label: _searching ? '关闭搜索' : '搜索歌单',
                onPressed: _toggleSearch,
              ),
          ],
        ),
        const SizedBox(height: 12),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: DesktopGlass(
            radius: 20,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 5),
              child: Wrap(
                spacing: 4,
                children: [
                  for (final entry in labels.entries)
                    ChoiceChip(
                      selected: selected == entry.key,
                      label: Text(entry.value),
                      showCheckmark: false,
                      side: BorderSide.none,
                      shape: const StadiumBorder(),
                      backgroundColor: Colors.transparent,
                      onSelected: (_) => setState(() => _section = entry.key),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (_searching && selected != _Section.recent)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: DesktopSearchField(
              controller: _search,
              focus: _focus,
              hint: '搜索歌单',
              autofocus: true,
              onSubmitted: (_) {},
              onClear: _search.clear,
            ),
          ),
        const SizedBox(height: 17),
        if (selected != _Section.recent) ...[
          _playlistShelf(selected),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: () => context.push('/music?view=playlists'),
              child: const Text('查看全部歌单'),
            ),
          ),
        ],
        if (widget.services case final services? when !_searching) ...[
          const SizedBox(height: 12),
          services,
        ],
        if (!_searching || selected == _Section.recent) _recent(),
      ],
    );
  }

  Widget _playlistShelf(_Section selected) {
    final library = ref.watch(libraryRepositoryProvider);
    final playlists = ref.watch(playlistsProvider);
    final liked = switch (library) {
      NeteaseLibraryRepository repo => repo.likedPlaylistId,
      PlatformLibraryRepository repo => repo.likedPlaylist?.id,
      _ => null,
    };
    if (!playlists.hasValue && playlists.isLoading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: MusicActivityIndicator.windows()),
      );
    }
    if (playlists.hasError && !playlists.hasValue) {
      return EditorialEmpty(
        '歌单暂时无法加载',
        onRetry: () => ref.invalidate(playlistsProvider),
      );
    }
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _search,
      builder: (context, text, _) {
        final query = text.text.trim().toLowerCase();
        final showLiked =
            selected == _Section.owned && '我喜欢的音乐'.contains(query);
        final rows = (playlists.value ?? const <UserPlaylist>[])
            .where((playlist) {
              if (playlist.id == liked ||
                  !playlist.name.toLowerCase().contains(query)) {
                return false;
              }
              final owned =
                  library is! CloudLibraryRepository ||
                  library.canManage(playlist.id);
              return selected == _Section.owned ? owned : !owned;
            })
            .take(query.isNotEmpty ? 40 : 4 - (showLiked ? 1 : 0))
            .toList(growable: false);
        if (rows.isEmpty && !showLiked) {
          return EditorialEmpty(query.isEmpty ? '还没有收藏歌单' : '没有匹配的歌单');
        }
        return LayoutBuilder(
          builder: (context, bounds) {
            const gap = 12.0;
            final count = (bounds.maxWidth / 145).floor().clamp(1, 4);
            // Cap the square itself on ultrawide windows, not the height of
            // a stretched card. Square source covers keep their edges.
            final width = ((bounds.maxWidth - gap * (count - 1)) / count).clamp(
              0.0,
              280.0,
            );
            return Wrap(
              spacing: gap,
              runSpacing: 14,
              children: [
                if (showLiked)
                  SizedBox(
                    width: width,
                    child: const PersonalLikedPlaylist(desktopCard: true),
                  ),
                for (final item in rows)
                  SizedBox(width: width, child: _ProfilePlaylist(item)),
              ],
            );
          },
        );
      },
    );
  }

  Widget _recent() {
    final history = ref.watch(recentPlaybackProvider);
    final tracks = history.value?.take(5).map((e) => e.track).toList() ?? [];
    return Padding(
      padding: const EdgeInsets.only(top: 23),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '最近播放',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              TextButton(
                onPressed: () => context.push('/music/library?view=recent'),
                child: const Text('查看全部'),
              ),
            ],
          ),
          if (tracks.isEmpty && history.isLoading)
            const Center(child: MusicActivityIndicator.windows())
          else if (tracks.isEmpty)
            Text(history.hasError ? '播放记录暂时无法读取' : '还没有播放记录')
          else
            for (final track in tracks)
              EditorialTrackRow(track: track, contextTracks: tracks),
        ],
      ),
    );
  }
}

class _ProfilePlaylist extends StatelessWidget {
  const _ProfilePlaylist(this.playlist);
  final UserPlaylist playlist;

  @override
  Widget build(BuildContext context) => ProfilePlaylistCard(
    title: playlist.name,
    artwork: LayoutBuilder(
      builder: (_, size) => PlaylistArtwork(
        playlist: playlist,
        width: size.maxWidth,
        height: size.maxHeight,
        fit: BoxFit.contain,
      ),
    ),
    onOpen: () =>
        context.push('/music/playlists/${Uri.encodeComponent(playlist.id)}'),
  );
}
