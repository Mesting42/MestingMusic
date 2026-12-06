import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../persistence/app_preferences.dart';

enum LyricPresentation {
  off('关闭'),
  desktop('桌面歌词'),
  statusText('状态栏歌词'),
  island('灵动岛歌词');

  const LyricPresentation(this.label);
  final String label;
}

final lyricPresentationProvider =
    NotifierProvider<LyricPresentationController, LyricPresentation>(
      LyricPresentationController.new,
    );

/// One persisted choice owns all three external surfaces. The Android bridge
/// retires the previous surface before a new provider can publish lyrics.
class LyricPresentationController extends Notifier<LyricPresentation> {
  static const _key = 'external_lyric_presentation_v1';
  static const _channel = MethodChannel('com.mesting.music/status_bar_lyrics');
  Future<void> _pending = Future.value();

  @override
  LyricPresentation build() {
    final preferences = ref.watch(sharedPreferencesProvider);
    final saved = preferences.getString(_key);
    return LyricPresentation.values
            .where((mode) => mode.name == saved)
            .firstOrNull ??
        ((preferences.getBool('status_bar_lyrics_enabled_v1') ?? false)
            ? LyricPresentation.island
            : LyricPresentation.off);
  }

  Future<void> select(LyricPresentation mode) {
    final task = _pending.then((_) async {
      if (!ref.mounted) return;
      final preferences = ref.read(sharedPreferencesProvider);
      if (!await preferences.setString(_key, mode.name)) {
        throw StateError('歌词呈现方式未保存');
      }
      await _sendMode(mode);
      if (ref.mounted) state = mode;
    });
    // A failed write does not block later user choices.
    _pending = task.catchError((Object _) {});
    return task;
  }

  Future<void> synchronize() => _pending.then((_) async {
    if (ref.mounted) await _sendMode(state);
  });

  Future<void> _sendMode(LyricPresentation mode) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('selectPresentation', mode.name);
    } on MissingPluginException {
      // Host tests have no Android surfaces.
    } on PlatformException {
      // The playback activity can reattach while changing orientation.
    }
  }
}
