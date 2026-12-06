import '../../../app/windows/desktop_search_field.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/windows/desktop_track_row.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../auth/presentation/beta_welcome_page.dart' show betaLoginRoute;
import '../../../shared/widgets/music_activity_indicator.dart';
import '../../../shared/widgets/music_feature_page.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../domain/platform_session.dart';
import '../guest_catalogue.dart';
import '../guest_platform.dart';
import '../qishui/qishui_search_catalog.dart';
import 'platform_feedback.dart';
import 'platform_login_options_page.dart';

final _guestCollectionTracks = FutureProvider.autoDispose
    .family<List<Track>, GuestCollection>((ref, item) => item.load());

class GuestCollectionPage extends ConsumerWidget {
  const GuestCollectionPage({
    required this.platform,
    required this.collection,
    super.key,
  });

  final MusicPlatform platform;
  final GuestCollection collection;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(activeGuestPlatformProvider) == platform;
    final provider = _guestCollectionTracks(collection);
    return MusicFeaturePage(
      title: collection.title,
      child: !current
          ? const MusicFeatureMessage(message: '游客平台已变化，请返回发现页')
          : ref
                .watch(provider)
                .when(
                  loading: () => const Center(child: MusicActivityIndicator()),
                  error: (error, _) => MusicFeatureMessage(
                    message: '$error',
                    onRetry: () => ref.invalidate(provider),
                  ),
                  data: (tracks) => tracks.isEmpty
                      ? const MusicFeatureMessage(message: '平台暂未提供歌曲')
                      : ListView.builder(
                          padding: EdgeInsets.only(
                            bottom: BetaContentInsets.musicBottomOf(context),
                          ),
                          itemCount: tracks.length,
                          itemBuilder: (_, index) => _GuestTrackTile(
                            platform: platform,
                            track: tracks[index],
                          ),
                        ),
                ),
    );
  }
}

class GuestMusicSearchPage extends ConsumerStatefulWidget {
  const GuestMusicSearchPage({required this.platform, super.key});

  final MusicPlatform platform;

  @override
  ConsumerState<GuestMusicSearchPage> createState() =>
      _GuestMusicSearchPageState();
}

class _GuestMusicSearchPageState extends ConsumerState<GuestMusicSearchPage> {
  final _text = TextEditingController();
  final _desktopSearchFocus = FocusNode();
  final _tracks = <String, Track>{};
  final _seenCursors = <String>{};
  Completer<void>? _request;
  String _query = '';
  String _searchId = '';
  String? _cursor;
  Object? _error;

  void _cancel() {
    _request?.complete();
    _request = null;
  }

