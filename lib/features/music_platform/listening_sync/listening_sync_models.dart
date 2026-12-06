import 'dart:convert';

import '../../../shared/models/track.dart';

/// Current-process measurements from a genuine standard authorization only.
/// Legacy grade rows must never be relabelled or copied into this protocol.
const kugouStandardGradeProtocol = 'kugou-standard-v4-new-play-v1';

/// Accepted means the platform acknowledged a write. Verified requires a
/// separate official read-back; the two are deliberately different states.
enum ListeningSyncState {
  queued,
  open,
  dispatched,
  accepted,
  verified,
  unknown,
  rejected,
  coalesced,
  interrupted,
}

class ListeningSyncEntry {
  const ListeningSyncEntry({
    required this.ownerId,
    required this.id,
    required this.kind,
    required this.payload,
    required this.state,
    required this.createdAt,
    required this.updatedAt,
  });
  final String ownerId, id, kind;
  final Map<String, Object?> payload;
  final ListeningSyncState state;
  final DateTime createdAt, updatedAt;

  int number(String key) => int.tryParse('${payload[key]}') ?? 0;
  String text(String key) => '${payload[key] ?? ''}';
}

/// Only an official recording ID is eligible. Hashes, local filenames and
/// generic work/audio IDs cannot be substituted for a mixsongid.
bool isOfficialMusicTrack(Track track) =>
    track.source == TrackSource.kugou &&
    RegExp(r'^kugou_[a-fA-F0-9]{32}$').hasMatch(track.id);

final _mediaHash = RegExp(r'^[a-fA-F0-9]{32}$');

/// The library ID survives source changes and restored queues. Use the
/// origin supplied by the resolver and the URL committed by the decoder.
AudioOrigin? officialKugouListeningOrigin(Track track) {
  final url = Uri.tryParse(track.audioAsset);
  final origin = track.audioOrigin;
  if (!isOfficialMusicTrack(track) ||
      url == null ||
      !_isCommittedKugouAudio(url) ||
      origin == null ||
      !_matchesKugouOrigin(track.id, origin)) {
    return null;
  }
  return origin;
}

/// Downloads preserve the resolver's recording identity. file/content is a
/// transport, not a different music provider. The committed decoder source
/// still needs matching Kugou provenance; unknown old/imported files fail the
/// origin check above, and catalogue-only placeholder URLs remain ineligible.
bool _isCommittedKugouAudio(Uri uri) => switch (uri.scheme) {
  'https' || 'http' => uri.host.isNotEmpty,
  'file' => uri.path.isNotEmpty && uri.path.startsWith('/'),
  'content' => uri.host.isNotEmpty && uri.path.isNotEmpty,
  _ => false,
};

bool _matchesKugouOrigin(String id, AudioOrigin origin) =>
    origin.adapter == AudioOrigin.kugou &&
    origin.recordingId == id &&
    id.startsWith('kugou_') &&
    _mediaHash.hasMatch(id.substring('kugou_'.length)) &&
    _mediaHash.hasMatch(origin.mediaHash);

bool hasKugouPlaybackOrigin(Map<String, Object?> payload) {
  final origin = AudioOrigin.fromJson(payload['audioOrigin']);
  return origin != null &&
      _matchesKugouOrigin('${payload['trackId']}', origin) &&
      origin.mediaHash == payload['hash'] &&
      (origin.albumRecordingId.isEmpty ||
          origin.albumRecordingId == '${payload['recordingId']}');
}

String listeningRecordingId(Track track) {
  if (!isOfficialMusicTrack(track)) return '';
  final value = track.platformSongId;
  return RegExp(r'^[1-9]\d*$').hasMatch(value) ? value : '';
}

Map<String, Object?> listeningPayload(String value) {
  final decoded = jsonDecode(value);
  if (decoded is! Map) throw const FormatException('Invalid listening journal');
  return Map<String, Object?>.from(decoded);
}

class OfficialHistoryFact {
  const OfficialHistoryFact(
    this.recordingId,
    this.playCount,
    this.timeSeconds, {
    this.title = '',
    this.artist = '',
    this.cover = '',
    this.hash = '',
    this.durationMs = 0,
  });
  final String recordingId;
  final int? playCount, timeSeconds;
  final String title, artist, cover, hash;
  final int durationMs;
}

class ListeningSyncSummary {
  const ListeningSyncSummary.counts({
    this.queued = 0,
    this.pendingHistory = 0,
    this.pendingSongs = 0,
    this.pendingSupporting = 0,
    this.accepted = 0,
    this.verified = 0,
    this.uncertain = 0,
    this.rejected = 0,
  });
  ListeningSyncSummary(Iterable<ListeningSyncEntry> rows)
    : queued = rows.where((e) => e.state == ListeningSyncState.queued).length,
      pendingHistory = rows
          .where(
            (e) => e.state == ListeningSyncState.queued && e.kind == 'history',
          )
          .length,
      pendingSongs = rows
          .where(
            (e) => e.state == ListeningSyncState.queued && e.kind == 'history',
          )
          .map((e) => e.text('trackId'))
          .where((id) => id.isNotEmpty)
          .toSet()
          .length,
      pendingSupporting = rows
          .where(
            (e) => e.state == ListeningSyncState.queued && e.kind != 'history',
          )
          .length,
      accepted = rows
          .where((e) => e.state == ListeningSyncState.accepted)
          .length,
      verified = rows
          .where((e) => e.state == ListeningSyncState.verified)
          .length,
      uncertain = rows
          .where(
            (e) =>
                e.state == ListeningSyncState.unknown ||
                e.state == ListeningSyncState.dispatched,
          )
          .length,
      rejected = rows
          .where((e) => e.state == ListeningSyncState.rejected)
          .length;
  final int queued,
      pendingHistory,
      pendingSongs,
      pendingSupporting,
      accepted,
      verified,
      uncertain,
      rejected;
}
