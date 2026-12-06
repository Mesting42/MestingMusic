import '../../../shared/models/track.dart';
import '../domain/platform_audio_quality.dart';

/// Read old snapshots conservatively. A fallback label proves its provider but
/// does not invent that provider's recording ID or capabilities.
AudioOrigin? playbackAudioOrigin(Track track) {
  if (track.hasLocalAudio) return null;
  if (track.audioOrigin != null) return track.audioOrigin;
  const marker = '备用音源 · ';
  if (track.availabilityMessage.startsWith(marker)) {
    return AudioOrigin(track.availabilityMessage.substring(marker.length), '');
  }
  return switch (track.source) {
    TrackSource.netease => AudioOrigin(AudioOrigin.netease, track.id),
    TrackSource.kugou => AudioOrigin(AudioOrigin.kugou, track.id),
    _ => null,
  };
}

class VerifiedPlaybackQualities {
  VerifiedPlaybackQualities(
    this.track,
    Map<PlatformAudioQuality, Track> values, {
    required this.current,
    Iterable<PlatformAudioQuality>? candidates,
    this.reloadTier,
  }) : values = Map.unmodifiable(values),
       candidates = Set.unmodifiable(candidates ?? values.keys);
  final Track track;
  final Map<PlatformAudioQuality, Track> values;

  /// Resource tiers remain visible when this account cannot obtain a complete
  /// stream. Only [values] may ever be passed to the audio handler.
  final Set<PlatformAudioQuality> candidates;
  final bool Function() current;
  final Future<Track?> Function(
    PlatformAudioQuality tier,
    bool Function() current,
  )?
  reloadTier;
  AudioOrigin? get origin => playbackAudioOrigin(track);

  Future<Track?> retry(
    PlatformAudioQuality tier,
    bool Function() active,
  ) async {
    bool valid() => current() && active();
    final load = reloadTier;
    if (load == null || !valid() || !values.containsKey(tier)) return null;
    final resolved = await load(tier, valid);
    return valid() && _verifiedTier(track, resolved, tier) ? resolved : null;
  }
}

/// Resource metadata is only a candidate list. Two bounded workers verify the
/// exact recording/provider, actual tier and full stream without touching the
/// player. A preview, downgrade or failed account entitlement is never offered.
Future<Map<PlatformAudioQuality, Track>> verifyPlaybackQualities({
  required Track track,
  required Iterable<PlatformAudioQuality> candidates,
  required Future<Track?> Function(PlatformAudioQuality) resolve,
  required bool Function() current,
}) async {
  final result = <PlatformAudioQuality, Track>{};
  final actual = PlatformAudioQuality.fromCode(track.playbackQuality);
  if (actual != null && _stream(track)) result[actual] = track;
  final queue = candidates
      .toSet()
      .where((tier) => !result.containsKey(tier))
      .toList();
  var index = 0;
  Future<void> worker() async {
    while (current() && index < queue.length) {
      final tier = queue[index++];
      try {
        final resolved = await resolve(tier);
        if (current() &&
            resolved != null &&
            _verifiedTier(track, resolved, tier)) {
          result[tier] = resolved;
        }
      } catch (_) {
        // An unavailable tier does not suppress other proven capabilities.
      }
    }
  }

  await Future.wait([worker(), worker()]);
  return current() ? Map.unmodifiable(result) : const {};
}

bool _stream(Track value) {
  final uri = Uri.tryParse(value.audioAsset);
  return !value.isPreview &&
      uri != null &&
      {'http', 'https'}.contains(uri.scheme) &&
      uri.host.isNotEmpty &&
      uri.userInfo.isEmpty;
}

bool _verifiedTier(
  Track original,
  Track? candidate,
  PlatformAudioQuality tier,
) =>
    candidate != null &&
    candidate.id == original.id &&
    candidate.source == original.source &&
    playbackAudioOrigin(candidate) == playbackAudioOrigin(original) &&
    candidate.playbackQuality == tier.code &&
    _stream(candidate);
