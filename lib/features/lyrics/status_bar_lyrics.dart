import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/audio/playback_providers.dart';
import '../../core/platform/lyric_presentation.dart';
import 'domain/island_lyric_segments.dart';
import 'domain/lyrics_document.dart';
import 'lyric_timing.dart';

bool get supportsStatusBarLyrics =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

final statusBarLyricsEnabledProvider =
    AsyncNotifierProvider<StatusBarLyricsPreference, bool>(
      StatusBarLyricsPreference.new,
    );

class StatusBarLyricsPreference extends AsyncNotifier<bool> {
  @override
  Future<bool> build() async =>
      supportsStatusBarLyrics &&
      ref.watch(lyricPresentationProvider) == LyricPresentation.island;

  Future<void> setEnabled(bool enabled) async {
    if (!enabled &&
        ref.read(lyricPresentationProvider) != LyricPresentation.island) {
      return;
    }
    await ref
        .read(lyricPresentationProvider.notifier)
        .select(enabled ? LyricPresentation.island : LyricPresentation.off);
  }
}

final statusBarLyricsLeadProvider =
    AsyncNotifierProvider<StatusBarLyricsLeadPreference, int>(
      StatusBarLyricsLeadPreference.new,
    );

class StatusBarLyricsLeadPreference extends AsyncNotifier<int> {
  static const _key = 'status_bar_lyrics_lead_ms';

  @override
  Future<int> build() async {
    if (!supportsStatusBarLyrics) return 0;
    final preferences = await SharedPreferences.getInstance();
    return (preferences.getInt(_key) ?? 0).clamp(-1000, 1500);
  }

  Future<void> adjust(int milliseconds) async {
    final preferences = await SharedPreferences.getInstance();
    final lead = milliseconds.clamp(-1000, 1500);
    if (!await preferences.setInt(_key, lead)) {
      throw StateError('岛歌词提前量未能保存');
    }
    if (ref.mounted) state = AsyncData(lead);
  }
}

typedef StatusBarLyric = ({
  String mediaId,
  String title,
  String line,
  IslandLyricFrame frame,
});

/// Keep position ticks outside the widget tree. Only the current line and its
/// optional second compact window are published to the native notification.
final statusBarLyricProvider = Provider<StatusBarLyric?>((ref) {
  if (ref.watch(lyricPresentationProvider) != LyricPresentation.island) {
    return null;
  }
  final timing = currentExternalLyric(
    ref,
    lead: Duration(
      milliseconds: ref.watch(statusBarLyricsLeadProvider).value ?? 0,
    ),
  );
  if (timing == null) return null;
  final timedLine = timing.timedLine;
  return (
    mediaId: timing.mediaId,
    title: timing.title,
    line: timing.line,
    frame: timedLine == null
        ? islandLyricFrame(timing.line)
        : timedIslandLyricFrame(
            timedLine,
            position: timing.position,
            end: timing.end,
          ),
  );
});

/// Both Android lyric outputs use the same track guard and lyric clock.
({
  String mediaId,
  String title,
  String line,
  LyricsLine? timedLine,
  Duration position,
  Duration? end,
})?
currentExternalLyric(Ref ref, {Duration lead = Duration.zero}) {
  if (!supportsStatusBarLyrics ||
      !shouldAnimateVinyl(ref.watch(playbackStateProvider).value)) {
    return null;
  }
  final track = ref.watch(currentTrackProvider);
  if (track.id == 'empty_player') return null;
  final response = ref.watch(currentTimedLyricsProvider);
  // A retained AsyncValue from the previous track must never reach SystemUI.
  final document = response.isLoading ? null : response.asData?.value;
  if (document == null || !document.isSynced) return null;
  final position = (ref.watch(positionProvider).value ?? Duration.zero) + lead;
  final index = document.activeIndexAt(position);
  if (index < 0) return null;
  var lineIndex = index;
  while (lineIndex < document.lines.length &&
      document.lines[lineIndex].text.trim().isEmpty) {
    lineIndex += 1;
  }
  final timedLine = document.lines.elementAtOrNull(lineIndex);
  final line = timedLine?.text.trim() ?? track.title.trim();
  final end =
      document.lines.elementAtOrNull(lineIndex + 1)?.time ??
      (track.duration > Duration.zero ? track.duration : null);
  return line.isEmpty
      ? null
      : (
          mediaId: track.id,
          title: track.title,
          line: line,
          timedLine: timedLine,
          position: position,
          end: end,
        );
}

class StatusBarLyricsBridge {
  const StatusBarLyricsBridge();

  static const _channel = MethodChannel('com.mesting.music/status_bar_lyrics');

  Future<void> publish(StatusBarLyric? lyric, {bool refresh = false}) async {
    if (!supportsStatusBarLyrics) return;
    try {
      await _channel.invokeMethod<void>('publish', {
        'mediaId': lyric?.mediaId,
        'title': lyric?.title,
        'line': lyric?.line,
        'segment': lyric?.frame.compact,
        'paddedSegment': lyric == null
            ? null
            : padIslandLyricSegment(lyric.frame.compact),
        'islandLeft': lyric?.frame.left,
        'islandRight': lyric?.frame.right,
        'refresh': refresh,
      });
    } on MissingPluginException {
      // Host tests and non-Android releases have no native publisher.
    } on PlatformException {
      // Notification availability is independent of playback.
    }
  }
}
