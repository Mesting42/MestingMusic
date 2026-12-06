import '../../../core/audio/actual_listening_counter.dart';
import '../listening_sync/listening_sync_models.dart';
import '../listening_sync/listening_sync_store.dart';
import 'footprint/official_footprint.dart';
import 'netease_listening_source.dart';
import 'netease_music_repository.dart';

typedef _RecentPlay = (String song, int timeMs);

/// Correlates a bounded recent-play response with starts already in the local
/// outbox. A persisted song/time key reserves the match across app restarts.
class NeteaseRecentReadback {
  NeteaseRecentReadback({
    required this.music,
    required this.store,
    required this.owner,
    required this.clock,
    required this.current,
  });

  final NeteaseMusicRepository music;
  final ListeningSyncStore store;
  final String owner;
  final ListeningClock clock;
  final bool Function() current;
  int? _lastRead;

  // Allow modest timestamp skew, but never borrow a later play of this song.
  static const _skewMs = 10000;
  static const _matchAge = Duration(days: 2);
  // Keep reservations longer than the match window, including clock skew at
  // the boundary, so an old cloud row cannot be claimed a second time.
  static const _lookback = Duration(days: 3);

  int _startTime(ListeningSyncEntry row) {
    final exact = row.number('startedAtMs');
    return exact > 0 ? exact : row.number('startlogtime') * 1000;
  }

  bool _canCheckAgain(ListeningSyncEntry row, DateTime observedAt) {
    final attempts = row.number('verificationAttempts');
    if (row.kind != neteaseDesktopStartKind) return attempts < 3;
    // A file receipt can precede indexing by several minutes. Spread the
    // desktop reads across that window even while playback is still running.
    return attempts == 0 ||
        (attempts > 0 &&
            attempts < 6 &&
            observedAt.difference(row.updatedAt) >=
                Duration(seconds: 15 << (attempts - 1)));
  }

  bool _canMatch(ListeningSyncEntry row, DateTime observedAt) =>
      row.state == ListeningSyncState.accepted &&
      row.number('recentPlayTimeMs') == 0 &&
      row.payload['cloudConfirmed'] != true &&
      _canCheckAgain(row, observedAt) &&
      _startTime(row) >=
          observedAt.subtract(_matchAge).millisecondsSinceEpoch &&
      canSendNeteaseListeningRecord(
        row.payload,
        nativeLogEnabled: music.nativeLogEnabled,
        desktopLogEnabled: music.desktopLogEnabled,
      );

  Map<String, Object?> _days(ListeningSyncEntry row) {
    final days = row.payload['recentReadbackDays'];
    return days is Map ? Map<String, Object?>.from(days) : {};
  }

  bool _needsFollowUp(ListeningSyncEntry row, DateTime observedAt) {
    final started = _startTime(row);
    if (row.number('recentPlayTimeMs') <= 0 || started <= 0) return false;
    final startDay = footprintDay(DateTime.fromMillisecondsSinceEpoch(started));
    final day = footprintDay(observedAt);
    return startDay.compareTo(day) < 0 &&
        startDay.compareTo(
              footprintDay(observedAt.subtract(const Duration(days: 2))),
            ) >=
            0 &&
        !_days(row).containsKey(day);
  }

  Future<List<ListeningSyncEntry>> _recentStarts(DateTime anchor) =>
      store.entries(
        owner,
        kinds: neteaseStartKinds,
        createdSince: anchor.subtract(_lookback),
      );

  Future<void> observe() async {
    if (!current()) return;
    final now = clock.now;
    final since = clock.elapsedMicroseconds;
    if (_lastRead != null && since - _lastRead! < 5000000) return;
    final before = await _recentStarts(now);
    if (!current() ||
        !before.any((row) => _canMatch(row, now) || _needsFollowUp(row, now))) {
      return;
    }
    _lastRead = since;
    final response = await music.call('/record/recent/song', {'limit': 100});
    if (!current()) return;
    final raw = NeteaseMusicRepository.object(response['data'])['list'];
    if (raw is! List) return;

    final recent = <_RecentPlay>{};
    var complete = true;
    for (final entry in raw) {
      final item = NeteaseMusicRepository.object(entry);
      final data = NeteaseMusicRepository.object(item['data']);
      final song = NeteaseMusicRepository.object(data['song']);
      final id = '${song['id'] ?? data['id'] ?? item['id'] ?? ''}';
      final time = int.tryParse('${item['playTime']}');
      if (!RegExp(r'^[1-9]\d*$').hasMatch(id) || time == null || time <= 0) {
        complete = false;
        continue;
      }
      recent.add((id, time));
    }

    final observedAt = clock.now;
    final day = footprintDay(observedAt);
    await store.database.transaction(() async {
      final rows = await _recentStarts(observedAt);
      if (!current()) return;
      final claimed = <_RecentPlay>{};
      final bySong = <String, List<ListeningSyncEntry>>{};
      for (final row in rows) {
        final song = row.text('id'), time = row.number('recentPlayTimeMs');
        if (time > 0) claimed.add((song, time));
        // A possibly received start can make a match ambiguous even when it
        // cannot itself be confirmed (for example after a transport timeout).
        if (time == 0 &&
            _startTime(row) > 0 &&
            (row.state == ListeningSyncState.accepted ||
                row.state == ListeningSyncState.unknown ||
                row.state == ListeningSyncState.dispatched)) {
          (bySong[song] ??= []).add(row);
        }
      }

      final matches = <String, List<int>>{};
      for (final play in recent.difference(claimed)) {
        final candidates = bySong[play.$1]
            ?.where((row) => (_startTime(row) - play.$2).abs() <= _skewMs)
            .take(2)
            .toList();
        if (candidates?.length == 1) {
          (matches[candidates!.single.id] ??= []).add(play.$2);
        }
      }

      for (final row in rows) {
        if (!current()) return;
        final times = matches[row.id];
        final time = row.number('recentPlayTimeMs');
        final seen = recent.contains((row.text('id'), time));
        Map<String, Object?>? payload;
        if (_needsFollowUp(row, observedAt) && (seen || complete)) {
          payload = {
            ...row.payload,
            'recentReadbackDays': {..._days(row), day: seen},
          };
        } else if (_canMatch(row, observedAt) &&
            (complete || times?.length == 1)) {
          payload = {
            ...row.payload,
            'verificationAttempts': row.number('verificationAttempts') + 1,
            if (times?.length == 1) ...{
              'cloudConfirmed': true,
              'recentPlayTimeMs': times!.single,
              'recentReadbackDays': {day: true},
            },
          };
        }
        if (payload != null) {
          await store.change(
            row,
            row.state,
            observedAt,
            expected: row.state,
            payload: payload,
          );
        }
      }
    });
  }
}
