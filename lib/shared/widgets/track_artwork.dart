import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/distribution_channel.dart';
import '../../features/music_platform/data/platform_artwork.dart';
import '../../features/music_platform/platform_artwork_providers.dart';
import '../models/track.dart';
import 'artwork_image.dart';
import 'artwork_viewport_work.dart';

/// A song-aware image boundary. Generic artwork (avatars, local themes) never
/// depends on platform metadata. A missing or failed cover uses candidates
/// from this recording, then one exact-ID metadata repair where available.
class TrackArtwork extends ConsumerStatefulWidget {
  const TrackArtwork({
    required this.track,
    this.width,
    this.height,
    this.decodeWidth,
    this.decodeHeight,
    this.fit = BoxFit.cover,
    this.retryOnNetworkError = true,
    this.decodedFrameBuilder,
    this.unavailableBuilder,
    super.key,
  });
  final Track track;
  final double? width, height, decodeWidth, decodeHeight;
  final BoxFit fit;
  final bool retryOnNetworkError;
  final ArtworkFrameBuilder? decodedFrameBuilder;

  /// A collection may advance to the next recording after this one exhausts
  /// its own artwork candidates and metadata repair.
  final WidgetBuilder? unavailableBuilder;
  @override
  ConsumerState<TrackArtwork> createState() => _TrackArtworkState();
}

class _TrackArtworkState extends ConsumerState<TrackArtwork> {
  final _rejected = <String>{};
  late List<String> _candidates;
  PlatformArtworkRepository? _repository;
  ArtworkViewportWork? _viewport;
  ArtworkWorkRequest? _work;
  String? _recovered;
  bool _requested = false;
  bool _refreshed = false;
  bool _pending = false;
  bool _active = true;
  int _generation = 0;

  bool get _canRepair =>
      DistributionChannel.isBeta &&
      PlatformArtworkRepository.lookupId(widget.track) != null;

  @override
  void initState() {
    super.initState();
    _readCandidates();
  }

  void _readCandidates() {
    final track = widget.track;
    _candidates =
        {
              for (final uri in [track.coverAsset, ...track.coverAlternatives])
                if (uri.trim().isNotEmpty) canonicalArtworkUri(uri),
            }
            .where((uri) {
              if (!_canRepair) return true;
              return PlatformArtwork.normalize(uri).isNotEmpty ||
                  uri.startsWith('assets/') ||
                  uri.startsWith('file:') ||
                  uri.startsWith('/') ||
                  RegExp(r'^[A-Za-z]:[\\/]').hasMatch(uri);
            })
            .toList(growable: false);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _updateViewport();
    artworkWorkQueue.wake();
  }

  void _updateViewport() {
    final viewport = _canRepair
        ? ArtworkViewportWork.maybeOf(
            context,
            () => mounted && _active ? context : null,
          )
        : null;
    if (!ArtworkViewportWork.sameSurface(_viewport, viewport)) {
      _cancelPending();
      _viewport = viewport;
    }
  }

  @override
  void didUpdateWidget(covariant TrackArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    final old = oldWidget.track;
    final track = widget.track;
    if (old.id != track.id ||
        old.source != track.source ||
        old.platformSongId != track.platformSongId ||
        old.coverAsset != track.coverAsset ||
        !listEquals(old.coverAlternatives, track.coverAlternatives)) {
      _reset();
      _readCandidates();
      _updateViewport();
    }
  }

  void _cancelPending() {
    if (!_pending) return;
    ++_generation;
    _work?.cancel();
    _work = null;
    _requested = false;
    _pending = false;
  }

  void _reset() {
    _cancelPending();
    _recovered = null;
    _requested = false;
    _refreshed = false;
    _rejected.clear();
  }

  void _repair({bool refresh = false}) {
    if (_requested || !TickerMode.valuesOf(context).enabled) return;
    final repository = _repository!;
    final track = widget.track;
    final generation = ++_generation;
    _requested = _pending = true;
    Future<void> load() async {
      _work = null;
      _refreshed |= refresh;
      final result = await repository.resolve(track, refresh: refresh);
      if (!mounted || !_active || generation != _generation) return;
      setState(() {
        _pending = false;
        final cover = canonicalArtworkUri(result);
        // A transient CDN failure can leave the correct catalog URL intact.
        // This one metadata repair may retry that URL. _requested remains set,
        // so another failure cannot start a metadata/image recovery loop.
        if (cover.isNotEmpty) {
          _rejected.remove(cover);
          _recovered = cover;
        }
      });
    }

    final viewport = _viewport;
    if (viewport == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active && generation == _generation) {
          unawaited(load());
        }
      });
    } else {
      _work = artworkWorkQueue.schedule(
        ArtworkWorkPhase.repair,
        viewport,
        load,
      );
    }
  }

  @override
  void deactivate() {
    _active = false;
    _cancelPending();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  @override
  void dispose() {
    _cancelPending();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final repository = _canRepair
        ? ref.watch(platformArtworkRepositoryProvider)
        : null;
    if (!identical(repository, _repository)) {
      _reset();
      _repository = repository;
    }
    final candidate =
        (_rejected.contains(_recovered) ? null : _recovered) ??
        _candidates.where((value) => !_rejected.contains(value)).firstOrNull;
    if (candidate == null && repository != null) {
      _repair(refresh: _rejected.isNotEmpty);
    }
    final unavailable = widget.unavailableBuilder;
    if (candidate == null && !_pending && unavailable != null) {
      return unavailable(context);
    }
    final handlesFailure =
        repository != null || _candidates.length > 1 || unavailable != null;
    final canRetry = repository != null || _rejected.isNotEmpty;
    final last = _rejected.lastOrNull;
    final uri = candidate ?? (track.source == TrackSource.qishui ? last : null);
    return ArtworkImage(
      frameOwner: '${track.source.name}:${track.id}',
      uri: uri ?? '',
      awaitingSource: _pending,
      width: widget.width,
      height: widget.height,
      decodeWidth: widget.decodeWidth,
      decodeHeight: widget.decodeHeight,
      fit: widget.fit,
      retryOnNetworkError: widget.retryOnNetworkError,
      decodedFrameBuilder: widget.decodedFrameBuilder,
      onLoadFailure: handlesFailure && candidate != null
          ? () {
              if (!mounted || !_active) return;
              setState(() {
                _rejected.add(candidate);
                // A catalogue URL found on the first pass can itself be stale.
                // Permit one live lookup before falling back to the retry UI.
                if (track.source == TrackSource.kugou &&
                    candidate == _recovered &&
                    !_refreshed) {
                  _requested = false;
                }
              });
            }
          : null,
      onRetry: canRetry
          ? () {
              setState(() {
                _reset();
                if (repository != null) {
                  _repair(refresh: true);
                }
              });
            }
          : null,
    );
  }
}
