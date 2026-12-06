import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/audio/mesting_audio_handler.dart';
import '../../../core/cache/browse_response_cache.dart';
import '../../../shared/media/persistent_network_image_cache.dart';
import '../../downloads/audio_download_storage.dart';
import '../../downloads/audio_downloads.dart';
import '../../lyrics/data/downloaded_lyrics_store.dart';
import '../../music_platform/qishui/qishui_official_audio_cache.dart';

typedef MusicStorageReport = ({
  int deviceTotal,
  int deviceAvailable,
  int downloads,
  int network,
  int playback,
  int temporary,
  int local,
  int unmeasuredDownloads,
});

enum MusicStorageCategory { downloads, network, playback, temporary, local }

/// The last measured values are available before an Android document provider
/// or a large directory scan finishes. Download totals are scoped by owner.
class MusicStorageSnapshot {
  const MusicStorageSnapshot(this.preferences);
  final SharedPreferences preferences;

  String _key(String? owner) => 'music_storage_snapshot_v1:${owner ?? ''}';

  MusicStorageReport? read(String? owner) {
    final saved = preferences.getString(_key(owner));
    if (saved == null) return null;
    try {
      final values = jsonDecode(saved);
      if (values is! List ||
          values.length != 8 ||
          values.any((value) => value is! int || value < 0)) {
        return null;
      }
      final bytes = values.cast<int>();
      return (
        deviceTotal: bytes[0],
        deviceAvailable: bytes[1],
        downloads: bytes[2],
        network: bytes[3],
        playback: bytes[4],
        temporary: bytes[5],
        local: bytes[6],
        unmeasuredDownloads: bytes[7],
      );
    } on FormatException {
      return null;
    }
  }

  Future<void> save(String? owner, MusicStorageReport report) async {
    await preferences.setString(
      _key(owner),
      jsonEncode([
        report.deviceTotal,
        report.deviceAvailable,
        report.downloads,
        report.network,
        report.playback,
        report.temporary,
        report.local,
        report.unmeasuredDownloads,
      ]),
    );
  }
}

/// Maintenance is limited to explicitly owned files and the current account's
/// indexed downloads. It never walks an authorized external directory to delete.
class MusicStorageService {
  const MusicStorageService(this.manager, this.audio, this.currentOwner);

  final AudioDownloadManager manager;
  final MestingAudioHandler audio;
  final String? Function() currentOwner;
  static const _storage = AudioDownloadStorage();
  static const _imageRoot = PersistentNetworkImageCache.directoryName;
  static const _browseRoot = BrowseResponseCache.directoryName;
  static const _lyricRoot = DownloadedLyricsStore.directoryName;
  static const _scratchRoots = ['diagnostic_reports', 'share_reports'];

  List<AudioDownloadTask> _saved(String? owner) => owner == null
      ? const []
      : manager.tasks
            .where(
              (task) =>
                  task.owner == owner &&
                  task.uri.isNotEmpty &&
                  (task.phase == AudioDownloadPhase.completed ||
                      task.phase == AudioDownloadPhase.corrupted),
            )
            .toList(growable: false);

  Future<MusicStorageReport> report(
    String? owner, {
    MusicStorageReport? previous,
    Set<MusicStorageCategory>? changed,
  }) async {
    final (app, docs, cache) = await (
      getApplicationSupportDirectory(),
      getApplicationDocumentsDirectory(),
      getTemporaryDirectory(),
    ).wait;
    bool measure(MusicStorageCategory category) =>
        previous == null || changed == null || changed.contains(category);

    // Cleanup only rescans the affected groups. In particular, clearing
    // image/audio caches should never wait on an unrelated SAF document tree.
    final (device, downloads, network, playback, temporary, local) = await (
      _deviceSpace(),
      measure(MusicStorageCategory.downloads)
          ? _downloadUsage(owner, app)
          : Future.value((
              bytes: previous!.downloads,
              unmeasured: previous.unmeasuredDownloads,
            )),
      measure(MusicStorageCategory.network)
          ? _summed(app, [_imageRoot, _browseRoot])
          : Future.value(previous!.network),
      measure(MusicStorageCategory.playback)
          ? _summed(cache, ['just_audio_cache', 'qishui_official_audio'])
          : Future.value(previous!.playback),
      measure(MusicStorageCategory.temporary)
          ? _summed(cache, _scratchRoots)
          : Future.value(previous!.temporary),
      measure(MusicStorageCategory.local)
          ? _localUsage(app, docs)
          : Future.value(previous!.local),
    ).wait;
    return (
      deviceTotal: device.total,
      deviceAvailable: device.available,
      downloads: downloads.bytes,
      network: network,
      playback: playback,
      temporary: temporary,
      local: local,
      unmeasuredDownloads: downloads.unmeasured,
    );
  }

