import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/platform_audio_quality.dart';
import '../../music_platform_providers.dart';

bool get usesAndroidTogetherRights =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// This scope belongs to the active account and room runtime. It never writes
/// playback preferences or confers rights based on a local membership badge.
final neteaseTogetherLimitedProvider =
    NotifierProvider<NeteaseTogetherLimited, bool>(NeteaseTogetherLimited.new);

class NeteaseTogetherLimited extends Notifier<bool> {
  @override
  bool build() {
    if (usesAndroidTogetherRights) {
      ref.watch(
        platformAccountProvider.select(
          (account) => (
            account.value?.platform,
            account.value?.ownerId,
            account.value?.token,
          ),
        ),
      );
    }
    return false;
  }

  bool update(bool limited) {
    if (!usesAndroidTogetherRights || state == limited) return false;
    state = limited;
    return true;
  }
}

bool togetherFreeQuality(PlatformAudioQuality quality) =>
    quality == PlatformAudioQuality.standard ||
    quality == PlatformAudioQuality.higher ||
    quality == PlatformAudioQuality.high;

PlatformAudioQuality togetherCappedQuality(PlatformAudioQuality quality) =>
    togetherFreeQuality(quality) ? quality : PlatformAudioQuality.high;

/// Only the platform's account-bound profile field is a membership signal.
bool? togetherProfileMembership(Map<String, dynamic> profile, String userId) {
  if ('${profile['userId'] ?? ''}' != userId || userId.isEmpty) return null;
  final type = int.tryParse('${profile['vipType']}');
  return type == null || type < 0 ? null : type > 0;
}
