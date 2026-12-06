import '../../../shared/widgets/beta_glass_controls.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../library/library_providers.dart';
import '../data/platform_search_repository.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import 'platform_design.dart';

Future<Track?> pickKugouChatSong(BuildContext context, PlatformSession owner) =>
    Navigator.of(
      context,
    ).push<Track>(betaContentRoute<Track>(KugouChatSongPicker(owner: owner)));

/// Shares the normal catalogue and cloud-library readers. Picking a song only
/// returns its catalogue identity. The chat owns the eventual send receipt.
class KugouChatSongPicker extends ConsumerStatefulWidget {
  const KugouChatSongPicker({required this.owner, super.key});

  final PlatformSession owner;

  @override
  ConsumerState<KugouChatSongPicker> createState() =>
      _KugouChatSongPickerState();
}

class _KugouChatSongPickerState extends ConsumerState<KugouChatSongPicker> {
  final _search = TextEditingController();
  final _songs = <Track>[];
  final _playlists = <UserPlaylist>[];
  Completer<void>? _abort;
  UserPlaylist? _playlist;
  String _query = '', _error = '';
  int _tab = 0, _revision = 0, _next = 0;
  bool _busy = false, _more = false;

  bool get _current {
    if (!mounted) return false;
    final owner = ref.read(platformAccountProvider).value;
    return owner?.ownerId == widget.owner.ownerId &&
        owner?.token == widget.owner.token &&
        owner?.kugouStandardToken == widget.owner.kugouStandardToken;
  }

  Future<void> _load({bool more = false}) async {
    if (!_current || more && _busy) return;
    final revision = ++_revision;
    _abort?.complete();
    final abort = _abort = Completer<void>();
    setState(() {
      _busy = true;
      _error = '';
      if (!more) {
        _songs.clear();
        _playlists.clear();
        _next = 0;
        _more = false;
      }
    });
    try {
      if (_tab == 0) {
        if (_query.isEmpty) return;
        final page = await PlatformSearchRepository(
          ref.read(musicPlatformApiProvider),
        ).search(_query, page: _next + 1, abortTrigger: abort.future);
        if (!_current || revision != _revision) return;
        _songs.addAll(page.tracks);
        _next++;
        _more = page.hasMore;
      } else {
        final library = ref.read(libraryRepositoryProvider);
        if (library.ownerId != widget.owner.ownerId) {
          throw StateError('Account changed');
        }
        final playlist = _playlist;
        if (playlist == null) {
          final page = await library.playlistDirectoryPage(offset: _next);
          if (!_current || revision != _revision) return;
          _playlists.addAll(page.items);
          _next = page.nextOffset;
          _more = page.hasMore;
        } else {
          final page = await library.playlistPage(playlist.id, offset: _next);
          if (!_current || revision != _revision) return;
          _songs.addAll(page.items);
          _next = page.nextOffset;
          _more = page.hasMore;
        }
      }
    } on Object {
      if (_current && revision == _revision) {
        _error = '歌曲暂时无法读取，请重试';
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _revision++;
    _abort?.complete();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ref.watch(platformAccountProvider).value;
    if (owner?.ownerId != widget.owner.ownerId || !_current) {
      return const PlatformPageFrame(
        title: '分享歌曲',
        child: Center(child: Text('酷狗账号已变化，请重新选择')),
      );
    }
    return PlatformPageFrame(
      title: '分享歌曲',
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (final (tab, label) in const [(0, '搜索'), (1, '云音乐歌单')])
                TextButton(
                  onPressed: () {
                    _tab = tab;
                    _playlist = null;
                    unawaited(_load());
                  },
                  child: Text(
                    label,
                    style: TextStyle(
                      fontWeight: _tab == tab
                          ? FontWeight.w700
                          : FontWeight.w400,
                    ),
                  ),
                ),
            ],
          ),
          if (_tab == 0)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: TextField(
                controller: _search,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: '搜索歌曲或歌手',
                  suffixIcon: IconButton(
                    tooltip: '搜索',
                    icon: const Icon(CupertinoIcons.search),
                    onPressed: () {
                      _query = _search.text.trim();
                      FocusManager.instance.primaryFocus?.unfocus();
                      unawaited(_load());
                    },
                  ),
                ),
                onSubmitted: (value) {
                  _query = value.trim();
                  unawaited(_load());
                },
              ),
            ),
          if (_playlist case final playlist?)
            ListTile(
              leading: BetaGlassBackButton(
                label: '返回歌单',
                onPressed: () {
                  _playlist = null;
                  unawaited(_load());
                },
              ),
              title: Text(playlist.name),
            ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.only(
                bottom: MediaQuery.paddingOf(context).bottom + 24,
              ),
              children: [
                if (_tab == 1 && _playlist == null)
                  for (final playlist in _playlists)
                    ListTile(
                      leading: const Icon(CupertinoIcons.music_albums),
                      title: Text(playlist.name),
                      trailing: const Icon(CupertinoIcons.chevron_right),
                      onTap: () {
                        _playlist = playlist;
                        unawaited(_load());
                      },
                    ),
                for (final song in _songs)
                  ListTile(
                    leading: const Icon(CupertinoIcons.music_note_2),
                    title: Text(song.title, maxLines: 2),
                    subtitle: Text(song.artist, maxLines: 1),
                    trailing: const Text('发送'),
                    onTap: () {
                      if (_current) Navigator.of(context).pop(song);
                    },
                  ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: CupertinoActivityIndicator(),
                  )
                else if (_error.isNotEmpty)
                  TextButton(onPressed: _load, child: Text(_error))
                else if (_more)
                  TextButton(
                    onPressed: () => _load(more: true),
                    child: const Text('加载更多'),
                  )
                else if (_songs.isEmpty &&
                    _playlists.isEmpty &&
                    (_tab == 1 || _query.isNotEmpty))
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('暂无歌曲')),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
