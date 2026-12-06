import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/persistence/app_preferences.dart';
import '../../core/platform/lyric_presentation.dart';
import 'status_bar_lyrics.dart';

typedef StatusTextStyle = ({double x, double y, double width, int color});
typedef StatusTextLyric = ({String line, StatusTextStyle style});

final statusTextStyleProvider =
    NotifierProvider<StatusTextStyleController, StatusTextStyle>(
      StatusTextStyleController.new,
    );

/// Fractional positions survive display density and orientation changes.
class StatusTextStyleController extends Notifier<StatusTextStyle> {
  static const _x = 'status_text_lyrics_x_v1';
  static const _y = 'status_text_lyrics_y_v1';
  static const _width = 'status_text_lyrics_width_v1';
  static const _color = 'status_text_lyrics_color_v1';

  @override
  StatusTextStyle build() {
    final preferences = ref.watch(sharedPreferencesProvider);
    return (
      x: (preferences.getDouble(_x) ?? .155).clamp(0, .45),
      y: (preferences.getDouble(_y) ?? .5).clamp(0, 1),
      width: (preferences.getDouble(_width) ?? .33).clamp(.1, .49),
      color: preferences.getInt(_color) ?? 0xffffffff,
    );
  }

  void preview({double? x, double? y, double? width, int? color}) {
    state = (
      x: x ?? state.x,
      y: y ?? state.y,
      width: width ?? state.width,
      color: color ?? state.color,
    );
  }

  Future<void> save() async {
    final snapshot = state;
    final preferences = ref.read(sharedPreferencesProvider);
    final saved = await Future.wait([
      preferences.setDouble(_x, snapshot.x),
      preferences.setDouble(_y, snapshot.y),
      preferences.setDouble(_width, snapshot.width),
      preferences.setInt(_color, snapshot.color),
    ]);
    if (saved.contains(false)) throw StateError('状态栏歌词样式未保存');
  }
}

final statusTextLyricProvider = Provider<StatusTextLyric?>((ref) {
  if (ref.watch(lyricPresentationProvider) != LyricPresentation.statusText) {
    return null;
  }
  final lyric = currentExternalLyric(ref);
  if (lyric == null || lyric.timedLine == null) return null;
  return (line: lyric.line, style: ref.watch(statusTextStyleProvider));
});

class StatusTextLyricsBridge {
  const StatusTextLyricsBridge();
  static const _channel = MethodChannel('com.mesting.music/status_bar_lyrics');

  Future<void> publish(StatusTextLyric? lyric) async {
    if (!supportsStatusBarLyrics) return;
    try {
      await _channel.invokeMethod<void>(
        'publishStatusText',
        lyric == null
            ? null
            : {
                'line': lyric.line,
                'x': lyric.style.x,
                'y': lyric.style.y,
                'width': lyric.style.width,
                'color': lyric.style.color,
              },
      );
    } on MissingPluginException {
      // The host has no system window.
    } on PlatformException {
      // Losing window permission is independent of playback.
    }
  }
}
