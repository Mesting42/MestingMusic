import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../shared/models/track.dart';
import '../persistence/app_preferences.dart';

final playbackDiskStorageProvider = Provider<PlaybackDiskStorage>(
  (ref) => PlaybackDiskStorage(ref.watch(sharedPreferencesProvider)),
);

/// The normal URI cache keeps streaming behavior. A repeated, authorized
/// stream can opt into a stable account/recording/tier key across CDN renewals.
class PlaybackDiskStorage {
  PlaybackDiskStorage(
    this.preferences, {
    this.temporary = getTemporaryDirectory,
  });
  final SharedPreferences preferences;
  final Future<Directory> Function() temporary;
  static const _limit = 'playback_disk_limit_v1';
  static const _auto = 'playback_auto_cache_v1';
  static const _threshold = 'playback_auto_cache_threshold_v1';
  static const _history = 'playback_auto_cache_plays_v1';
  static const _lyrics = 'download_lyrics_enabled_v1';
  static const limitsMb = [256, 512, 1024, 2048];
  static const thresholds = [2, 3, 5, 8, 10];

  int get limitMb {
    final value = preferences.getInt(_limit);
    return limitsMb.contains(value) ? value! : 512;
  }

  int get threshold {
    final value = preferences.getInt(_threshold);
    return thresholds.contains(value) ? value! : 3;
  }

  bool get autoCache => preferences.getBool(_auto) ?? false;
  bool get downloadLyrics => preferences.getBool(_lyrics) ?? true;
  Future<void> saveLimit(int value) =>
      _saved(preferences.setInt(_limit, value));
  Future<void> saveThreshold(int value) =>
      _saved(preferences.setInt(_threshold, value));
  Future<void> saveAutoCache(bool value) =>
      _saved(preferences.setBool(_auto, value));
  Future<void> saveDownloadLyrics(bool value) =>
      _saved(preferences.setBool(_lyrics, value));

  Future<void> _saved(Future<bool> result) async {
    if (!await result) throw StateError('存储设置未保存');
  }

  Future<Directory> remoteDirectory() async =>
      Directory('${(await temporary()).path}/just_audio_cache/remote');
  Future<void> _writes = Future.value();
  Future<int> _maintenance = Future.value(0);
  Map<String, int>? _historyCache;

  Map<String, int> get _counts => _historyCache ??= _readCounts();

  Map<String, int> _readCounts() {
    try {
      final decoded =
          jsonDecode(preferences.getString(_history) ?? '{}') as Map;
      return {
        for (final entry in decoded.entries.take(800))
          if (entry.key is String && entry.value is int)
            entry.key as String: (entry.value as int).clamp(0, 10),
      };
    } on Object {
      return {};
    }
  }

  String _digest(String value) => sha256.convert(utf8.encode(value)).toString();
  String _recording(String owner, Track track) => _digest(
    '$owner|${track.source.name}|${track.id}|${track.platformSongId}',
  );
  bool _eligible(String? owner, Track track) =>
      autoCache &&
      owner != null &&
      track.isRemote &&
      !track.isPreview &&
      !track.id.startsWith('audiobooks_');

  void notePlay(String? owner, Track track) {
    if (!_eligible(owner, track)) return;
    final key = _recording(owner!, track);
    final count = _counts.remove(key) ?? 0;
    _counts[key] = (count + 1).clamp(0, 10);
    while (_counts.length > 800) {
      _counts.remove(_counts.keys.first);
    }
    final snapshot = jsonEncode(_counts);
    _writes = _writes
        .then((_) async {
          await preferences.setString(_history, snapshot);
        })
        .catchError((Object _) {});
  }

  Future<File?> stableFile(String? owner, Track track, Uri uri) async {
    if (!_eligible(owner, track) ||
        (_counts[_recording(owner!, track)] ?? 0) + 1 < threshold) {
      return null;
    }
    final extension =
        RegExp(r'\.[a-zA-Z0-9]{1,8}$').stringMatch(uri.path) ?? '';
    final key = _digest(
      '$owner|${track.source.name}|${track.id}|${track.platformSongId}|'
      '${track.audioOrigin}|${track.playbackQuality}|$extension',
    );
    return File('${(await remoteDirectory()).path}/$key$extension');
  }

  static String _fileIdentity(String path) {
    final uri = File(path).absolute.uri.normalizePath().toString();
    return Platform.isWindows ? uri.toLowerCase() : uri;
  }

  /// Delete only finalized audio files in the player-owned directory. Select
  /// protection again at each delete so an intervening source switch is safe.
  Future<int> trim({
    required Future<Set<String>> Function() protectedPaths,
    bool clear = false,
  }) {
    final next = _maintenance.then((_) async {
      final root = await remoteDirectory();
      if (!await root.exists()) return 0;
      final entries = <({File file, FileStat stat})>[];
      final filenames = RegExp(r'^[a-f0-9]{64}(?:\.[a-zA-Z0-9]{1,8})?$');
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! File ||
            !filenames.hasMatch(entry.uri.pathSegments.last) ||
            entry.path.endsWith('.part') ||
            entry.path.endsWith('.mime')) {
          continue;
        }
        final stat = await entry.stat();
        if (stat.type == FileSystemEntityType.file) {
          entries.add((file: entry, stat: stat));
        }
      }
      final budget = clear ? 0 : limitMb * 1024 * 1024;
      var bytes = entries.fold(0, (sum, row) => sum + row.stat.size);
      if (bytes <= budget) return 0;
      entries.sort((a, b) => a.stat.modified.compareTo(b.stat.modified));
      var freed = 0;
      for (final entry in entries) {
        if (bytes <= budget) break;
        final protected = await protectedPaths();
        final identity = _fileIdentity(entry.file.path);
        if (protected.any((path) => _fileIdentity(path) == identity)) continue;
        try {
          await entry.file.delete();
          bytes -= entry.stat.size;
          freed += entry.stat.size;
          final mime = File('${entry.file.path}.mime');
          if (await mime.exists()) await mime.delete();
        } on FileSystemException {
          // The player or system may already have removed these bytes.
        }
      }
      return freed;
    });
    _maintenance = next.catchError((Object _) => 0);
    return next;
  }
}
