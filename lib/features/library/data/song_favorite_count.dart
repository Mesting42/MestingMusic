import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/persistence/app_preferences.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../core/audio/playback_providers.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../core/network/system_music_io_client.dart';
import 'official_song_count_reader.dart';

typedef SongCountIdentity = (TrackSource, String);

SongCountIdentity? songCountIdentity(Track track) {
  if (track.source != TrackSource.netease &&
      track.source != TrackSource.kugou) {
    return null;
  }
  final id = track.platformSongId.isNotEmpty
      ? track.platformSongId
      : track.source == TrackSource.netease && track.id.startsWith('netease_')
      ? track.id.substring(8)
      : '';
  return RegExp(r'^[1-9]\d{0,19}$').hasMatch(id) ? (track.source, id) : null;
}

int? _count(Object? value) {
  if (value is int && value >= 0) return value;
  if (value is String && RegExp(r'^\d+$').hasMatch(value)) {
    return int.tryParse(value);
  }
  return null;
}

/// Parse only the requested song's aggregate, never a comment's likes or the
/// current user's library size. Missing and failed responses stay unknown.
int? songFavoriteCount(Map<String, dynamic> payload, SongCountIdentity song) {
  final data = payload['data'];
  if (data is! Map) return null;
  if (song.$1 == TrackSource.netease) {
    return payload['code'] == 200 ? _count(data['count']) : null;
  }
  if (song.$1 != TrackSource.kugou ||
      payload['status'] != 1 ||
      data['list'] is! List) {
    return null;
  }
  for (final row in data['list'] as List) {
    if (row is Map && '${row['mixsongid']}' == song.$2) {
      return _count(row['count']);
    }
  }
  return null;
}

String formatSongFavoriteCount(int count) {
  if (count >= 9990000) return '999w+';
  if (count < 10000) return '$count';
  final value = ((count ~/ 1000) / 10)
      .toStringAsFixed(1)
      .replaceFirst(RegExp(r'\.0$'), '');
  return '${value}w';
}

/// Public aggregates are keyed by platform and song. The same bounded cache
/// supplies the first paint and coalesces background refreshes.
class SongFavoriteCountCache {
  SongFavoriteCountCache({SharedPreferences? preferences})
    : _preferences = preferences {
    final saved = preferences?.getString(_key);
    if (saved == null) return;
    try {
      final rows = jsonDecode(saved) as List;
      for (final row in rows.take(_capacity).whereType<List>()) {
        if (row.length != 4 ||
            row[1] is! String ||
            row[2] is! int ||
            row[3] is! int ||
            (row[2] as int) < 0) {
          continue;
        }
        final source = switch (row[0]) {
          'netease' => TrackSource.netease,
          'kugou' => TrackSource.kugou,
          _ => null,
        };
        if (source != null) {
          _values[(source, row[1] as String)] = (
            time: DateTime.fromMillisecondsSinceEpoch(row[3] as int),
            count: row[2] as int,
          );
        }
      }
    } on Object {
      // Disk data is dispensable. A malformed entry cannot prevent startup.
    }
  }

  static const _key = 'official_song_favorite_counts_v1';
  static const _capacity = 256;
  final SharedPreferences? _preferences;
  final _values = <SongCountIdentity, ({DateTime time, int count})>{};
  final _failedUntil = <SongCountIdentity, DateTime>{};
  final _invalidated = <SongCountIdentity>{};
  final _pending = <SongCountIdentity, Future<int?>>{};
  final _waiting = <Completer<void>>[];
  Timer? _save;
  int _active = 0;

  int? peek(SongCountIdentity song) => _values[song]?.count;

  /// Keep the old number on screen while the server confirms the new total.
  void invalidate(SongCountIdentity song) {
    _invalidated.add(song);
    _failedUntil.remove(song);
    if (_invalidated.length > _capacity) {
      _invalidated.remove(_invalidated.first);
    }
  }

