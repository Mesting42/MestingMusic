import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_room_initial_queue.dart';
import 'package:mesting_music/features/kugou_together/kugou_room_seek.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/netease/together/together_playback_command.dart';
import 'package:mesting_music/features/music_platform/netease/together/together_playback_stall.dart';
import 'package:mesting_music/shared/models/track.dart';

Track _track(int id) => TogetherSong(
  hash: id.toRadixString(16).padLeft(32, '0'),
  mixId: '$id',
  title: 'Track $id',
).track;

void main() {
  test('room recording recognises the catalogue timeLength alias', () {
    final song = TogetherSong.fromJson({'timeLength': 249123});
    expect(song.duration, const Duration(milliseconds: 249123));
  });

  test(
    'room seed preserves order around its current recording and supplements to 30',
    () async {
      final playing = _track(2);
      final result = await KugouRoomInitialQueue.prepare(
        currentTrack: playing,
        currentSong: TogetherSong.fromTrack(playing)!,
        queue: [_track(1), playing, _track(3)],
        discover: (count) async {
          expect(count, 27);
          return [
            _track(1),
            _track(2),
            ...List.generate(40, (i) => _track(i + 4)),
          ];
        },
        current: () => true,
      );
      expect(result.preceding.map((song) => song.mixId), ['1']);
      expect(
        result.following.map((song) => song.mixId),
        List.generate(28, (i) => '${i + 3}'),
      );
    },
  );

  test('accepted seek ignores a delayed old same-song position only', () {
    const room = KugouFriendRoom(
      id: 1,
      eventId: 'a',
      ownerId: 'b',
      listVersion: 'c',
    );
    final song = TogetherSong.fromTrack(_track(1))!;
    final other = TogetherSong.fromTrack(_track(2))!;
    const target = Duration(minutes: 3, seconds: 13);
    final seek = KugouRoomSeek(room, song, target, playing: false);
    TogetherPlayerSnapshot snapshot(
      TogetherSong recording,
      Duration position,
    ) => TogetherPlayerSnapshot(
      hash: recording.hash,
      mixId: recording.mixId,
      playing: false,
      position: position,
      receivedAt: DateTime.now(),
    );
    expect(
      seek.protects(room, snapshot(song, const Duration(seconds: 52))),
      isTrue,
    );
    expect(seek.protects(room, snapshot(song, target)), isFalse);
    expect(seek.protects(room, snapshot(other, Duration.zero)), isFalse);
  });

  test('NetEase retries a stalled PLAY but does not rewind a genuine end', () {
    final stall = TogetherPlaybackStall();
    const command = TogetherPlaybackCommand(
      songId: '1',
      userId: '2',
      token: 'room:8',
      sequence: 8,
      playing: true,
      position: Duration(seconds: 58),
    );
    bool retry(int seconds, Duration position) => stall.shouldRecover(
      command,
      now: Duration(seconds: seconds),
      localPosition: position,
      length: const Duration(minutes: 4, seconds: 18),
    );
    expect(retry(0, Duration.zero), isFalse);
    expect(retry(11, Duration.zero), isTrue);
    expect(retry(12, Duration.zero), isFalse);
    const end = Duration(minutes: 4, seconds: 18);
    expect(retry(30, end), isFalse);
    expect(retry(45, end), isFalse);
  });
}
