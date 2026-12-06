import 'dart:convert';
import '../performance/track_snapshots.dart';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../../shared/models/track.dart';

part 'app_database.g.dart';

const legacyLibraryOwnerId = '__legacy_local__';

class FavoriteTracks extends Table {
  TextColumn get ownerId =>
      text().withDefault(const Constant(legacyLibraryOwnerId))();
  TextColumn get trackId => text()();
  TextColumn get trackSnapshot => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();
  DateTimeColumn get deletedAt => dateTime().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, trackId};
}

class UserPlaylists extends Table {
  TextColumn get ownerId =>
      text().withDefault(const Constant(legacyLibraryOwnerId))();
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get coverAsset => text().nullable()();
  TextColumn get coverCloudId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, id};
}

class UserPlaylistTracks extends Table {
  TextColumn get ownerId =>
      text().withDefault(const Constant(legacyLibraryOwnerId))();
  TextColumn get playlistId => text()();
  TextColumn get trackId => text()();
  TextColumn get trackSnapshot => text()();
  IntColumn get sortOrder => integer()();
  DateTimeColumn get addedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, playlistId, trackId};
}

/// Per-account local Outbox.
///
/// Library edits are first committed to the device database so the UI can
/// update immediately. The synchronizer later sends these compact mutations
/// to the backend and acknowledges them only after the server accepts them.
// Compatibility-only table: preserve its schema and historical rows during
// upgrades. The retired account's cloud readers, writers and journal are gone;
// current three-platform synchronization uses each platform repository.
class SyncMutations extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get ownerId => text()();
  TextColumn get entityType => text()();
  TextColumn get entityId => text()();
  TextColumn get operation => text()();
  TextColumn get payload => text().withDefault(const Constant('{}'))();
  IntColumn get attemptCount => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

class PlaybackSessions extends Table {
  TextColumn get ownerId =>
      text().withDefault(const Constant(legacyLibraryOwnerId))();
  IntColumn get id => integer()();
  TextColumn get queueSnapshot => text()();
  IntColumn get currentIndex => integer()();
  IntColumn get positionMs => integer()();
  TextColumn get playbackMode => text()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, id};
}

class PlaybackHistories extends Table {
  TextColumn get ownerId =>
      text().withDefault(const Constant(legacyLibraryOwnerId))();
  TextColumn get trackId => text()();
  TextColumn get trackSnapshot => text()();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  IntColumn get completedPlayCount =>
      integer().withDefault(const Constant(0))();
  IntColumn get totalPlayedMs => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, trackId};
}

class PlaybackDailyHistories extends Table {
  TextColumn get ownerId =>
      text().withDefault(const Constant(legacyLibraryOwnerId))();
  TextColumn get dayKey => text()();
  TextColumn get trackId => text()();
  TextColumn get trackSnapshot => text()();
  IntColumn get playCount => integer().withDefault(const Constant(0))();
  IntColumn get totalPlayedMs => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastPlayedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, dayKey, trackId};
}

/// Durable platform reporting journal, separate from Mesting's cloud outbox.
/// A dispatched write is never made eligible for a blind retry after a crash.
/// Only compact facts are stored here; tokens and device identifiers stay out.
@DataClassName('PlatformListeningOutbox')
class PlatformListeningOutboxes extends Table {
  TextColumn get ownerId => text()();
  TextColumn get eventId => text()();
  TextColumn get kind => text()();
  TextColumn get payload => text()();
  TextColumn get state => text().withDefault(const Constant('queued'))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {ownerId, eventId};
}

