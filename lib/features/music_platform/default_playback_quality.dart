import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/persistence/app_preferences.dart';
import '../../core/platform/windows_desktop.dart';
import '../../shared/models/track.dart';
import 'domain/platform_audio_quality.dart';

/// Defaults are scoped to the recording's source, independent of the current
/// library tab. A manual current-song switch remains a separate strict action.
class DefaultPlaybackQuality extends Notifier<Map<TrackSource, String>> {
  static String key(TrackSource source) =>
      'default_playback_quality_193_${source.name}';
  @override
  Map<TrackSource, String> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    return {
      for (final source in supported)
        source: _defaultChoice(source, prefs.getString(key(source))),
    };
  }

  static const supported = [
    TrackSource.netease,
    TrackSource.kugou,
    TrackSource.qishui,
  ];
  Future<void> select(TrackSource source, String value) async {
    if (!supported.contains(source) ||
        (value != 'auto' && !options(source).any((q) => q.code == value))) {
      return;
    }
    if (!await ref
        .read(sharedPreferencesProvider)
        .setString(key(source), value)) {
      throw StateError('音质偏好未保存');
    }
    state = {...state, source: value};
  }

  static List<PlatformAudioQuality> options(TrackSource source) =>
      source == TrackSource.netease
      ? PlatformAudioQuality.neteaseOrder
            .where((tier) => _defaultChoice(source, tier.code) != 'auto')
            .toList(growable: false)
      : source == TrackSource.qishui
      ? [PlatformAudioQuality.standard, PlatformAudioQuality.high]
      : PlatformAudioQuality.values.take(4).toList();
}

String _defaultChoice(TrackSource source, String? value) {
  // Windows queue/restore uses direct streaming. E-AC-3 and AV3A use the
  // software decoder on explicit same-track selections.
  if (isWindowsDesktop &&
      source == TrackSource.netease &&
      (value == PlatformAudioQuality.vivid.code ||
          value == PlatformAudioQuality.dolby.code)) {
    return 'auto';
  }
  return value ?? 'auto';
}

final defaultPlaybackQualityProvider =
    NotifierProvider<DefaultPlaybackQuality, Map<TrackSource, String>>(
      DefaultPlaybackQuality.new,
    );

PlatformAudioQuality preferredPlaybackQuality(
  Map<TrackSource, String> settings,
  TrackSource source,
) {
  final value = _defaultChoice(source, settings[source]);
  return PlatformAudioQuality.fromCode(value) ??
      (source == TrackSource.netease
          ? (isWindowsDesktop
                ? PlatformAudioQuality.sky
                : PlatformAudioQuality.vivid)
          : PlatformAudioQuality.hiRes);
}
