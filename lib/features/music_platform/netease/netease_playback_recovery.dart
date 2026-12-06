import '../../../core/audio/mesting_audio_handler.dart';
import '../../../shared/models/track.dart';
import '../data/music_platform_api.dart';

/// The allowed sources confirmed that this recording has no playable media.
/// Network, account, and malformed-response failures use the ordinary error.
class NeteaseRecordingUnavailable extends MusicPlatformException {
  const NeteaseRecordingUnavailable(super.message, {required super.code});
}

/// Called only for automatic advancement. A later selection can resolve the
/// same recording again, so a failed address is not a permanent block.
bool neteaseCanSkipPlaybackFailure(Track track, Object error) =>
    track.source == TrackSource.netease &&
    (error is NeteaseRecordingUnavailable ||
        PlaybackMediaOpenException.matches(error) ||
        error is MusicPlatformException &&
            const {
              'no_complete_recording',
              'source_address',
            }.contains(error.code));
