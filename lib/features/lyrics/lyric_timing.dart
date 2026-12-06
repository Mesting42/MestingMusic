import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/audio/playback_providers.dart';
import '../../core/platform/windows_desktop.dart';
import '../../shared/models/track.dart';
import 'desktop_lyric_media.dart';
import 'domain/lyrics_document.dart';
import 'lyrics_providers.dart';

String lyricTimingKey(Track track) => '${track.source.name}:${track.id}';

final lyricTimingProvider =
    AsyncNotifierProvider.family<LyricTimingController, int, String>(
      LyricTimingController.new,
    );

/// Global audio-output compensation and per-recording corrections are stored
/// separately. Existing v1 song keys remain valid and are never migrated into
/// the global value; installing this version therefore changes no timestamps.
final globalLyricTimingProvider =
    AsyncNotifierProvider<GlobalLyricTimingController, int>(
      GlobalLyricTimingController.new,
    );

class GlobalLyricTimingController extends LyricOffsetController {
  @override
  String get storageKey => 'lyrics_global_offset_ms_v1';
}

class LyricTimingController extends LyricOffsetController {
  LyricTimingController(this.song);
  final String song;
  @override
  String get storageKey => 'lyrics_offset_ms_v1:$song';
}

/// One serialized persistence path for both scopes. Publish only saved values,
/// so a failed write cannot leave displayed timing different after restart.
abstract class LyricOffsetController extends AsyncNotifier<int> {
  String get storageKey;
  Future<void> _pending = Future.value();

  @override
  Future<int> build() async {
    final preferences = await SharedPreferences.getInstance();
    return preferences.getInt(storageKey) ?? 0;
  }

  Future<void> adjust(int milliseconds) => _save(milliseconds);
  Future<void> reset() => _save(null);

  Future<void> _save(int? delta) {
    final operation = _pending.then((_) async {
      final current = await future;
      final preferences = await SharedPreferences.getInstance();
      final next = delta == null ? 0 : current + delta;
      final saved = next == 0
          ? await preferences.remove(storageKey)
          : await preferences.setInt(storageKey, next);
      if (!saved) throw StateError('歌词时间未能保存，请重试');
      if (ref.mounted) state = AsyncData(next);
    });
    _pending = operation.catchError((Object _) {});
    return operation;
  }
}

/// Rendering, preview seek and both overlay paths consume the same combined
/// timestamps. A scope reset affects only that scope, never the other value.
final currentTimedLyricsProvider = FutureProvider<LyricsDocument>((ref) async {
  final track = ref.watch(currentTrackProvider);
  final custom = isWindowsDesktop
      ? ref.watch(desktopCustomLyricsProvider(lyricTimingKey(track)))
      : null;
  final original = custom == null
      ? ref.watch(lyricsProvider(track.resolvedLyricsAsset).future)
      : Future.value(custom);
  final timing = ref.watch(lyricTimingProvider(lyricTimingKey(track)).future);
  final global = ref.watch(globalLyricTimingProvider.future);
  final document = await original;
  final milliseconds = await timing + await global;
  if (!document.isSynced || milliseconds == 0) return document;
  return LyricsDocument(
    isSynced: true,
    lines: [
      for (final line in document.lines)
        LyricsLine(
          time: line.time + Duration(milliseconds: milliseconds),
          text: line.text,
          translation: line.translation,
          endTime: line.endTime == null
              ? null
              : line.endTime! + Duration(milliseconds: milliseconds),
          words: [
            for (final word in line.words)
              (
                text: word.text,
                at: word.at + Duration(milliseconds: milliseconds),
              ),
          ],
        ),
    ],
  );
});
