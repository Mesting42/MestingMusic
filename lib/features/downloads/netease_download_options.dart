import '../../shared/models/track.dart';
import '../music_platform/domain/platform_audio_quality.dart';
import '../music_platform/netease/netease_music_repository.dart';
import '../music_platform/netease/netease_track_sources.dart';

/// One immutable download-only decision. Playback source preferences and signed
/// URLs never enter this value or change while its queue task is running.
class AudioDownloadSelection {
  const AudioDownloadSelection(this.quality, {this.source});
  final PlatformAudioQuality quality;
  final NeteaseTrackSource? source;
}

/// Download preference is explicit and independent of playback's downgrade
/// chain. Master is preferred over spatial alternatives; availability is still
/// decided by the current account's exact download response, never this list.
const neteaseDownloadPreference = [
  PlatformAudioQuality.jyMaster,
  PlatformAudioQuality.jyEffect,
  PlatformAudioQuality.vivid,
  PlatformAudioQuality.dolby,
  PlatformAudioQuality.sky,
  PlatformAudioQuality.hiRes,
  PlatformAudioQuality.lossless,
  PlatformAudioQuality.high,
  PlatformAudioQuality.higher,
  PlatformAudioQuality.standard,
];

typedef NeteaseDownloadRequest =
    Future<Map<String, dynamic>> Function(PlatformAudioQuality quality);

/// Shared by entitlement discovery and the actual queue resolver. A playback
/// URL, preview, wrong recording, denied response, or silently downgraded tier
/// cannot establish a downloadable choice. Signed URLs are not persisted here.
Map<String, dynamic>? officialNeteaseDownloadRow(
  Map<String, dynamic> payload,
  Track track,
  PlatformAudioQuality quality,
) {
  if (payload['code'] != null && '${payload['code']}' != '200') return null;
  final data = payload['data'];
  final row = NeteaseMusicRepository.object(
    data is List && data.length == 1 ? data.single : data,
  );
  final id = NeteaseMusicRepository.songId(track.id);
  final uri = Uri.tryParse('${row['url'] ?? ''}');
  if ((row['code'] != null && '${row['code']}' != '200') ||
      '${row['id']}' != id ||
      row['freeTrialInfo'] != null ||
      uri == null ||
      !{'http', 'https'}.contains(uri.scheme) ||
      uri.host.isEmpty ||
      PlatformAudioQuality.fromNeteaseLevel(row['level']) != quality) {
    return null;
  }
  final duration = int.tryParse('${row['time']}') ?? 0;
  if (duration > 0 &&
      duration <= 90000 &&
      track.duration.inMilliseconds > duration + 2000) {
    return null;
  }
  return row;
}

/// Bounded account-owned discovery. Probe every known tier because /song/detail
/// can omit master/spatial resources that the download endpoint does provide.
/// This only requests entitlement metadata: media bytes are inspected by the
/// queue after explicit confirmation. Account changes/disposal cancel callers.
Future<Set<PlatformAudioQuality>> verifiedNeteaseDownloadQualities({
  required Track track,
  required NeteaseDownloadRequest request,
  required bool Function() current,
}) async {
  final available = <PlatformAudioQuality>{};
  var cursor = 0;
  Future<void> worker() async {
    while (current() && cursor < neteaseDownloadPreference.length) {
      final quality = neteaseDownloadPreference[cursor++];
      try {
        final payload = await request(quality);
        if (current() &&
            officialNeteaseDownloadRow(payload, track, quality) != null) {
          available.add(quality);
        }
      } catch (_) {
        // A failed probe grants no rights. The sheet retains an explicit retry
        // and source choice; it must not invent entitlement or auto-download.
      }
    }
  }

  await Future.wait([worker(), worker(), worker()]);
  return available;
}
