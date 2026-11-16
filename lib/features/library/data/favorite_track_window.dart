import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import '../../../shared/models/track.dart';
import '../../../shared/models/track_page.dart';
import 'library_repository.dart';
import '../../../core/cache/collection_snapshot_store.dart';
import '../../music_platform/data/track_page_utils.dart';

/// One account-owned collection lifecycle. Prepared catalogues fill and persist
/// independently of scrolling; legacy callers can still request a page window.
class FavoriteTrackWindow extends ChangeNotifier {
  FavoriteTrackWindow(
    this.repository, {
    this.playlistId,
    this.readPage,
    this.prepareAll = false,
    this.snapshotKey,
    CollectionSnapshotStore? snapshots,
    Stream<TrackPage>? preview,
  }) {
    _snapshots =
        snapshots ?? (prepareAll ? repository.collectionSnapshots : null);
    unawaited(_start(preview));
  }

  /// Restore the complete catalogue alongside its remote stream. One
  /// controller is retained by the provider across navigation; scrolling never
  /// owns synchronization and returning does not reconstruct earlier pages.
  Future<void> _start(Stream<TrackPage>? preview) async {
    if (prepareAll) _restoring = _restoreSnapshot();
    if (_disposed) return;
    _subscription =
        (preview ??
                (playlistId == null
                    ? repository.watchFavoritePreview()
                    : repository.watchPlaylistPreview(playlistId!)))
            .listen(
              (page) => unawaited(_replacePreview(page)),
              onError: (Object failure, StackTrace stack) {
                if (!_firstRemote.isCompleted) _firstRemote.complete();
                error = failure;
                loading = false;
                if (!_hasValue) _updates.addError(failure, stack);
                _notify();
              },
            );
  }

  Future<void> _restoreSnapshot() async {
    try {
      final saved = await _snapshots?.read(_collectionId);
      if (_disposed) return;
      if (saved != null && !_completeSnapshot) {
        final refreshFailure = error;
        _completeSnapshot = true;
        _publish(
          saved.tracks,
          TrackPage(
            saved.tracks,
            offset: 0,
            nextOffset: saved.total,
            total: saved.total,
            hasMore: false,
          ),
        );
        if (refreshFailure != null) {
          error = refreshFailure;
          _notify();
        }
      }
    } on Object {
      // A damaged mirror must not disable normal platform browsing.
    }
  }

  final LibraryRepository repository;
  final bool prepareAll;
  CollectionSnapshotStore? _snapshots;
  final String? snapshotKey;
  String get _collectionId =>
      snapshotKey ??
      (playlistId == null ? 'favorites' : 'playlist:$playlistId');
  bool _completeSnapshot = false;
  Future<void>? _preparing;
  Future<void>? _restoring;
  final _firstRemote = Completer<void>();
  final String? playlistId;
  final Future<TrackPage> Function(int offset, int limit)? readPage;
  Future<TrackPage> _page({
    int offset = 0,
    int limit = 30,
    String query = '',
  }) => readPage != null
      ? readPage!(offset, limit)
      : playlistId == null
      ? repository.favoritePage(offset: offset, limit: limit, query: query)
      : repository.playlistPage(playlistId!, offset: offset, limit: limit);
  final _updates = StreamController<List<Track>>.broadcast(sync: true);
  StreamSubscription<TrackPage>? _subscription;
  List<Track> items = const [];
  int? total;
  int _offset = 0, _generation = 0;
  bool hasMore = true, loading = true, _hasValue = false, _disposed = false;
  Object? error;
  bool get hasValue => _hasValue;
  Future<void> get preparation => _preparing ?? Future.value();

  Stream<List<Track>> get stream => Stream.multi((sink) {
    final subscription = _updates.stream.listen(
      sink.add,
      onError: sink.addError,
      onDone: sink.close,
    );
    if (_hasValue) sink.add(items);
    if (error != null && !_hasValue) sink.addError(error!);
    sink.onCancel = subscription.cancel;
  });

  /// Appending a visible page does not invalidate complete membership. Only a
  /// replacement snapshot advances this revision and refreshes the ID index.
  Stream<int> get revisions => stream.map((_) => _generation).distinct();

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _publish(List<Track> tracks, TrackPage last) {
    items = List.unmodifiable(tracks);
    total = last.total ?? (last.hasMore ? total : last.nextOffset);
    _offset = last.nextOffset;
    hasMore = last.hasMore;
    loading = false;
    error = null;
    _hasValue = true;
    _updates.add(items);
    _notify();
  }

