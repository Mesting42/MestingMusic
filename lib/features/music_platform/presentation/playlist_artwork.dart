import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../shared/utils/media_uri.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/artwork_viewport_work.dart';
import '../../library/library_providers.dart';
import '../../../shared/widgets/playlist_play_count_badge.dart';
import '../data/cloud_library_repository.dart';
import '../data/platform_library_repository.dart';

/// Playlist artwork keeps its own identity through metadata changes. Repair
/// comes from this list's first actual track and starts only inside the viewport.
class PlaylistArtwork extends ConsumerWidget {
  const PlaylistArtwork({
    required this.playlist,
    required this.width,
    required this.height,
    this.fit = BoxFit.cover,
    super.key,
  });

  final UserPlaylist playlist;
  final double width, height;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryRepositoryProvider);
    final repository = library is PlatformLibraryRepository ? library : null;
    return PlaylistPlayCountOverlay(
      count: library is CloudLibraryRepository
          ? library.publicPlaylistPlayCount(playlist.id)
          : null,
      compact: width < 88,
      child: _PlaylistFrame(
        key: ValueKey((playlist.ownerId, playlist.id, repository)),
        playlist: playlist,
        repository: repository,
        width: width,
        height: height,
        fit: fit,
      ),
    );
  }
}

class _PlaylistFrame extends StatefulWidget {
  const _PlaylistFrame({
    required this.playlist,
    required this.repository,
    required this.width,
    required this.height,
    required this.fit,
    super.key,
  });
  final UserPlaylist playlist;
  final PlatformLibraryRepository? repository;
  final double width, height;
  final BoxFit fit;

  @override
  State<_PlaylistFrame> createState() => _PlaylistFrameState();
}

class _PlaylistFrameState extends State<_PlaylistFrame> {
  ArtworkViewportWork? _viewport;
  ArtworkWorkRequest? _request;
  String _fallback = '';
  bool _requested = false, _loading = false, _active = true;
  bool _scheduled = false;
  int _generation = 0;

  String get _primary => canonicalArtworkUri(widget.playlist.coverAsset ?? '');
  String get _id => widget.playlist.id;
  bool get _canRepair => widget.repository?.ownerId == widget.playlist.ownerId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = ArtworkViewportWork.maybeOf(
      context,
      () => mounted && _active ? context : null,
    );
    if (!ArtworkViewportWork.sameSurface(_viewport, next)) {
      _viewport = next;
      _request?.cancel();
      _request = null;
      _scheduled = false;
    }
    _scheduleMissing();
    artworkWorkQueue.wake();
  }

  @override
  void didUpdateWidget(covariant _PlaylistFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playlist.coverAsset != oldWidget.playlist.coverAsset) {
      _generation++;
      _request?.cancel();
      _request = null;
      _scheduled = false;
      _loading = _requested = false;
      _fallback = '';
      _scheduleMissing();
    }
  }

  void _scheduleMissing() {
    if (_primary.isEmpty) _schedule();
  }

  void _schedule({bool retry = false}) {
    if (!_active || !_canRepair || _loading || (_requested && !retry)) return;
    if (_scheduled || !TickerMode.valuesOf(context).enabled) return;
    final viewport = _viewport;
    final generation = _generation;
    _scheduled = true;
    Future<void> run() async {
      if (!mounted || !_active || generation != _generation) return;
      _scheduled = false;
      _request = null;
      setState(() => _loading = _requested = true);
      try {
        final cover = await widget.repository!.firstSongCover(
          _id,
          refresh: retry,
        );
        if (!mounted || !_active || generation != _generation) return;
        if (cover.isNotEmpty &&
            artworkContentIdentity(cover) != artworkContentIdentity(_primary)) {
          _fallback = cover;
        }
      } on Object {
        // The list stays navigable and the artwork's explicit retry remains.
      } finally {
        if (mounted && _active && generation == _generation) {
          setState(() => _loading = false);
        }
      }
    }

    if (viewport != null) {
      _request = artworkWorkQueue.schedule(
        ArtworkWorkPhase.repair,
        viewport,
        run,
      );
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(run()));
    }
  }

  @override
  void deactivate() {
    _active = false;
    _generation++;
    _request?.cancel();
    _request = null;
    _scheduled = false;
    if (_loading) _requested = false;
    _loading = false;
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  @override
  Widget build(BuildContext context) {
    final cacheKey = 'playlist-cover:${widget.playlist.ownerId}:$_id';
    return ArtworkImage(
      uri: _fallback.isEmpty ? _primary : _fallback,
      width: widget.width,
      height: widget.height,
      fit: widget.fit,
      frameOwner: cacheKey,
      persistentNetworkCacheKey: cacheKey,
      awaitingSource:
          _canRepair && (_loading || (_primary.isEmpty && !_requested)),
      retryOnNetworkError: true,
      onLoadFailure: _canRepair ? _schedule : null,
      onRetry: _canRepair ? () => _schedule(retry: true) : null,
    );
  }
}