  @override
  void dispose() {
    _cancel();
    _desktopSearchFocus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _submit(String text) {
    _cancel();
    setState(() {
      _query = text.trim();
      _searchId = QishuiSearchCatalog.newSearchId();
      _tracks.clear();
      _seenCursors.clear();
      _cursor = '0';
      _error = null;
    });
    if (_query.isNotEmpty) unawaited(_load());
  }

  Future<void> _load() async {
    final cursor = _cursor;
    if (cursor == null ||
        _request != null ||
        ref.read(activeGuestPlatformProvider) != widget.platform) {
      return;
    }
    final request = Completer<void>();
    setState(() {
      _request = request;
      _error = null;
    });
    bool current() =>
        mounted &&
        identical(_request, request) &&
        ref.read(activeGuestPlatformProvider) == widget.platform;
    try {
      final result = await ref.read(guestSearchProvider)(
        _query,
        cursor,
        _searchId,
        request.future,
      );
      if (!current()) return;
      setState(() {
        _seenCursors.add(cursor);
        for (final track in result.tracks) {
          _tracks[track.id] = track;
        }
        _cursor = _seenCursors.contains(result.next) ? null : result.next;
      });
    } on Object catch (error) {
      if (current()) setState(() => _error = error);
    } finally {
      if (mounted && identical(_request, request)) {
        setState(() => _request = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = ref.watch(activeGuestPlatformProvider) == widget.platform;
    if (active) ref.watch(guestSearchProvider);
    final tracks = _tracks.values.toList(growable: false);
    return MusicFeaturePage(
      title: '搜索${widget.platform.label}歌曲',
      child: !active
          ? const MusicFeatureMessage(message: '游客平台已变化，请重新打开搜索')
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(22, 12, 22, 12),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: isWindowsDesktop
                        ? DesktopSearchField(
                            key: const ValueKey('guest-search-input'),
                            controller: _text,
                            focus: _desktopSearchFocus,
                            hint: '输入歌曲名或歌手',
                            expanded: true,
                            autofocus: true,
                            onSubmitted: _submit,
                          )
                        : TextField(
                            key: const ValueKey('guest-search-input'),
                            controller: _text,
                            autofocus: true,
                            textInputAction: TextInputAction.search,
                            onSubmitted: _submit,
                            decoration: InputDecoration(
                              hintText: '输入歌曲名或歌手',
                              prefixIcon: const Icon(Icons.search_rounded),
                              suffixIcon: IconButton(
                                tooltip: '搜索',
                                icon: const Icon(Icons.arrow_forward_rounded),
                                onPressed: () {
                                  FocusScope.of(context).unfocus();
                                  _submit(_text.text);
                                },
                              ),
                            ),
                          ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.only(
                      bottom: BetaContentInsets.musicBottomOf(context),
                    ),
                    itemCount: tracks.length + 1,
                    itemBuilder: (_, index) {
                      if (index < tracks.length) {
                        return _GuestTrackTile(
                          platform: widget.platform,
                          track: tracks[index],
                        );
                      }
                      if (_request != null) {
                        return const Center(child: MusicActivityIndicator());
                      }
                      if (_error case final error?) {
                        return MusicFeatureMessage(
                          message: '$error',
                          onRetry: _load,
                        );
                      }
                      if (_query.isEmpty) return const SizedBox.shrink();
                      if (_cursor != null) {
                        return Center(
                          child: TextButton(
                            onPressed: _load,
                            child: const Text('加载更多'),
                          ),
                        );
                      }
                      return tracks.isEmpty
                          ? const MusicFeatureMessage(message: '没有找到歌曲')
                          : const SizedBox.shrink();
                    },
                  ),
                ),
              ],
            ),
    );
  }
}

class _GuestTrackTile extends ConsumerWidget {
  const _GuestTrackTile({required this.platform, required this.track});

  final MusicPlatform platform;
  final Track track;

  Future<void> _play(BuildContext context, WidgetRef ref) async {
    bool current() =>
        context.mounted &&
        ref.read(activeGuestPlatformProvider) == platform &&
        !ref.read(guestPlatformProvider.notifier).switching;
    try {
      await ref
          .read(audioHandlerProvider)
          .playSingleTrack(
            track,
            playbackContext: [track],
            discardRecommendations: true,
            isCurrent: current,
          );
    } on GuestPlatformLoginRequired catch (error) {
      if (!context.mounted || !current()) return;
      final login = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(error.message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('去登录'),
            ),
          ],
        ),
      );
      if (login == true && current() && context.mounted) {
        await Navigator.of(context, rootNavigator: true).push(
          betaLoginRoute<bool>(
            PlatformLoginOptionsPage(platform: error.platform),
          ),
        );
      }
    } on Object catch (error) {
      if (current() && context.mounted) showPlatformFailure(context, error);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => isWindowsDesktop
      ? DesktopTrackRow(
          key: ValueKey('guest-track-${track.id}'),
          track: track,
          onPlay: () => _play(context, ref),
          trailing: const Icon(Icons.play_arrow_rounded, size: 20),
        )
      : ListTile(
          key: ValueKey('guest-track-${track.id}'),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 22,
            vertical: 4,
          ),
          leading: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TrackArtwork(track: track, width: 48, height: 48),
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            track.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: const Icon(Icons.play_arrow_rounded),
          onTap: () => _play(context, ref),
        );
}
