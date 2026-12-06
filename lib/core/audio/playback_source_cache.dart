import '../../shared/models/track.dart';

typedef SessionSourceLookup =
    Future<Track> Function(Track track, bool Function() current);

/// Reuse resolved sources in this session only. The caller supplies the
/// account, quality and source preference as part of the key.
class PlaybackSourceCache {
  static const upcomingLimit = 10;
  static const recentLimit = 10;
  static const lifetime = Duration(minutes: 10);

  final _upcoming = <Object, _ResolvedSource>{};
  final _recent = <Object, _ResolvedSource>{};
  final _previous = <Object, _ResolvedSource>{};

  _ResolvedSource? _entry(Object key) =>
      _upcoming[key] ?? _recent[key] ?? _previous[key];
  _SourceLookup? _pending;

  bool preparing(Object key) =>
      _pending?.speculative == true && _pending?.key == key;
  bool get hasSpeculativeLookup => _pending?.speculative == true;

  void retainUpcoming(Set<Object> keys) {
    _upcoming.removeWhere((key, _) => !keys.contains(key));
  }

  void retainWindow(Set<Object> upcoming, Set<Object> previous) {
    // Transfer retained entries before pruning them when the cursor moves.
    for (final key in upcoming) {
      final entry = _previous.remove(key);
      if (entry != null) _upcoming.putIfAbsent(key, () => entry);
    }
    for (final key in previous.difference(upcoming)) {
      final entry = _upcoming.remove(key);
      if (entry != null) _previous.putIfAbsent(key, () => entry);
    }
    retainUpcoming(upcoming);
    _previous.removeWhere((key, _) => !previous.contains(key));
  }

  bool hasWarmPrefix(Object key) {
    final entry = _entry(key);
    return entry != null &&
        entry.prefixReady &&
        entry.until.isAfter(DateTime.now());
  }

  bool hasUsable(Object key) =>
      _entry(key)?.until.isAfter(DateTime.now()) == true;

  void markWarmPrefix(Object key, Track track) {
    final entry = _entry(key);
    // A late read can only mark the exact URL and credentials it warmed.
    if (entry != null && identical(entry.track, track)) {
      entry.prefixReady = true;
    }
  }

  void cancel({Object? keep, void Function()? abort}) {
    final pending = _pending;
    if (pending == null || pending.key == keep) return;
    _pending = null;
    abort?.call();
  }

  void clear(void Function()? abort) {
    cancel(abort: abort);
    _recent.clear();
    _upcoming.clear();
    _previous.clear();
  }

  void forget(Object key) {
    _upcoming.remove(key);
    _recent.remove(key);
    _previous.remove(key);
  }

  // Only verified full recordings and Qishui's private decoded cache belong
  // here. User downloads are resolved independently before cache lookup.
  bool _isCacheable(Track track) =>
      track.isPlayable &&
      !track.isPreview &&
      (track.isRemote ||
          (track.source == TrackSource.qishui &&
              Uri.tryParse(track.audioAsset)?.scheme == 'file'));

  void rememberPlayed(Object key, Track track) {
    final previous = _previous.remove(key);
    final recent = _recent.remove(key);
    final entry = _upcoming.remove(key) ?? recent ?? previous;
    if (!_isCacheable(track)) return;
    _recent[key] =
        entry != null &&
            entry.track.audioAsset == track.audioAsset &&
            entry.track.audioOrigin == track.audioOrigin
        ? entry
        : _ResolvedSource(track);
    // Include the playing track in addition to the previous ten selections.
    if (_recent.length > recentLimit + 1) _recent.remove(_recent.keys.first);
  }

  Future<({Track track, bool reused})> resolve(
    Object key,
    Track track,
    SessionSourceLookup resolver, {
    required bool speculative,
    bool previous = false,
    void Function()? abort,
  }) async {
    final existing = _entry(key);
    if (existing != null) {
      if (existing.until.isAfter(DateTime.now())) {
        return (track: existing.track, reused: true);
      }
      forget(key);
    }
    final pending = _pending;
    if (pending != null && pending.key == key && pending.speculative) {
      return (track: await pending.result, reused: true);
    }
    cancel(abort: abort);
    final lookup = _SourceLookup(key, speculative: speculative);
    _pending = lookup;
    bool current() => identical(_pending, lookup);
    lookup.result = Future.sync(() => resolver(track, current));
    try {
      final resolved = await lookup.result;
      if (current() && speculative && _isCacheable(resolved)) {
        final entries = previous ? _previous : _upcoming;
        entries[key] = _ResolvedSource(resolved);
        final limit = previous ? recentLimit : upcomingLimit;
        if (entries.length > limit) entries.remove(entries.keys.first);
      }
      return (track: resolved, reused: false);
    } finally {
      if (current()) _pending = null;
    }
  }
}

class _ResolvedSource {
  _ResolvedSource(this.track)
    : until = DateTime.now().add(PlaybackSourceCache.lifetime);
  final Track track;
  final DateTime until;
  bool prefixReady = false;
}

class _SourceLookup {
  _SourceLookup(this.key, {required this.speculative});
  final Object key;
  final bool speculative;
  late final Future<Track> result;
}
