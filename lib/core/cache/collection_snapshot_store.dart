import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../performance/track_snapshots.dart';
import '../../shared/models/track.dart';
import 'dart:convert';

class CollectionSnapshot {
  const CollectionSnapshot(this.tracks, this.total, this.syncedAt);
  final List<Track> tracks;
  final int total;
  final DateTime syncedAt;
}

/// Storage is separate from platform transport and widgets. Only completed
/// catalogues enter this mirror; partial requests never delete a usable copy.
/// Credentials, resolved audio URLs and CDN headers do not belong in this DB.
class CollectionSnapshotStore {
  const CollectionSnapshotStore(this.database, this.ownerId);
  final AppDatabase database;
  final String ownerId;

  Future<CollectionSnapshot?> read(String collectionId) async {
    // The marker and rows must describe the same committed generation. Decode
    // after leaving the read transaction so a large catalogue does not hold it.
    final saved = await database.transaction(() async {
      final marker = await database
          .customSelect(
            'SELECT total, synced_at FROM content_collections '
            'WHERE owner_id = ? AND collection_id = ?',
            variables: [Variable(ownerId), Variable(collectionId)],
          )
          .getSingleOrNull();
      if (marker == null) return null;
      final rows = await database
          .customSelect(
            'SELECT snapshot FROM content_collection_tracks '
            'WHERE owner_id = ? AND collection_id = ? ORDER BY position',
            variables: [Variable(ownerId), Variable(collectionId)],
          )
          .get();
      return (
        total: marker.read<int>('total'),
        syncedAt: marker.read<int>('synced_at'),
        snapshots: [for (final row in rows) row.read<String>('snapshot')],
      );
    });
    if (saved == null) return null;
    final tracks = await decodeTrackSnapshots(saved.snapshots);
    return CollectionSnapshot(
      List.unmodifiable(tracks),
      saved.total,
      DateTime.fromMillisecondsSinceEpoch(saved.syncedAt),
    );
  }

  Future<void> replace(
    String collectionId,
    List<Track> tracks,
    int total, {
    required bool Function() isCurrent,
  }) async {
    final rows = tracks.length < 100
        ? _encodeRows(tracks)
        : await compute(
            _encodeRows,
            tracks,
            debugLabel: 'collection-snapshot-encode',
          );
    if (!isCurrent()) return;
    await database.transaction(() async {
      if (!isCurrent()) return;
      await database.customStatement(
        'DELETE FROM content_collection_tracks WHERE owner_id = ? AND collection_id = ?',
        [ownerId, collectionId],
      );
      await database.batch((batch) {
        for (var i = 0; i < rows.length; i++) {
          final row = rows[i];
          batch.customStatement(
            'INSERT INTO content_collection_tracks '
            '(owner_id,collection_id,position,track_id,title,artist,album,snapshot) '
            'VALUES (?,?,?,?,?,?,?,?)',
            [ownerId, collectionId, i, ...row],
          );
        }
        batch.customStatement(
          'INSERT OR REPLACE INTO content_collections '
          '(owner_id,collection_id,total,synced_at) VALUES (?,?,?,?)',
          [ownerId, collectionId, total, DateTime.now().millisecondsSinceEpoch],
        );
        // Bound disk retention per account without touching another owner's
        // mirrors or local/user-authored library tables.
        batch.customStatement(
          'DELETE FROM content_collections WHERE owner_id = ? '
          'AND collection_id NOT IN (SELECT collection_id FROM content_collections '
          'WHERE owner_id = ? ORDER BY synced_at DESC LIMIT 24)',
          [ownerId, ownerId],
        );
        batch.customStatement(
          'DELETE FROM content_collection_tracks WHERE owner_id = ? '
          'AND collection_id NOT IN (SELECT collection_id FROM content_collections '
          'WHERE owner_id = ?)',
          [ownerId, ownerId],
        );
      });
      // An account or generation can retire while the database worker commits.
      // Throwing inside the transaction rolls back both rows and marker.
      if (!isCurrent()) throw StateError('内容同步已取消');
    });
  }
}

List<List<String>> _encodeRows(List<Track> tracks) => [
  for (final track in tracks)
    [
      track.id,
      track.title,
      track.artist,
      track.album,
      jsonEncode({
        ...track.toJson(),
        // Catalogue IDs are resolved again on explicit playback. Saving a
        // temporary transport here could play an expired or unrelated recording.
        if (track.source != TrackSource.local)
          'audioAsset': track.audioAsset.startsWith('mesting-platform://')
              ? track.audioAsset
              : 'mesting-platform://${track.source.name}/${track.source == TrackSource.kugou || track.platformSongId.isEmpty ? track.id : track.platformSongId}',
        'audioHeaders': <String, String>{}, 'audioAlternatives': <String>[],
        'audioOrigin': null, 'playbackQuality': '', 'audioBitrate': 0,
      }),
    ],
];