  void _persist() {
    final preferences = _preferences;
    if (preferences == null) return;
    _save ??= Timer(const Duration(seconds: 1), () {
      _save = null;
      unawaited(_write(preferences));
    });
  }

  Future<void> _write(SharedPreferences preferences) async {
    try {
      await preferences.setString(
        _key,
        jsonEncode([
          for (final entry in _values.entries)
            [
              entry.key.$1.name,
              entry.key.$2,
              entry.value.count,
              entry.value.time.millisecondsSinceEpoch,
            ],
        ]),
      );
    } on Object {
      // The in-memory cache remains available if storage is temporarily busy.
    }
  }

  void dispose() {
    _save?.cancel();
    final preferences = _preferences;
    if (_save != null && preferences != null) {
      unawaited(_write(preferences));
    }
  }

  Future<int?> load(
    SongCountIdentity song,
    Future<Map<String, dynamic>> Function() request,
    bool Function() current, {
    bool priority = false,
  }) {
    final now = DateTime.now();
    final cached = _values[song];
    if (!_invalidated.contains(song) &&
        ((cached != null &&
                now.difference(cached.time) < const Duration(minutes: 5)) ||
            (_failedUntil[song]?.isAfter(now) ?? false))) {
      return Future.value(cached?.count);
    }
    return _pending.putIfAbsent(song, () async {
      if (_active >= 4) {
        final ready = Completer<void>();
        if (priority) {
          _waiting.insert(0, ready);
        } else {
          _waiting.add(ready);
        }
        await ready.future;
      } else {
        _active++;
      }
      try {
        if (!current()) return peek(song);
        _invalidated.remove(song);
        final result = songFavoriteCount(
          await request().timeout(const Duration(seconds: 8)),
          song,
        );
        if (!current()) return peek(song);
        if (result == null) return _retryLater(song);
        _failedUntil.remove(song);
        _values.remove(song);
        _values[song] = (time: DateTime.now(), count: result);
        if (_values.length > _capacity) _values.remove(_values.keys.first);
        _persist();
        return result;
      } on Object {
        return current() ? _retryLater(song) : peek(song);
      } finally {
        _pending.remove(song);
        if (_waiting.isEmpty) {
          _active--;
        } else {
          _waiting.removeAt(0).complete();
        }
      }
    });
  }

  int? _retryLater(SongCountIdentity song) {
    _failedUntil[song] = DateTime.now().add(const Duration(seconds: 15));
    if (_failedUntil.length > _capacity) {
      _failedUntil.remove(_failedUntil.keys.first);
    }
    return peek(song);
  }
}

final songFavoriteCountCacheProvider = Provider((ref) {
  final cache = SongFavoriteCountCache(
    preferences: isWindowsDesktop && ref.exists(sharedPreferencesProvider)
        ? ref.read(sharedPreferencesProvider)
        : null,
  );
  ref.onDispose(cache.dispose);
  return cache;
});

int? cachedSongFavoriteCount(WidgetRef ref, SongCountIdentity song) =>
    ref.read(songFavoriteCountCacheProvider).peek(song);

final _officialSongCountClientProvider = Provider((ref) {
  final client = SystemMusicIoClient();
  ref.onDispose(client.close);
  return client;
});

final songFavoriteCountProvider = FutureProvider.autoDispose
    .family<int?, SongCountIdentity>((ref, song) {
      final cache = ref.watch(songFavoriteCountCacheProvider);
      final client = ref.watch(_officialSongCountClientProvider);
      final keep = ref.keepAlive();
      // Explicitly prioritize the playing song when visible rows fill the queue.
      final priority =
          isWindowsDesktop &&
          ref.exists(currentTrackProvider) &&
          songCountIdentity(ref.read(currentTrackProvider)) == song;
      return cache
          .load(
            song,
            () => readOfficialSongCount(client, song.$1, song.$2),
            () => ref.mounted,
            priority: priority,
          )
          .whenComplete(keep.close);
    }, retry: (_, _) => null);