@DriftDatabase(
  tables: [
    FavoriteTracks,
    UserPlaylists,
    UserPlaylistTracks,
    SyncMutations,
    PlaybackSessions,
    PlaybackHistories,
    PlaybackDailyHistories,
    PlatformListeningOutboxes,
  ],
)
/// Device-local source of truth for the music library and playback state.
///
/// Every user-owned row carries an [ownerId]. That isolation is essential when
/// accounts switch on the same device: a cached playlist, listening history or
/// pending cloud mutation must never become visible to the next account.
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'mesting_music'));

  @override
  int get schemaVersion => 8;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (migrator) async {
      await migrator.createAll();
      await _createListeningJournalIndexes();
      await _createContentSnapshotTables();
    },
    onUpgrade: (migrator, from, to) async {
      if (from < 2) {
        await migrator.alterTable(
          // Existing pinned audio/cache or schema migration API; covered by regression tests.
          // ignore: experimental_member_use
          TableMigration(
            favoriteTracks,
            newColumns: [
              favoriteTracks.ownerId,
              favoriteTracks.updatedAt,
              favoriteTracks.deletedAt,
            ],
            columnTransformer: {
              favoriteTracks.updatedAt: favoriteTracks.createdAt,
            },
          ),
        );
        await migrator.alterTable(
          // Existing pinned audio/cache or schema migration API; covered by regression tests.
          // ignore: experimental_member_use
          TableMigration(userPlaylists, newColumns: [userPlaylists.ownerId]),
        );
        await migrator.alterTable(
          // Existing pinned audio/cache or schema migration API; covered by regression tests.
          // ignore: experimental_member_use
          TableMigration(
            userPlaylistTracks,
            newColumns: [userPlaylistTracks.ownerId],
          ),
        );
        await migrator.createTable(syncMutations);
      }
      if (from < 3) {
        await migrator.createTable(playbackDailyHistories);
      }
      if (from < 4) {
        await migrator.addColumn(
          playbackHistories,
          playbackHistories.completedPlayCount,
        );
      }
      if (from < 5) {
        await migrator.alterTable(
          // Existing pinned audio/cache or schema migration API; covered by regression tests.
          // ignore: experimental_member_use
          TableMigration(
            playbackSessions,
            newColumns: [playbackSessions.ownerId],
          ),
        );
        await migrator.alterTable(
          // Existing pinned audio/cache or schema migration API; covered by regression tests.
          // ignore: experimental_member_use
          TableMigration(
            playbackHistories,
            newColumns: [playbackHistories.ownerId],
          ),
        );
        await migrator.alterTable(
          // Existing pinned audio/cache or schema migration API; covered by regression tests.
          // ignore: experimental_member_use
          TableMigration(
            playbackDailyHistories,
            newColumns: [playbackDailyHistories.ownerId],
          ),
        );
      }
      if (from < 6) {
        await migrator.addColumn(userPlaylists, userPlaylists.coverCloudId);
      }
      if (from < 7) {
        await migrator.createTable(platformListeningOutboxes);
        await _createListeningJournalIndexes();
      }
      if (from < 8) await _createContentSnapshotTables();
    },
  );

  /// Read-only platform mirrors have their own namespace. They never become
  /// local favorites or pending cloud writes. A transaction replaces the
  /// ordered rows and marker together, so interrupted sync retains the last
  /// complete, queryable collection after restart.
  Future<void> _createContentSnapshotTables() async {
    await customStatement('''CREATE TABLE IF NOT EXISTS content_collections (
      owner_id TEXT NOT NULL, collection_id TEXT NOT NULL,
      total INTEGER NOT NULL, synced_at INTEGER NOT NULL,
      PRIMARY KEY (owner_id, collection_id))''');
    await customStatement(
      '''CREATE TABLE IF NOT EXISTS content_collection_tracks (
      owner_id TEXT NOT NULL, collection_id TEXT NOT NULL,
      position INTEGER NOT NULL, track_id TEXT NOT NULL,
      title TEXT NOT NULL, artist TEXT NOT NULL, album TEXT NOT NULL,
      snapshot TEXT NOT NULL,
      PRIMARY KEY (owner_id, collection_id, position))''',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS content_collection_ids '
      'ON content_collection_tracks (owner_id, collection_id, track_id)',
    );
  }

  /// A long-lived journal must drain pending work without rescanning months
  /// of confirmed facts on each playback edge. The primary key still owns
  /// event identity; these indexes serve state and chronological queries only.
  Future<void> _createListeningJournalIndexes() async {
    await customStatement(
      'CREATE INDEX IF NOT EXISTS platform_listening_pending '
      'ON platform_listening_outboxes (owner_id, kind, state, created_at)',
    );
    await customStatement(
      'CREATE INDEX IF NOT EXISTS platform_listening_timeline '
      'ON platform_listening_outboxes (owner_id, created_at)',
    );
  }

  /// SQL does ordering/filtering before LIMIT: a visible window never needs to
  /// decode every saved track. JSON keys are fixed and search terms are bound
  /// variables, including quotes, percent signs and non-ASCII song names.
  String _favoriteWhere(String query) {
    final count = query
        .trim()
        .split(RegExp(r'\s+'))
        .where((s) => s.isNotEmpty)
        .length;
    return 'owner_id = ? AND deleted_at IS NULL${List.filled(count, " AND instr(lower(CASE WHEN json_valid(track_snapshot) THEN coalesce(json_extract(track_snapshot, '\$.title'),'') || ' ' || coalesce(json_extract(track_snapshot, '\$.artist'),'') || ' ' || coalesce(json_extract(track_snapshot, '\$.album'),'') ELSE '' END), ?) > 0").join()}';
  }

  List<Variable> _favoriteVariables(String ownerId, String query) => [
    Variable(ownerId),
    for (final word in query.trim().toLowerCase().split(RegExp(r'\s+')))
      if (word.isNotEmpty) Variable(word),
  ];

  Stream<List<FavoriteTrack>> watchFavoriteSlice(
    String ownerId, {
    int offset = 0,
    int limit = 30,
    String query = '',
  }) => customSelect(
    'SELECT * FROM favorite_tracks WHERE ${_favoriteWhere(query)} ORDER BY created_at DESC, track_id ASC LIMIT ? OFFSET ?',
    variables: [
      ..._favoriteVariables(ownerId, query),
      Variable(limit),
      Variable(offset),
    ],
    readsFrom: {favoriteTracks},
  ).watch().map((rows) => rows.map((row) => favoriteTracks.map(row.data)).toList());

  Future<List<FavoriteTrack>> favoriteSlice(
    String ownerId, {
    int offset = 0,
    int limit = 30,
    String query = '',
  }) => customSelect(
    'SELECT * FROM favorite_tracks WHERE ${_favoriteWhere(query)} ORDER BY created_at DESC, track_id ASC LIMIT ? OFFSET ?',
    variables: [
      ..._favoriteVariables(ownerId, query),
      Variable(limit),
      Variable(offset),
    ],
    readsFrom: {favoriteTracks},
  ).get().then((rows) => rows.map((row) => favoriteTracks.map(row.data)).toList());

  Future<int> favoriteCount(
    String ownerId, {
    String query = '',
  }) async => (await customSelect(
    'SELECT count(*) AS n FROM favorite_tracks WHERE ${_favoriteWhere(query)}',
    variables: _favoriteVariables(ownerId, query),
    readsFrom: {favoriteTracks},
  ).getSingle()).read<int>('n');

  Future<Set<String>> favoriteIds(String ownerId) async => {
    for (final row in await customSelect(
      'SELECT track_id FROM favorite_tracks WHERE owner_id = ? AND deleted_at IS NULL',
      variables: [Variable(ownerId)],
      readsFrom: {favoriteTracks},
    ).get())
      row.read<String>('track_id'),
  };

  Future<List<UserPlaylistTrack>> playlistTrackSlice(
    String ownerId,
    String playlistId, {
    int offset = 0,
    int limit = 30,
  }) =>
      (select(userPlaylistTracks)
            ..where(
              (row) =>
                  row.ownerId.equals(ownerId) &
                  row.playlistId.equals(playlistId),
            )
            ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)])
            ..limit(limit, offset: offset))
          .get();

  Future<int> playlistTrackCount(String ownerId, String playlistId) async {
    final count = userPlaylistTracks.trackId.count();
    final query = selectOnly(userPlaylistTracks)
      ..addColumns([count])
      ..where(
        userPlaylistTracks.ownerId.equals(ownerId) &
            userPlaylistTracks.playlistId.equals(playlistId),
      );
    return (await query.getSingle()).read(count) ?? 0;
  }

  Stream<List<FavoriteTrack>> watchFavorites(String ownerId) {
    return (select(favoriteTracks)
          ..where((row) => row.ownerId.equals(ownerId) & row.deletedAt.isNull())
          ..orderBy([(row) => OrderingTerm.desc(row.createdAt)]))
        .watch();
  }

  Future<bool> isFavorite(String ownerId, String trackId) async {
    final row =
        await (select(favoriteTracks)..where(
              (entry) =>
                  entry.ownerId.equals(ownerId) &
                  entry.trackId.equals(trackId) &
                  entry.deletedAt.isNull(),
            ))
            .getSingleOrNull();
    return row != null;
  }

  Future<void> setFavorite(
    String ownerId,
    Track track, {
    required bool favorite,
  }) async {
    final now = DateTime.now();
    await transaction(() async {
      final existing =
          await (select(favoriteTracks)..where(
                (entry) =>
                    entry.ownerId.equals(ownerId) &
                    entry.trackId.equals(track.id),
              ))
              .getSingleOrNull();
      await into(favoriteTracks).insertOnConflictUpdate(
        FavoriteTracksCompanion.insert(
          ownerId: Value(ownerId),
          trackId: track.id,
          trackSnapshot: jsonEncode(track.toJson()),
          createdAt: existing?.createdAt ?? now,
          updatedAt: now,
          deletedAt: Value(favorite ? null : now),
        ),
      );
    });
  }

  Future<bool> toggleFavorite(String ownerId, Track track) async {
    final now = DateTime.now();
    var favorite = false;
    await transaction(() async {
      final existing =
          await (select(favoriteTracks)..where(
                (entry) =>
                    entry.ownerId.equals(ownerId) &
                    entry.trackId.equals(track.id),
              ))
              .getSingleOrNull();
      favorite = existing == null || existing.deletedAt != null;
      await into(favoriteTracks).insertOnConflictUpdate(
        FavoriteTracksCompanion.insert(
          ownerId: Value(ownerId),
          trackId: track.id,
          trackSnapshot: jsonEncode(track.toJson()),
          createdAt: existing?.createdAt ?? now,
          updatedAt: now,
          deletedAt: Value(favorite ? null : now),
        ),
      );
    });
    return favorite;
  }

  Stream<List<UserPlaylist>> watchPlaylists(String ownerId) {
    return (select(userPlaylists)
          ..where((row) => row.ownerId.equals(ownerId))
          ..orderBy([(row) => OrderingTerm.desc(row.updatedAt)]))
        .watch();
  }

  Future<UserPlaylist?> getPlaylist(String ownerId, String id) {
    return (select(userPlaylists)
          ..where((row) => row.ownerId.equals(ownerId) & row.id.equals(id)))
        .getSingleOrNull();
  }

  Stream<List<UserPlaylistTrack>> watchPlaylistTracks(
    String ownerId,
    String playlistId,
  ) {
    return (select(userPlaylistTracks)
          ..where(
            (row) =>
                row.ownerId.equals(ownerId) & row.playlistId.equals(playlistId),
          )
          ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
        .watch();
  }

  Future<void> createPlaylist({
    required String ownerId,
    required String id,
    required String name,
    String description = '',
    String? coverAsset,
    String? coverCloudId,
  }) async {
    final now = DateTime.now();
    await into(userPlaylists).insert(
      UserPlaylistsCompanion.insert(
        ownerId: Value(ownerId),
        id: id,
        name: name,
        description: Value(description),
        coverAsset: Value(coverAsset),
        coverCloudId: Value(coverCloudId),
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<void> updatePlaylist({
    required String ownerId,
    required String id,
    required String name,
    required String description,
    required String? coverAsset,
    String? coverCloudId,
  }) async {
    await (update(
      userPlaylists,
    )..where((row) => row.ownerId.equals(ownerId) & row.id.equals(id))).write(
      UserPlaylistsCompanion(
        name: Value(name),
        description: Value(description),
        coverAsset: Value(coverAsset),
        coverCloudId: Value(coverCloudId),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  Future<void> deletePlaylist(String ownerId, String id) async {
    await transaction(() async {
      await (delete(userPlaylistTracks)..where(
            (row) => row.ownerId.equals(ownerId) & row.playlistId.equals(id),
          ))
          .go();
      await (delete(
        userPlaylists,
      )..where((row) => row.ownerId.equals(ownerId) & row.id.equals(id))).go();
    });
  }

  Future<void> addTrackToPlaylist(
    String ownerId,
    String playlistId,
    Track track,
  ) async {
    final maximum = userPlaylistTracks.sortOrder.max();
    final query = selectOnly(userPlaylistTracks)
      ..addColumns([maximum])
      ..where(
        userPlaylistTracks.ownerId.equals(ownerId) &
            userPlaylistTracks.playlistId.equals(playlistId),
      );
    final currentMaximum = await query
        .map((row) => row.read(maximum))
        .getSingle();
    await transaction(() async {
      await into(userPlaylistTracks).insertOnConflictUpdate(
        UserPlaylistTracksCompanion.insert(
          ownerId: Value(ownerId),
          playlistId: playlistId,
          trackId: track.id,
          trackSnapshot: jsonEncode(track.toJson()),
          sortOrder: (currentMaximum ?? -1) + 1,
          addedAt: DateTime.now(),
        ),
      );
      await (update(userPlaylists)..where(
            (row) => row.ownerId.equals(ownerId) & row.id.equals(playlistId),
          ))
          .write(UserPlaylistsCompanion(updatedAt: Value(DateTime.now())));
    });
  }

  Future<void> removeTrackFromPlaylist(
    String ownerId,
    String playlistId,
    String trackId,
  ) async {
    await (delete(userPlaylistTracks)..where(
          (row) =>
              row.ownerId.equals(ownerId) &
              row.playlistId.equals(playlistId) &
              row.trackId.equals(trackId),
        ))
        .go();
    await _normalizePlaylistOrder(ownerId, playlistId);
  }

  Future<void> reorderPlaylistTracks(
    String ownerId,
    String playlistId,
    List<String> orderedTrackIds,
  ) async {
    await transaction(() async {
      for (var index = 0; index < orderedTrackIds.length; index += 1) {
        await (update(userPlaylistTracks)..where(
              (row) =>
                  row.ownerId.equals(ownerId) &
                  row.playlistId.equals(playlistId) &
                  row.trackId.equals(orderedTrackIds[index]),
            ))
            .write(UserPlaylistTracksCompanion(sortOrder: Value(index)));
      }
      await (update(userPlaylists)..where(
            (row) => row.ownerId.equals(ownerId) & row.id.equals(playlistId),
          ))
          .write(UserPlaylistsCompanion(updatedAt: Value(DateTime.now())));
    });
  }

  Future<void> _normalizePlaylistOrder(
    String ownerId,
    String playlistId,
  ) async {
    final rows =
        await (select(userPlaylistTracks)
              ..where(
                (row) =>
                    row.ownerId.equals(ownerId) &
                    row.playlistId.equals(playlistId),
              )
              ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
            .get();
    await reorderPlaylistTracks(
      ownerId,
      playlistId,
      rows.map((row) => row.trackId).toList(),
    );
  }

  Future<int> countLegacyFavorites() async {
    final count = favoriteTracks.trackId.count();
    final query = selectOnly(favoriteTracks)
      ..addColumns([count])
      ..where(
        favoriteTracks.ownerId.equals(legacyLibraryOwnerId) &
            favoriteTracks.deletedAt.isNull(),
      );
    return await query.map((row) => row.read(count) ?? 0).getSingle();
  }

  /// Copies pre-account local-library data into [ownerId]'s namespace.
  ///
  /// The legacy rows are deliberately retained. They are a migration source,
  /// while the account copy receives its own Outbox mutations for cloud sync.
  Future<void> importLegacyLibraryTo(String ownerId) async {
    if (ownerId == legacyLibraryOwnerId) return;
    await transaction(() async {
      final now = DateTime.now();
      final favorites =
          await (select(favoriteTracks)..where(
                (row) =>
                    row.ownerId.equals(legacyLibraryOwnerId) &
                    row.deletedAt.isNull(),
              ))
              .get();
      for (final row in favorites) {
        await into(favoriteTracks).insertOnConflictUpdate(
          FavoriteTracksCompanion.insert(
            ownerId: Value(ownerId),
            trackId: row.trackId,
            trackSnapshot: row.trackSnapshot,
            createdAt: row.createdAt,
            updatedAt: now,
            deletedAt: const Value(null),
          ),
        );
      }

      final playlists = await (select(
        userPlaylists,
      )..where((row) => row.ownerId.equals(legacyLibraryOwnerId))).get();
      for (final row in playlists) {
        await into(userPlaylists).insertOnConflictUpdate(
          UserPlaylistsCompanion.insert(
            ownerId: Value(ownerId),
            id: row.id,
            name: row.name,
            description: Value(row.description),
            coverAsset: Value(row.coverAsset),
            coverCloudId: Value(row.coverCloudId),
            createdAt: row.createdAt,
            updatedAt: now,
          ),
        );
      }

      final items = await (select(
        userPlaylistTracks,
      )..where((row) => row.ownerId.equals(legacyLibraryOwnerId))).get();
      for (final row in items) {
        await into(userPlaylistTracks).insertOnConflictUpdate(
          UserPlaylistTracksCompanion.insert(
            ownerId: Value(ownerId),
            playlistId: row.playlistId,
            trackId: row.trackId,
            trackSnapshot: row.trackSnapshot,
            sortOrder: row.sortOrder,
            addedAt: row.addedAt,
          ),
        );
      }
    });
  }

  /// Returns the oldest unacknowledged Outbox entries first.
  ///
  /// Sending in insertion order preserves the user's edit intent when several
  /// different library entities are changed while the device is offline.
  Future<void> savePlaybackSession({
    required String ownerId,
    required List<Track> queue,
    List<Track> history = const [],
    List<Track> previousQueue = const [],
    List<Track> playlistCycle = const [],
    required int currentIndex,
    required Duration position,
    required String playbackMode,
  }) async {
    await into(playbackSessions).insertOnConflictUpdate(
      PlaybackSessionsCompanion.insert(
        ownerId: Value(ownerId),
        id: 1,
        queueSnapshot: await encodePlaybackSnapshot((
          queue: queue,
          history: history,
          previousQueue: previousQueue,
          playlistCycle: playlistCycle,
        )),
        currentIndex: currentIndex,
        positionMs: position.inMilliseconds,
        playbackMode: playbackMode,
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<PlaybackSession?> loadPlaybackSession(String ownerId) {
    return (select(playbackSessions)
          ..where((row) => row.ownerId.equals(ownerId) & row.id.equals(1)))
        .getSingleOrNull();
  }

  Future<void> recordPlayback(
    String ownerId,
    Track track,
    Duration listened,
  ) async {
    final now = DateTime.now();
    final dayKey = _playbackDayKey(now);
    final snapshot = jsonEncode(track.toJson());
    await transaction(() async {
      final existing =
          await (select(playbackHistories)..where(
                (row) =>
                    row.ownerId.equals(ownerId) & row.trackId.equals(track.id),
              ))
              .getSingleOrNull();
      await into(playbackHistories).insertOnConflictUpdate(
        PlaybackHistoriesCompanion.insert(
          ownerId: Value(ownerId),
          trackId: track.id,
          trackSnapshot: snapshot,
          playCount: Value((existing?.playCount ?? 0) + 1),
          totalPlayedMs: Value(
            (existing?.totalPlayedMs ?? 0) + listened.inMilliseconds,
          ),
          lastPlayedAt: now,
        ),
      );

      final daily =
          await (select(playbackDailyHistories)..where(
                (row) =>
                    row.ownerId.equals(ownerId) &
                    row.dayKey.equals(dayKey) &
                    row.trackId.equals(track.id),
              ))
              .getSingleOrNull();
      await into(playbackDailyHistories).insertOnConflictUpdate(
        PlaybackDailyHistoriesCompanion.insert(
          ownerId: Value(ownerId),
          dayKey: dayKey,
          trackId: track.id,
          trackSnapshot: snapshot,
          playCount: Value((daily?.playCount ?? 0) + 1),
          totalPlayedMs: Value(
            (daily?.totalPlayedMs ?? 0) + listened.inMilliseconds,
          ),
          lastPlayedAt: now,
        ),
      );
    });
  }

  Future<void> addPlaybackDuration(
    String ownerId,
    String trackId,
    Duration listened,
  ) async {
    if (listened <= Duration.zero) return;
    final now = DateTime.now();
    final dayKey = _playbackDayKey(now);
    await transaction(() async {
      final existing =
          await (select(playbackHistories)..where(
                (row) =>
                    row.ownerId.equals(ownerId) & row.trackId.equals(trackId),
              ))
              .getSingleOrNull();
      if (existing == null) return;
      await (update(playbackHistories)..where(
            (row) => row.ownerId.equals(ownerId) & row.trackId.equals(trackId),
          ))
          .write(
            PlaybackHistoriesCompanion(
              totalPlayedMs: Value(
                existing.totalPlayedMs + listened.inMilliseconds,
              ),
              lastPlayedAt: Value(now),
            ),
          );

      final daily =
          await (select(playbackDailyHistories)..where(
                (row) =>
                    row.ownerId.equals(ownerId) &
                    row.dayKey.equals(dayKey) &
                    row.trackId.equals(trackId),
              ))
              .getSingleOrNull();
      if (daily == null) {
        await into(playbackDailyHistories).insert(
          PlaybackDailyHistoriesCompanion.insert(
            ownerId: Value(ownerId),
            dayKey: dayKey,
            trackId: trackId,
            trackSnapshot: existing.trackSnapshot,
            playCount: const Value(1),
            totalPlayedMs: Value(listened.inMilliseconds),
            lastPlayedAt: now,
          ),
        );
      } else {
        await (update(playbackDailyHistories)..where(
              (row) =>
                  row.ownerId.equals(ownerId) &
                  row.dayKey.equals(dayKey) &
                  row.trackId.equals(trackId),
            ))
            .write(
              PlaybackDailyHistoriesCompanion(
                totalPlayedMs: Value(
                  daily.totalPlayedMs + listened.inMilliseconds,
                ),
                lastPlayedAt: Value(now),
              ),
            );
      }
    });
  }

  /// Records a natural end-of-track event. Loading, pausing, seeking, or
  /// manually skipping a track must never call this method.
  Future<void> recordCompletedPlayback(String ownerId, Track track) async {
    final now = DateTime.now();
    final snapshot = jsonEncode(track.toJson());
    await transaction(() async {
      final existing =
          await (select(playbackHistories)..where(
                (row) =>
                    row.ownerId.equals(ownerId) & row.trackId.equals(track.id),
              ))
              .getSingleOrNull();
      await into(playbackHistories).insertOnConflictUpdate(
        PlaybackHistoriesCompanion.insert(
          ownerId: Value(ownerId),
          trackId: track.id,
          trackSnapshot: snapshot,
          playCount: Value(existing?.playCount ?? 1),
          completedPlayCount: Value((existing?.completedPlayCount ?? 0) + 1),
          totalPlayedMs: Value(existing?.totalPlayedMs ?? 0),
          lastPlayedAt: now,
        ),
      );
    });
  }

  Stream<List<PlaybackHistory>> watchPlaybackHistory(String ownerId) {
    return (select(playbackHistories)
          ..where((row) => row.ownerId.equals(ownerId))
          ..orderBy([(row) => OrderingTerm.desc(row.lastPlayedAt)]))
        .watch();
  }

  SimpleSelectStatement<$PlaybackHistoriesTable, PlaybackHistory>
  _historyPageQuery(
    String ownerId, {
    bool ranking = false,
    int offset = 0,
    int limit = 30,
  }) => select(playbackHistories)
    ..where((row) => row.ownerId.equals(ownerId))
    ..orderBy([
      if (ranking) (row) => OrderingTerm.desc(row.completedPlayCount),
      (row) => OrderingTerm.desc(row.lastPlayedAt),
      (row) => OrderingTerm.asc(row.trackId),
    ])
    ..limit(limit, offset: offset);

  Future<List<PlaybackHistory>> playbackHistoryPage(
    String ownerId, {
    bool ranking = false,
    int offset = 0,
    int limit = 30,
  }) => _historyPageQuery(
    ownerId,
    ranking: ranking,
    offset: offset,
    limit: limit,
  ).get();
  Stream<List<PlaybackHistory>> watchPlaybackHistoryPreview(
    String ownerId, {
    bool ranking = false,
  }) => _historyPageQuery(ownerId, ranking: ranking).watch();
  Future<int> playbackHistoryCount(String ownerId) async => (await customSelect(
    'SELECT count(*) AS total FROM playback_histories WHERE owner_id = ?',
    variables: [Variable<String>(ownerId)],
    readsFrom: {playbackHistories},
  ).getSingle()).read<int>('total');

  Stream<List<PlaybackHistory>> watchListeningRanking(String ownerId) {
    return (select(playbackHistories)
          ..where((row) => row.ownerId.equals(ownerId))
          ..orderBy([
            (row) => OrderingTerm.desc(row.completedPlayCount),
            (row) => OrderingTerm.desc(row.lastPlayedAt),
          ]))
        .watch();
  }

  /// Replay reads durable daily facts for one owner. Aggregation stays outside
  /// the database so calendar selection does not create a second history store.
  Stream<List<PlaybackDailyHistory>> watchPlaybackDays(String ownerId) =>
      (select(playbackDailyHistories)
            ..where((row) => row.ownerId.equals(ownerId))
            ..orderBy([(row) => OrderingTerm.desc(row.dayKey)]))
          .watch();

  Stream<List<PlaybackDailyHistory>> watchPlaybackHistoryForDay(
    String ownerId,
    DateTime day,
  ) {
    final dayKey = _playbackDayKey(day);
    return (select(playbackDailyHistories)
          ..where(
            (row) => row.ownerId.equals(ownerId) & row.dayKey.equals(dayKey),
          )
          ..orderBy([(row) => OrderingTerm.desc(row.lastPlayedAt)]))
        .watch();
  }
}

String _playbackDayKey(DateTime value) {
  final local = value.toLocal();
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}