  Future<void> _replacePreview(TrackPage first) async {
    if (prepareAll) {
      final future = _prepareCollection(first);
      _preparing = future;
      if (!_firstRemote.isCompleted) _firstRemote.complete();
      await future;
      if (identical(_preparing, future)) _preparing = null;
      return;
    }
    final generation = ++_generation;
    loading = true;
    final wanted = math.max(first.items.length, items.length);
    final staged = <Track>[...first.items];
    final seen = staged.map((t) => t.id).toSet();
    var page = first;
    try {
      // Refresh only the already-browsed window, preserving its scroll extent
      // and the previous usable snapshot until the replacement is complete.
      while (page.hasMore && staged.length < wanted) {
        final next = await _page(offset: page.nextOffset);
        if (_disposed || generation != _generation) return;
        if (next.nextOffset <= page.nextOffset) {
          throw StateError('收藏分页未前进，请重试');
        }
        staged.addAll(next.items.where((track) => seen.add(track.id)));
        page = next;
      }
      if (!_disposed && generation == _generation) _publish(staged, page);
    } catch (failure) {
      if (_disposed || generation != _generation) return;
      error = failure;
      loading = false;
      if (!_hasValue) _updates.addError(failure);
      _notify();
    }
  }

  Future<void> _prepareCollection(TrackPage first) async {
    final generation = ++_generation;
    bool current() => !_disposed && generation == _generation;
    final staged = <Track>[];
    final seen = <String>{};
    var page = first;
    var published = Stopwatch()..start();
    try {
      while (true) {
        if (!current()) return;
        staged.addAll(page.items.where((t) => seen.add(t.id)));
        // Never replace a complete saved list with a partial server response.
        // First visits get their first screen immediately, then bounded batches
        // while sync continues independently of scroll speed or visibility.
        if (!_completeSnapshot &&
            page.hasMore &&
            (items.isEmpty || published.elapsedMilliseconds >= 120)) {
          _publish(staged, page);
          published.reset();
        }
        if (!page.hasMore) break;
        final offset = page.nextOffset;
        final next = await _page(offset: offset, limit: 200);
        if (!current()) return;
        if (next.nextOffset <= offset ||
            next.nextOffset > 200000 ||
            page.total != null &&
                next.total != null &&
                page.total != next.total) {
          throw StateError('歌曲目录已变化或续载未前进，请刷新');
        }
        page = next;
        // Yield between transport batches. This is not a frame-time guarantee;
        // parsing and snapshot encoding of large sets use background isolates.
        await Future<void>.delayed(Duration.zero);
      }
      if (!current()) return;
      final count = page.total ?? page.nextOffset;
      // A valid complete live catalogue is immediately usable. Disk work is
      // acceleration for the next launch, not a prerequisite for play/search.
      _completeSnapshot = true;
      _publish(
        staged,
        TrackPage(
          staged,
          offset: 0,
          total: count,
          nextOffset: count,
          hasMore: false,
        ),
      );
      try {
        await _snapshots?.replace(
          _collectionId,
          staged,
          count,
          isCurrent: current,
        );
      } on Object {
        // Disk failure affects restart acceleration, not a valid live result.
      }
      if (!current()) return;
    } catch (failure) {
      if (!current()) return;
      error = failure;
      loading = false;
      if (!_hasValue) _updates.addError(failure);
      _notify();
    }
  }

  Future<void> loadMore() async {
    if (prepareAll) {
      if (_preparing != null) return _preparing!;
      if (_completeSnapshot || _disposed) return;
      await _replacePreview(await _page(limit: 200));
      return;
    }
    if (_disposed || loading || !hasMore) return;
    final generation = _generation;
    loading = true;
    error = null;
    _notify();
    try {
      final page = await _page(offset: _offset);
      if (_disposed || generation != _generation) return;
      if (page.hasMore && page.nextOffset <= _offset) {
        throw StateError('收藏分页未前进，请重试');
      }
      final seen = items.map((track) => track.id).toSet();
      _publish([
        ...items,
        ...page.items.where((track) => seen.add(track.id)),
      ], page);
    } catch (failure) {
      if (_disposed || generation != _generation) return;
      error = failure;
      loading = false;
      _notify();
    }
  }

  Future<TrackPage> search(String query, {int offset = 0}) async {
    if (_disposed) throw StateError('账号已变化');
    if (prepareAll) {
      return sliceTrackPageAsync(
        await complete(),
        offset: offset,
        query: query,
      );
    }
    final page = await _page(offset: offset, query: query);
    if (_disposed) throw StateError('账号已变化');
    return page;
  }

  Future<List<Track>> complete() async {
    if (_disposed) throw StateError('账号已变化');
    if (prepareAll) {
      if (_completeSnapshot) return items;
      await Future.any<void>([?_restoring, _firstRemote.future]);
      if (_completeSnapshot) return items;
      await _preparing;
      if (_disposed) throw StateError('账号已变化');
      if (_completeSnapshot) return items;
      if (error != null) throw error!;
    }
    final generation = _generation;
    final tracks = <Track>[];
    final seen = <String>{};
    var offset = 0;
    while (true) {
      final page = await _page(offset: offset, limit: 200);
      if (_disposed || generation != _generation) {
        throw StateError('收藏已变化，请重试');
      }
      tracks.addAll(page.items.where((track) => seen.add(track.id)));
      if (!page.hasMore) return tracks;
      if (page.nextOffset <= offset) throw StateError('收藏分页未前进，请重试');
      offset = page.nextOffset;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    if (!_firstRemote.isCompleted) _firstRemote.complete();
    _generation++;
    unawaited(_subscription?.cancel());
    unawaited(_updates.close());
    super.dispose();
  }
}
