import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/persistence/app_preferences.dart';

/// A separate preference keeps every existing cover style as an available default.
final playerFullscreenCoverProvider =
    NotifierProvider<PlayerFullscreenCover, bool>(PlayerFullscreenCover.new);

class PlayerFullscreenCover extends Notifier<bool> {
  static const preferenceKey = 'player_fullscreen_cover_android';

  @override
  bool build() =>
      ref.watch(sharedPreferencesProvider).getBool(preferenceKey) ?? false;

  Future<void> toggle() async {
    final enabled = !state;
    state = enabled;
    await ref.read(sharedPreferencesProvider).setBool(preferenceKey, enabled);
  }
}
