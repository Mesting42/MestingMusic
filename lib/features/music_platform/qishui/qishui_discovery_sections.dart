import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../core/cache/cached_browse_provider.dart';
import 'qishui_browse_providers.dart';
import 'qishui_desktop_sections.dart';
import 'qishui_desktop_playlist_rail.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../domain/platform_session.dart';
import '../guest_catalogue.dart';
import '../presentation/guest_music_pages.dart';
import 'qishui_discovery_catalog.dart';
import 'qishui_models.dart';
import 'qishui_playlist_page.dart';
import 'qishui_providers.dart';
import 'qishui_repository.dart';
import 'qishui_track_widgets.dart';

QishuiRepository _music(Ref ref, bool guest) =>
    ref.watch(guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider);

Future<void> _abortOnDispose(Ref ref) {
  final abort = Completer<void>();
  ref.onDispose(abort.complete);
  return abort.future;
}

final qishuiDiscoveryChartsProvider = FutureProvider.autoDispose
    .family<List<QishuiChart>, bool>((ref, guest) {
      final catalog = QishuiDiscoveryCatalog(_music(ref, guest));
      final abort = _abortOnDispose(ref);
      return cachedBrowse(ref, () => catalog.charts(abort));
    }, retry: (_, _) => null);

final _scenesProvider = FutureProvider.autoDispose
    .family<List<QishuiFeedMode>, bool>(
      (ref, guest) => QishuiDiscoveryCatalog(
        _music(ref, guest),
      ).scenes(_abortOnDispose(ref)),
      retry: (_, _) => null,
    );

final _recommendationsProvider = FutureProvider.autoDispose
    .family<List<Track>, bool>((ref, guest) {
      final music = _music(ref, guest);
      final abort = _abortOnDispose(ref);
      return cachedBrowse(ref, () => music.feed(abortTrigger: abort));
    }, retry: (_, _) => null);

final _playlistSquareProvider = FutureProvider.autoDispose
    .family<QishuiPlaylistSquare, ({bool guest, int category})>((ref, request) {
      final catalog = QishuiDiscoveryCatalog(_music(ref, request.guest));
      final abort = _abortOnDispose(ref);
      return cachedBrowse(
        ref,
        () => catalog.playlistSquare(request.category, abort),
      );
    }, retry: (_, _) => null);

void refreshQishuiDiscoverySections(WidgetRef ref, bool guest) {
  ref.invalidate(qishuiDiscoveryChartsProvider(guest));
  ref.invalidate(_recommendationsProvider(guest));
}

class QishuiDiscoverySections extends ConsumerWidget {
  const QishuiDiscoverySections({
    required this.guest,
    this.search = false,
    super.key,
  });

  final bool guest;
  final bool search;

  void _openTracks(
    BuildContext context,
    String title,
    Future<List<Track>> Function(Future<void>? abort) load,
  ) {
    Navigator.of(context).push(
      betaContentRoute<void>(
        guest
            ? GuestCollectionPage(
                platform: MusicPlatform.qishui,
                collection: GuestCollection(title, () => load(null)),
              )
            : QishuiTrackPage(title: title, load: load),
      ),
    );
  }

