import 'track.dart';

/// Snapshots reported by lazy list sections. Scrolling adds/removes rows, but
/// does not change a section's song collection. Keep collection work separate
/// from the floating buttons' scroll-threshold updates.
class SongListSources {
  final _sections = <Object, List<Track>>{};
  final _lengths = <Object, int>{};
  final _lookups = <String, Track?>{};
  List<Track>? _merged;

  bool register(Object section, List<Track> tracks) {
    if (identical(_sections[section], tracks) &&
        _lengths[section] == tracks.length) {
      return false;
    }
    _sections[section] = tracks;
    _lengths[section] = tracks.length;
    while (_sections.length > 16) {
      final first = _sections.keys.first;
      _sections.remove(first);
      _lengths.remove(first);
    }
    _invalidate();
    return true;
  }

  void retain(bool Function(Object) keep) {
    final removed = _sections.keys.where((key) => !keep(key)).toList();
    for (final key in removed) {
      _sections.remove(key);
      _lengths.remove(key);
    }
    if (removed.isNotEmpty) _invalidate();
  }

  /// One lookup per bookmark and collection revision; never flatten the entire
  /// library on each pixel of scrolling merely to display its cover.
  Track? find(String id) => _lookups.putIfAbsent(id, () {
    for (final section in _sections.values) {
      for (final track in section) {
        if (track.id == id) return track;
      }
    }
    return null;
  });

  /// Full deduplication is needed only by an explicit locate action.
  List<Track> get tracks => _merged ??= () {
    final seen = <String>{};
    return [
      for (final section in _sections.values)
        ...section.where((track) => seen.add(track.id)),
    ];
  }();

  void _invalidate() {
    _lookups.clear();
    _merged = null;
  }

  void clear() {
    _sections.clear();
    _lengths.clear();
    _invalidate();
  }
}
