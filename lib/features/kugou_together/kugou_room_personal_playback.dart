import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/audio/mesting_audio_handler.dart';
import '../../core/audio/playback_mode.dart';
import '../../core/performance/track_snapshots.dart';
import '../../shared/models/track.dart';

/// Keeps one personal session for an account, including across room switches
/// and app restarts. Normal playback persistence skips the shared queue while
/// this checkpoint exists.
class KugouRoomPersonalPlayback {
  KugouRoomPersonalPlayback({
    required this.preferences,
    required this.ownerId,
    required this.audio,
    required this.prepareOwner,
    required this.savePersonalQueue,
  });

  final SharedPreferences preferences;
  final String ownerId;
  final MestingAudioHandler audio;
  final Future<void> Function() prepareOwner;
  final Future<void> Function() savePersonalQueue;

  static String keyFor(String ownerId) =>
      'mesting_kugou_personal_before_room_v1:$ownerId';

  String get _key => keyFor(ownerId);
  bool get hasCheckpoint => preferences.containsKey(_key);

  Track _catalogueTrack(Track track) => track.isRemote
      ? track.copyWith(
          audioAsset: '',
          audioAlternatives: const [],
          audioHeaders: const {},
          clearAudioOrigin: true,
        )
      : track;

  Future<void> capture() async {
    if (hasCheckpoint) return;
    // Read the queue, clock and order together, before the first await.
    final position = audio.currentPosition.inMilliseconds;
    final playing = audio.playbackState.value.playing;
    final order = audio.playbackOrder.serialized;
    final queue = await encodePlaybackSnapshot((
      queue: audio.persistedQueue.map(_catalogueTrack).toList(),
      history: audio.playbackHistorySnapshot.map(_catalogueTrack).toList(),
      previousQueue: audio.previousQueueSnapshot,
      playlistCycle: audio.playlistCycleSnapshot.map(_catalogueTrack).toList(),
    ));
    final saved = await preferences.setString(
      _key,
      jsonEncode({
        'queue': queue,
        'position': position,
        'playing': playing,
        'order': order,
      }),
    );
    if (!saved) {
      throw StateError('Cannot save personal playback before joining');
    }
  }

  Future<void> restore(bool Function() isCurrent) async {
    final stored = preferences.getString(_key);
    if (stored == null || !isCurrent()) return;
    await prepareOwner();
    if (!isCurrent()) return;
    final revision = audio.transportRevision;
    final value = (jsonDecode(stored) as Map).cast<String, Object?>();
    final snapshot = await decodePlaybackSnapshot(value['queue'] as String);
    if (!isCurrent()) return;
    // A newer local play/queue command wins over a delayed restoration.
    if (audio.transportRevision == revision) {
      final order = PlaybackOrder.parse(value['order'] as String);
      if (snapshot.queue.isEmpty) {
        await audio.clearSession(isCurrent: isCurrent);
      } else {
        final restored = await audio.restoreSession(
          tracks: snapshot.queue,
          history: snapshot.history,
          previousQueue: snapshot.previousQueue,
          playlistCycle: snapshot.playlistCycle,
          currentIndex: 0,
          position: Duration(milliseconds: value['position'] as int),
          mode: order.legacy,
          order: order,
          deferSource: true,
          isCurrent: isCurrent,
        );
        if (restored &&
            value['playing'] == true &&
            audio.transportRevision == revision &&
            isCurrent()) {
          await audio.play(togetherGuard: isCurrent);
        }
      }
    }
    if (isCurrent() && preferences.getString(_key) == stored) {
      await savePersonalQueue();
      if (isCurrent() && preferences.getString(_key) == stored) {
        await preferences.remove(_key);
      }
    }
  }
}
