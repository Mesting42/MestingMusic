import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../../downloads/audio_downloads_page.dart';
import '../music_platform_providers.dart';
import 'qishui_browse_providers.dart';
import 'qishui_desktop_sections.dart';
import 'qishui_models.dart';
import 'qishui_playlist_dialogs.dart';
import 'qishui_playlist_grid.dart';
import 'qishui_playlist_page.dart';
import 'qishui_providers.dart';

enum _PlaylistGroup {
  all('全部'),
  created('我创建的'),
  saved('我收藏的');

  const _PlaylistGroup(this.label);
  final String label;
}

/// Windows' Soda library has its own collection state and reuses the
/// existing playlist editor, downloaded songs, and account-owned views.
class QishuiDesktopLibrary extends ConsumerStatefulWidget {
  const QishuiDesktopLibrary({this.showBack = false, super.key});

  final bool showBack;

  @override
  ConsumerState<QishuiDesktopLibrary> createState() =>
      _QishuiDesktopLibraryState();
}

class _QishuiDesktopLibraryState extends ConsumerState<QishuiDesktopLibrary> {
  _PlaylistGroup _group = _PlaylistGroup.created;
  bool _searching = false;
  String _query = '';

  bool _owned(QishuiPlaylist list, String? userId) =>
      list.kind == 1 || (list.ownerId.isNotEmpty && list.ownerId == userId);

  Future<void> _edit({required bool create}) async {
    final owner = ref.read(qishuiRepositoryProvider);
    if (create) {
      await showQishuiCreatePlaylist(context, ref);
    } else {
      await showQishuiImportPlaylist(context, ref);
    }
    if (mounted &&
        owner.current &&
        identical(owner, ref.read(qishuiRepositoryProvider))) {
      ref.invalidate(qishuiBrowseProvider('playlists'));
    }
  }

  Future<void> _open(QishuiPlaylist list, String? userId) async {
    final owner = ref.read(qishuiRepositoryProvider);
    await Navigator.of(context).push(
      betaContentRoute<void>(
        QishuiPlaylistPage(
          playlist: list,
          owned: _owned(list, userId),
          navigationIndex: 2,
        ),
      ),
    );
    if (mounted &&
        owner.current &&
        identical(owner, ref.read(qishuiRepositoryProvider))) {
      ref.invalidate(qishuiBrowseProvider('playlists'));
    }
  }

  void _openCollection(String view) =>
      context.push('/music/library?view=$view');

  @override
  Widget build(BuildContext context) {
    final provider = qishuiBrowseProvider('playlists');
    final directory = ref.watch(provider);
    final userId = ref.watch(platformAccountProvider).value?.userId;
    final lists = directory.isReloading
        ? null
        : directory.value as List<QishuiPlaylist>?;
    final query = _query.trim().toLowerCase();
    final shown = [
      for (final list in lists ?? const <QishuiPlaylist>[])
        if (list.kind != 1 &&
            switch (_group) {
              _PlaylistGroup.all => true,
              _PlaylistGroup.created => _owned(list, userId),
              _PlaylistGroup.saved =>
                !_owned(list, userId) &&
                    (list.collected == true || list.ownerId.isNotEmpty),
            })
          if (list.name.toLowerCase().contains(query)) list,
    ];
    Future<void> refresh() async {
      final scope = ref.read(qishuiRepositoryProvider).api.browseScope;
      if (scope != null) {
        ref
            .read(qishuiRepositoryProvider)
            .api
            .browseCache
            .revalidateScope(scope);
      }
      ref.invalidate(qishuiBrowseProvider('history'));
      try {
        await ref.refresh(provider.future).then<void>((_) {});
      } on Object {
        // The directory keeps its own error and retry affordance.
      }
    }

    return MusicRefreshIndicator(
      windowsOnly: true,
      onRefresh: refresh,
      child: CustomScrollView(
        key: const PageStorageKey('qishui-desktop-library'),
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(24, 20, 24, 14),
            sliver: SliverToBoxAdapter(
              child: Column(
                spacing: 18,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    spacing: 8,
                    children: [
                      if (widget.showBack)
                        BackButton(
                          onPressed: () => Navigator.maybePop(context),
                        ),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            '音乐库',
                            style: Theme.of(context).textTheme.headlineMedium,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: '刷新音乐库',
                        onPressed: refresh,
                        icon: const Icon(Icons.refresh),
                      ),
                      OutlinedButton(
                        onPressed: () => _edit(create: false),
                        child: const Text('导入'),
                      ),
                      FilledButton(
                        onPressed: () => _edit(create: true),
                        child: const Text('创建歌单'),
                      ),
                    ],
                  ),
                  const QishuiDesktopHeading('常用'),
                  LayoutBuilder(
                    builder: (context, bounds) {
                      final items = [
                        _shortcut(
                          Icons.favorite_rounded,
                          '我喜欢的音乐',
                          () => _openCollection('favorites'),
                        ),
                        _shortcut(
                          Icons.history_rounded,
                          '最近播放',
                          () => _openCollection('recent'),
                        ),
                        _shortcut(
                          Icons.download_rounded,
                          '下载',
                          () => openAudioDownloads(context),
                        ),
                      ];
                      return bounds.maxWidth >= 660
                          ? Row(
                              spacing: 12,
                              children: [
                                for (final item in items) Expanded(child: item),
                              ],
                            )
                          : Column(spacing: 8, children: items);
                    },
                  ),
                  const QishuiDesktopHeading('歌单'),
                  Row(
                    children: [
                      Expanded(
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            for (final group in _PlaylistGroup.values)
                              ChoiceChip(
                                label: Text(group.label),
                                selected: _group == group,
                                onSelected: (_) =>
                                    setState(() => _group = group),
                                showCheckmark: false,
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: _searching ? '关闭歌单筛选' : '筛选歌单',
                        icon: Icon(_searching ? Icons.close : Icons.search),
                        onPressed: () => setState(() {
                          _searching = !_searching;
                          if (!_searching) _query = '';
                        }),
                      ),
                    ],
                  ),
                  if (_searching)
                    TextField(
                      autofocus: true,
                      onChanged: (value) => setState(() => _query = value),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.search),
                        hintText: '输入歌单名',
                      ),
                    ),
                  if (lists == null && directory.isLoading)
                    const MusicSkeletonCovers(width: 135, height: 195)
                  else if (lists == null)
                    TextButton(
                      onPressed: refresh,
                      child: const Text('歌单暂时无法读取，点击重试'),
                    )
                  else if (shown.isEmpty)
                    Text(query.isEmpty ? '这一栏还没有歌单' : '没有匹配的歌单'),
                ],
              ),
            ),
          ),
          if (shown.isNotEmpty)
            QishuiPlaylistGrid(
              lists: shown,
              open: (list) => _open(list, userId),
              showSongCount: true,
            ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              24,
              20,
              24,
              BetaContentInsets.musicBottomOf(context, 20),
            ),
            sliver: SliverToBoxAdapter(
              child: QishuiDesktopRecent(
                onOpen: () => _openCollection('recent'),
                tiles: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _shortcut(IconData icon, String label, VoidCallback open) =>
      QishuiDesktopCard(
        child: ListTile(
          onTap: open,
          leading: Icon(icon),
          title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: const Icon(Icons.chevron_right_rounded),
        ),
      );
}