  Widget _windowsDiscovery(BuildContext context, WidgetRef ref) {
    final tracks = _recommendationsProvider(guest);
    final charts = qishuiDiscoveryChartsProvider(guest);
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          QishuiDesktopPair(
            firstFlex: 3,
            secondFlex: 1,
            first: _Section<List<Track>>(
              title: '推荐歌曲',
              state: ref.watch(tracks),
              retry: () => ref.invalidate(tracks),
              rowHeight: 64,
              content: (items) {
                if (items.isEmpty) return null;
                Widget column(Iterable<Track> rows) => QishuiDesktopCard(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  child: Column(
                    children: [
                      for (final track in rows)
                        QishuiTrackTile(track: track, compact: true),
                    ],
                  ),
                );
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (items.length <= 3)
                      column(items)
                    else
                      QishuiDesktopPair(
                        minWidth: 490,
                        firstFlex: 1,
                        secondFlex: 1,
                        first: column(items.take(3)),
                        second: column(items.skip(3).take(3)),
                      ),
                    if (items.length > 6)
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () =>
                              _openTracks(context, '推荐歌曲', (_) async => items),
                          child: const Text('查看全部推荐'),
                        ),
                      ),
                  ],
                );
              },
            ),
            second: _Section<List<QishuiChart>>(
              title: '排行榜',
              state: ref.watch(charts),
              retry: () => ref.invalidate(charts),
              rowHeight: 64,
              content: (items) => items.isEmpty
                  ? null
                  : Column(
                      spacing: 8,
                      children: [
                        for (final chart in items)
                          QishuiDesktopCard(
                            child: ListTile(
                              dense: true,
                              leading: const Icon(Icons.leaderboard_outlined),
                              title: Text(
                                chart.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                chart.tracks
                                    .take(2)
                                    .map((track) => track.title)
                                    .join(' · '),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: const Icon(
                                Icons.chevron_right_rounded,
                                size: 17,
                              ),
                              onTap: () => _openTracks(
                                context,
                                chart.title,
                                (_) async => chart.tracks,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ),
          QishuiDesktopScenes(
            guest: guest,
            open: (title, load) {
              _openTracks(context, title, load);
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (isWindowsDesktop) {
      return search
          ? _PlaylistSections(guest: guest)
          : _windowsDiscovery(context, ref);
    }
    final scenes = _scenesProvider(guest);
    final charts = qishuiDiscoveryChartsProvider(guest);
    final recommendations = _recommendationsProvider(guest);
    final music = ref.watch(
      guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(search ? 0 : 24, 18, search ? 0 : 24, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (search) _PlaylistSections(guest: guest),
          if (!search)
            _Section<List<Track>>(
              title: '推荐歌曲',
              state: ref.watch(recommendations),
              retry: () => ref.invalidate(recommendations),
              content: (tracks) => tracks.isEmpty
                  ? null
                  : Column(
                      children: [
                        for (final track in tracks.take(6))
                          QishuiTrackTile(track: track),
                        if (tracks.length > 6)
                          Align(
                            alignment: Alignment.centerRight,
                            child: TextButton(
                              onPressed: () => _openTracks(
                                context,
                                '推荐歌曲',
                                (_) async => tracks,
                              ),
                              child: const Text('查看全部推荐'),
                            ),
                          ),
                      ],
                    ),
            ),
          _Section<List<QishuiFeedMode>>(
            title: '场景音乐',
            state: ref.watch(scenes),
            retry: () => ref.invalidate(scenes),
            content: (modes) => modes.isEmpty
                ? null
                : Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in modes)
                        ActionChip(
                          avatar: const Icon(Icons.headphones_outlined),
                          label: Text(mode.name),
                          onPressed: () => _openTracks(
                            context,
                            mode.name,
                            (abort) =>
                                music.feed(mode: mode, abortTrigger: abort),
                          ),
                        ),
                    ],
                  ),
          ),
          _Section<List<QishuiChart>>(
            title: '排行榜',
            state: ref.watch(charts),
            retry: () => ref.invalidate(charts),
            content: (items) => items.isEmpty
                ? null
                : Column(
                    children: [
                      for (final chart in items)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.leaderboard_outlined),
                          title: Text(chart.title),
                          subtitle: Text(
                            chart.tracks
                                .take(3)
                                .map((track) => track.title)
                                .join(' · '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () => _openTracks(
                            context,
                            chart.title,
                            (_) async => chart.tracks,
                          ),
                        ),
                    ],
                  ),
          ),
          if (search)
            const ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('新碟上架'),
              subtitle: Text('汽水当前没有可用的新碟目录'),
            ),
        ],
      ),
    );
  }
}

class _PlaylistSections extends ConsumerStatefulWidget {
  const _PlaylistSections({required this.guest});

  final bool guest;

  @override
  ConsumerState<_PlaylistSections> createState() => _PlaylistSectionsState();
}

class _PlaylistSectionsState extends ConsumerState<_PlaylistSections> {
  int _category = 0;

  void _openPlaylist(QishuiPlaylist playlist) {
    final music = ref.read(
      widget.guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
    );
    Navigator.of(context).push(
      betaContentRoute<void>(
        widget.guest
            ? GuestCollectionPage(
                platform: MusicPlatform.qishui,
                collection: GuestCollection(
                  playlist.name,
                  () async => (await music.playlistPage(playlist.id)).items,
                ),
              )
            : QishuiPlaylistPage(
                playlist: playlist,
                owned: playlist.ownerId == music.api.session?.userId,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final popular = _playlistSquareProvider((guest: widget.guest, category: 0));
    final selected = _playlistSquareProvider((
      guest: widget.guest,
      category: _category,
    ));
    final square = ref.watch(popular);
    final category = _category == 0 ? null : ref.watch(selected);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Section<QishuiPlaylistSquare>(
          title: '主题歌单',
          state: square,
          retry: () => ref.invalidate(popular),
          content: (result) {
            if (result.categories.isEmpty) return null;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final category in result.categories)
                      ChoiceChip(
                        label: Text(category.title),
                        selected: category.id == _category,
                        onSelected: (on) => setState(() {
                          _category = on ? category.id : 0;
                        }),
                      ),
                  ],
                ),
                if (category != null)
                  _Section<QishuiPlaylistSquare>(
                    state: category,
                    retry: () => ref.invalidate(selected),
                    content: (result) => _playlistCards(result.playlists),
                  ),
              ],
            );
          },
        ),
        _Section<QishuiPlaylistSquare>(
          title: '热门歌单',
          state: square,
          retry: () => ref.invalidate(popular),
          content: (result) => _playlistCards(result.playlists),
        ),
      ],
    );
  }

  Widget? _playlistCards(List<QishuiPlaylist> playlists) {
    if (playlists.isEmpty) return null;
    if (isWindowsDesktop) {
      return QishuiDesktopPlaylistRail(
        playlists: playlists,
        open: _openPlaylist,
        visibleAtWideWidth: 4,
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final columns = (constraints.maxWidth / 150).floor().clamp(1, 6);
        final width = (constraints.maxWidth - (columns - 1) * gap) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final playlist in playlists.take(columns * 2))
              SizedBox(
                width: width,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _openPlaylist(playlist),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AspectRatio(
                        aspectRatio: 1,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: ArtworkImage(
                            uri: playlist.cover,
                            fit: BoxFit.cover,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        playlist.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Section<T> extends StatelessWidget {
  const _Section({
    this.title,
    required this.state,
    required this.content,
    required this.retry,
    this.rowHeight = 64,
  });

  final String? title;
  final AsyncValue<T> state;
  final Widget? Function(T) content;
  final VoidCallback retry;
  final double rowHeight;

  @override
  Widget build(BuildContext context) {
    final body = state.when(
      skipError: true,
      loading: () => MusicSkeletonLoading(
        label: title == null ? '正在加载歌单' : '正在加载$title',
        onRetry: retry,
        child: MusicSkeletonRows(count: 2, rowHeight: rowHeight),
      ),
      error: (_, _) => Row(
        children: [
          const Expanded(child: Text('汽水内容暂时无法加载')),
          TextButton(onPressed: retry, child: const Text('重试')),
        ],
      ),
      data: (value) => content(value) ?? const Text('汽水暂未返回此栏内容'),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (title case final title?) ...[
            Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
            const SizedBox(height: 12),
          ],
          body,
        ],
      ),
    );
  }
}

/// The Music and Discover pages use the same loaded scene catalogue and
/// present each mode as an entry into the existing paged track flow.
class QishuiDesktopScenes extends ConsumerWidget {
  const QishuiDesktopScenes({
    required this.guest,
    required this.open,
    super.key,
  });

  final bool guest;
  final void Function(
    String title,
    Future<List<Track>> Function(Future<void>?) load,
  )
  open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = qishuiDesktopModesProvider(guest);
    final music = ref.watch(
      guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
    );
    return _Section<List<QishuiFeedMode>>(
      title: '场景音乐',
      state: ref.watch(provider),
      retry: () => ref.invalidate(provider),
      rowHeight: 56,
      content: (modes) {
        final scenes = modes
            .where((mode) => mode.preference.containsKey('scene_mode_id'))
            .toList();
        if (scenes.isEmpty) return null;
        Widget chip(QishuiFeedMode mode) => ActionChip(
          avatar: const Icon(Icons.headphones_outlined, size: 17),
          label: Text(mode.name),
          onPressed: () => open(
            mode.name,
            (abort) => music.feed(mode: mode, abortTrigger: abort),
          ),
        );
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final mode in scenes.take(6)) chip(mode),
            if (scenes.length > 6)
              MenuAnchor(
                menuChildren: [
                  for (final mode in scenes.skip(6))
                    MenuItemButton(
                      onPressed: () => open(
                        mode.name,
                        (abort) => music.feed(mode: mode, abortTrigger: abort),
                      ),
                      child: Text(mode.name),
                    ),
                ],
                builder: (context, controller, _) => ActionChip(
                  avatar: const Icon(Icons.expand_more_rounded, size: 17),
                  label: const Text('更多场景'),
                  onPressed: () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
                ),
              ),
          ],
        );
      },
    );
  }
}
