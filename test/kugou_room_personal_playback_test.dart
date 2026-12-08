import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/features/kugou_together/kugou_room_personal_playback.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_transition_test.dart' show tune;
import 'support/deterministic_audio_player.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final playing in [true, false]) {
    test(
      'leave restores the personal queue, time and playing=$playing',
      () async {
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final player = DeterministicAudioPlayer();
        final audio = MestingAudioHandler(tracks: [], player: player);
        addTearDown(audio.debugDispose);
        const position = Duration(seconds: 12);
        await audio.replaceQueue(
          [tune('personal'), tune('personal-next')],
          initialPosition: position,
          autoplay: playing,
        );
        await audio.setPlaybackMode(PlaybackMode.single);
        var commits = 0;
        final checkpoint = KugouRoomPersonalPlayback(
          preferences: preferences,
          ownerId: 'kugou:personal',
          audio: audio,
          prepareOwner: () async {},
          savePersonalQueue: () async => commits++,
        );
        await checkpoint.capture();
        await audio.replaceQueue([tune('room'), tune('room-next')]);
        // Switching rooms retains the first personal checkpoint.
        await checkpoint.capture();
        await checkpoint.restore(() => false);
        expect(checkpoint.hasCheckpoint, isTrue);
        expect(audio.mediaItem.value?.id, 'room');
        await checkpoint.restore(() => true);
        expect(audio.persistedQueue.map((item) => item.id), [
          'personal',
          'personal-next',
        ]);
        expect(audio.currentPosition, position);
        expect(player.active, playing);
        expect(audio.playbackMode, PlaybackMode.single);
        expect(checkpoint.hasCheckpoint, isFalse);
        expect(commits, 1);
      },
    );
  }

  test(
    'a guest who entered without a queue returns to an empty player',
    () async {
      SharedPreferences.setMockInitialValues({});
      final audio = MestingAudioHandler(
        tracks: [],
        player: DeterministicAudioPlayer(),
      );
      addTearDown(audio.debugDispose);
      var emptyCommitted = false;
      final checkpoint = KugouRoomPersonalPlayback(
        preferences: await SharedPreferences.getInstance(),
        ownerId: 'kugou:empty',
        audio: audio,
        prepareOwner: () async {},
        savePersonalQueue: () async =>
            emptyCommitted = audio.persistedQueue.isEmpty,
      );
      await checkpoint.capture();
      await audio.replaceQueue([tune('room')]);
      await checkpoint.restore(() => true);
      expect(audio.mediaItem.value, isNull);
      expect(emptyCommitted, isTrue);
      expect(checkpoint.hasCheckpoint, isFalse);
    },
  );
}
