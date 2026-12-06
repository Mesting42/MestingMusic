import 'kugou_friend_listen_repository.dart';
import 'together_models.dart';

/// Covers the delay between an accepted seek and its first room snapshot.
/// The server reports seconds, while the initiating decoder can seek in ms.
class KugouRoomSeek {
  KugouRoomSeek(this.room, this.song, this.target, {required this.playing});

  final KugouFriendRoom room;
  final TogetherSong song;
  final Duration target;
  final bool playing;
  final Stopwatch _age = Stopwatch()..start();

  Duration get position => playing ? target + _age.elapsed : target;

  bool protects(KugouFriendRoom current, TogetherPlayerSnapshot snapshot) =>
      current == room &&
      song.matches(snapshot.hash, snapshot.mixId) &&
      snapshot.playing == playing &&
      _age.elapsed < const Duration(seconds: 6) &&
      (position - snapshot.position).abs() > const Duration(seconds: 2);
}
