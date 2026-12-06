import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/models/track.dart';
import '../music_platform/data/music_platform_api.dart';
import '../music_platform/music_platform_providers.dart';
import 'audio_downloads.dart';
import 'audio_download_storage.dart';

/// The UI preflight and the audio owner share one local-only lookup. Neither
/// knows about HTTP, platform signers or quality resolution. Only the selected
/// recording's completed files are checked; a large queue is never scanned.
class DownloadedPlaybackResolver {
  DownloadedPlaybackResolver({
    required this.manager,
    required this.owner,
    required this.readable,
  });
  final AudioDownloadManager manager;
  final String? Function() owner;
  final Future<bool> Function(String) readable;

  Object get revision => (owner(), manager.collectionChanges.value);

  /// UI login prompts only need the owner-scoped index. File validation is
  /// performed once by the audio owner, immediately before opening the file.
  Future<bool> contains(Track requested, {bool Function()? current}) async {
    final expectedOwner = owner();
    if (expectedOwner == null) return false;
    await manager.whenRestored;
    return current?.call() != false &&
        owner() == expectedOwner &&
        manager.completedFor(expectedOwner, requested).isNotEmpty;
  }

  Future<Track?> resolve(Track requested, {bool Function()? current}) async {
    final expectedOwner = owner();
    if (expectedOwner == null) return null;
    await manager.whenRestored;
    bool active() => owner() == expectedOwner && current?.call() != false;
    if (!active()) return null;
    final candidates = manager.savedFor(expectedOwner, requested);
    if (candidates.isEmpty) return null;
    // Prefer the already selected URI/quality, then any other completed copy
    // of this exact recording. No network fallback can delay a valid download.
    final sorted = [...candidates]
      ..sort((a, b) {
        int priority(AudioDownloadTask t) => t.uri == requested.audioAsset
            ? 0
            : t.track.playbackQuality == requested.playbackQuality
            ? 1
            : 2;
        return priority(a).compareTo(priority(b));
      });
    for (final task in sorted) {
      final uri = Uri.tryParse(task.uri);
      if (uri == null ||
          !{'content', 'file'}.contains(uri.scheme) ||
          uri.pathSegments.contains('qishui_official_audio')) {
        continue;
      }
      var valid = false;
      try {
        valid = await readable(task.uri);
      } catch (_) {
        // Unknown bridge failure is not evidence of deletion.
        continue;
      }
      if (!active()) return null;
      manager.recordFileAvailability(task, valid);
      if (!valid) continue;
      // A file can be removed while the native readability check is pending.
      final live = manager.taskById(task.id);
      if (live?.phase != AudioDownloadPhase.completed ||
          live?.uri != task.uri) {
        continue;
      }
      final saved = downloadedPlaybackTrack(task);
      return requested.copyWith(
        audioAsset: saved.audioAsset,
        coverAsset: requested.coverAsset.isEmpty ? saved.coverAsset : null,
        lyricsAsset: saved.lyricsAsset.isEmpty ? null : saved.lyricsAsset,
        audioHeaders: const {},
        audioAlternatives: const [],
        playbackQuality: saved.playbackQuality,
        audioBitrate: saved.audioBitrate,
        isPreview: false,
        // The saved file may have come from a third-party source even when the
        // catalogue item says official. Preserve the file's actual provenance;
        // an old unknown origin must stay unknown instead of guessing.
        audioOrigin: saved.audioOrigin,
        clearAudioOrigin: saved.audioOrigin == null,
      );
    }

    // The download index is a playback preference, not the catalogue source.
    // A user can remove the exported file outside the app while the completed
    // task remains persisted. Return the original source track so the shared
    // audio owner can resolve it online instead of trying the deleted URI.
    for (final task in sorted) {
      final source = task.track;
      final sourceUri = Uri.tryParse(source.audioAsset);
      final isLocal =
          sourceUri != null && {'content', 'file'}.contains(sourceUri.scheme);
      if (!isLocal && source.isPlayable) return source;
    }

    throw const MusicPlatformException('已下载的歌曲文件不可读取，请在下载页面检查保存位置或重新下载');
  }
}

final downloadedPlaybackResolverProvider = Provider<DownloadedPlaybackResolver>(
  (ref) => DownloadedPlaybackResolver(
    manager: ref.watch(audioDownloadManagerProvider),
    owner: () => ref.read(platformAccountProvider).value?.ownerId,
    readable: const AudioDownloadStorage().readable,
  ),
);