  Future<({int bytes, int unmeasured})> _downloadUsage(
    String? owner,
    Directory app,
  ) async {
    await manager.whenRestored;
    final saved = _saved(owner);
    final uris = saved.map((task) => task.uri).toSet().toList();
    final sizes = <String, int>{};
    try {
      // Keep individual system file-provider calls and platform messages bounded.
      for (var offset = 0; offset < uris.length; offset += 128) {
        sizes.addAll(
          await _storage.downloadSizes(uris.skip(offset).take(128).toList()),
        );
      }
    } on Object {
      // Available document sizes still contribute to the measured total.
    }
    final lyrics = await _bytes(Directory('${app.path}/$_lyricRoot'));
    return (
      bytes: lyrics + sizes.values.fold<int>(0, (sum, count) => sum + count),
      unmeasured: uris.length - sizes.length,
    );
  }

  Future<({int total, int available})> _deviceSpace() async {
    try {
      return await _storage.deviceStorage();
    } on Object {
      // Device totals are optional on hosts without the Android bridge.
      return (total: 0, available: 0);
    }
  }

  Future<int> _localUsage(Directory app, Directory docs) async {
    final values = await Future.wait([
      _bytes(app, exclude: {_imageRoot, _browseRoot, _lyricRoot}),
      if (app.path != docs.path) _bytes(docs),
    ]);
    return values.fold<int>(0, (sum, count) => sum + count);
  }

  Future<void> clearNetwork() async {
    await Future.wait([
      browseResponseCache.clear(),
      persistentNetworkImageCache.clear(),
    ]);
    PaintingBinding.instance.imageCache.clear();
  }

  Future<void> clearPlayback() async {
    await Future.wait([
      audio.maintainPlaybackCache(clear: true),
      QishuiOfficialAudioCache.clearExpired(),
    ]);
  }

  Future<void> clearTemporary() async {
    final cache = await getTemporaryDirectory();
    // Recent scratch files can still be open in an Android share target.
    final olderThan = DateTime.now().subtract(const Duration(minutes: 15));
    for (final subdirectory in _scratchRoots) {
      final dir = Directory('${cache.path}/$subdirectory');
      if (!await dir.exists()) continue;
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File && (await entry.lastModified()).isBefore(olderThan)) {
          await entry.delete();
        }
      }
    }
  }

  Future<void> clearRebuildable() async {
    await Future.wait([clearNetwork(), clearPlayback(), clearTemporary()]);
  }

  Future<int> repairDownloads(String owner) async {
    await manager.revalidateCompletedFiles(
      owner: owner,
      readable: _storage.readable,
    );
    return _saved(
      owner,
    ).where((task) => task.phase == AudioDownloadPhase.corrupted).length;
  }

  Future<({int removed, int remaining})> deleteDownloads(String owner) async {
    await manager.whenRestored;
    final selection = _saved(owner);
    var removed = 0;
    for (final snapshot in selection) {
      if (currentOwner() != owner) break;
      final live = manager.taskById(snapshot.id);
      if (live?.uri != snapshot.uri ||
          (live?.phase != AudioDownloadPhase.completed &&
              live?.phase != AudioDownloadPhase.corrupted) ||
          audio.trackForId(audio.mediaItem.value?.id ?? '')?.audioAsset ==
              snapshot.uri) {
        continue;
      }
      try {
        await _storage.delete(snapshot.uri);
        if (manager.remove(snapshot.id)) removed++;
      } on Object {
        // Keep inaccessible records so a renewed folder grant can recover them.
      }
    }
    return (removed: removed, remaining: selection.length - removed);
  }

  static Future<int> _summed(Directory base, List<String> children) async {
    var sum = 0;
    for (final child in children) {
      sum += await _bytes(Directory('${base.path}/$child'));
    }
    return sum;
  }

  static Future<int> _bytes(
    Directory root, {
    Set<String> exclude = const {},
  }) async {
    if (!await root.exists()) return 0;
    var bytes = 0;
    await for (final entry in root.list(followLinks: false)) {
      if (exclude.contains(
        entry.uri.pathSegments.where((part) => part.isNotEmpty).last,
      )) {
        continue;
      }
      try {
        if (entry is File) bytes += await entry.length();
        if (entry is Directory) bytes += await _bytes(entry);
      } on FileSystemException {
        // Cached files may be reclaimed while the report is being scanned.
      }
    }
    return bytes;
  }
}
