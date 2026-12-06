import '../../../shared/models/track.dart';
import '../domain/platform_audio_quality.dart';

/// Read old snapshots conservatively. A fallback label proves its provider but
/// does not invent that provider's recording ID or capabilities.
AudioOrigin? playbackAudioOrigin(Track track) {
  if (track.hasLocalAudio) return null;
  final origin = track.audioOrigin;
  if (origin != null) {
    // Saved NetEase tracks may carry the bare numeric ID while the current
    // playback API uses the same ID with the library's netease_ prefix.
    if (origin.isNetease && RegExp(r'^\d+$').hasMatch(origin.recordingId)) {
      return AudioOrigin(
        origin.adapter,
        'netease_${origin.recordingId}',
        mediaHash: origin.mediaHash,
        albumRecordingId: origin.albumRecordingId,
      );
    }
    return origin;
  }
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
    this.verifyOnSelection = false,
  }) : values = Map.unmodifiable(values),
       candidates = Set.unmodifiable(candidates ?? values.keys);
  final Track track;
  final Map<PlatformAudioQuality, Track> values;

  /// Resource metadata describes the recording. Eligibility and the exact
  /// stream still have to be checked for this account.
  final Set<PlatformAudioQuality> candidates;
  final bool verifyOnSelection;
  final _warmTiers = <PlatformAudioQuality, Future<Track?>>{};
  Stopwatch? _warmClock;
  static const _warmLifetime = Duration(seconds: 15);
  final bool Function() current;
  final Future<Track?> Function(
    PlatformAudioQuality tier,
    bool Function() current,
  )?
  reloadTier;
  AudioOrigin? get origin => playbackAudioOrigin(track);

  bool canSelect(PlatformAudioQuality tier) =>
      values.containsKey(tier) ||
      (verifyOnSelection && candidates.contains(tier) && reloadTier != null);

  /// Warm only the supplied tiers after the resource catalogue is available.
  /// A short, account-bound lease keeps signed sources out of persistent
  /// caches. The player's normal retry can request a fresh address.
  void warmSelection(Iterable<PlatformAudioQuality> tiers) {
    if (!verifyOnSelection || !current() || _warmClock != null) return;
    _warmClock = Stopwatch()..start();
    for (final tier in tiers) {
      if (!canSelect(tier) || values.containsKey(tier)) continue;
      _warmTiers[tier] = retry(tier, () => true).catchError((Object _) => null);
    }
  }

  Future<Track?> forSelection(
    PlatformAudioQuality tier,
    bool Function() active,
  ) async {
    if (!current() || !active() || !canSelect(tier)) return null;
    if (!verifyOnSelection) return values[tier];
    final warm = _warmTiers.remove(tier);
    final clock = _warmClock;
    if (warm != null && clock != null && clock.elapsed < _warmLifetime) {
      final verified = await warm;
      if (!current() || !active()) return null;
      if (verified != null && clock.elapsed < _warmLifetime) return verified;
    }
    return retry(tier, active);
  }

  Future<Track?> retry(
    PlatformAudioQuality tier,
    bool Function() active,
  ) async {
    bool valid() => current() && active();
    final load = reloadTier;
    if (load == null || !valid() || !canSelect(tier)) return null;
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
