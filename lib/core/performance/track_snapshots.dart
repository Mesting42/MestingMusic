import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../../shared/models/track.dart';

List<Track> _decodeTracks(List<String> snapshots) => [
  for (final raw in snapshots)
    Track.fromJson((jsonDecode(raw) as Map).cast<String, Object?>()),
];

Future<List<Track>> decodeTrackSnapshots(List<String> snapshots) =>
    snapshots.length < 100
    ? Future.value(_decodeTracks(snapshots))
    : compute(_decodeTracks, snapshots, debugLabel: 'library-track-snapshots');

typedef PlaybackSnapshot = ({
  List<Track> queue,
  List<Track> history,
  List<Track> previousQueue,
  List<Track> playlistCycle,
});

PlaybackSnapshot _decodePlaybackSnapshot(String raw) {
  final value = jsonDecode(raw);
  List<Track> tracks(List rows) => [
    for (final row in rows)
      Track.fromJson((row as Map).cast<String, Object?>()),
  ];
  // Earlier releases saved a bare queue and had no persistent Previous trail.
  if (value is List) {
    return (
      queue: tracks(value),
      history: const [],
      previousQueue: const [],
      playlistCycle: const [],
    );
  }
  final snapshot = value as Map;
  return (
    queue: tracks(snapshot['queue'] as List),
    history: tracks(snapshot['history'] as List? ?? const []),
    previousQueue: tracks(snapshot['previousQueue'] as List? ?? const []),
    playlistCycle: tracks(snapshot['playlistCycle'] as List? ?? const []),
  );
}

Future<PlaybackSnapshot> decodePlaybackSnapshot(String raw) =>
    raw.length < 128 * 1024
    ? Future.value(_decodePlaybackSnapshot(raw))
    : compute(
        _decodePlaybackSnapshot,
        raw,
        debugLabel: 'playback-queue-restore',
      );

String _encodePlaybackSnapshot(PlaybackSnapshot snapshot) => jsonEncode({
  'queue': snapshot.queue.map((track) => track.toJson()).toList(),
  'history': snapshot.history.map((track) => track.toJson()).toList(),
  if (snapshot.previousQueue.isNotEmpty)
    'previousQueue': snapshot.previousQueue
        .map((track) => track.toJson())
        .toList(),
  if (snapshot.playlistCycle.isNotEmpty)
    'playlistCycle': snapshot.playlistCycle
        .map((track) => track.toJson())
        .toList(),
});

Future<String> encodePlaybackSnapshot(PlaybackSnapshot snapshot) =>
    snapshot.queue.length +
            snapshot.history.length +
            snapshot.previousQueue.length +
            snapshot.playlistCycle.length <
        100
    ? Future.value(_encodePlaybackSnapshot(snapshot))
    : compute(
        _encodePlaybackSnapshot,
        snapshot,
        debugLabel: 'playback-queue-persist',
      );
