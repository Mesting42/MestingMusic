import '../../features/music_platform/music_platform_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../persistence/app_preferences.dart';
import '../../features/music_platform/platform_backend_providers.dart';
import 'music_equalizer.dart';
import 'playback_providers.dart';

final musicEqualizerBridgeProvider = Provider<MusicEqualizerBridge>((ref) {
  ref.watch(usesNeteaseProvider);
  // An account epoch owns the native effect as well as its rights check.
  ref.watch(
    platformAccountProvider.select(
      (state) => (state.value?.ownerId, state.value?.token),
    ),
  );
  return AndroidMusicEqualizerBridge();
});
final musicEqualizerProvider = Provider<MusicEqualizerController>((ref) {
  final handler = ref.watch(audioHandlerProvider);
  final preferenceKey = ref.watch(usesNeteaseProvider)
      ? '${musicEqualizerPreferenceKey}_netease'
      : musicEqualizerPreferenceKey;
  final controller = MusicEqualizerController(
    bridge: ref.watch(musicEqualizerBridgeProvider),
    preferences: ref.watch(sharedPreferencesProvider),
    sessions: handler.androidAudioSessionIdStream,
    currentSession: handler.androidAudioSessionId,
    preferenceKey: preferenceKey,
    migrateNeteasePresets: ref.watch(usesNeteaseProvider),
  );
  ref.onDispose(controller.dispose);
  return controller;
});
