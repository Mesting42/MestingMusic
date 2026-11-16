import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
// Existing transitive SQLite runtime is selected only for host DB verification.
// ignore: depend_on_referenced_packages
import 'package:sqlite3/open.dart';
import 'package:mesting_music/core/cache/collection_snapshot_store.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/features/library/data/favorite_track_window.dart';
import 'package:mesting_music/features/library/data/library_repository.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/models/track_page.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_playlist_paging.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_search_catalog.dart';
import 'package:mesting_music/core/performance/scroll_prefetch_policy.dart';

Track song(int id, {TrackSource source = TrackSource.netease}) => Track(
  id: '${source.name}_$id',
  title: '歌曲 $id',
  artist: '歌手',
  album: '专辑',
  duration: const Duration(minutes: 3),
  audioAsset: 'mesting-platform://${source.name}/$id',
  coverAsset: '',
  lyricsAsset: '',
  source: source,
  platformSongId: '$id',
);

class Catalogue extends LibraryRepository {
  Catalogue(super.database, this.tracks, {super.ownerId = 'netease:7'});
  List<Track> tracks;
  final changes = StreamController<void>.broadcast();
  final reads = <(int, int)>[];
  Completer<void>? continuation;
  bool offline = false;
  @override
  Stream<TrackPage> watchFavoritePreview() async* {
    yield await favoritePage();
    yield* changes.stream.asyncMap((_) => favoritePage());
  }

  @override
  Future<TrackPage> favoritePage({
    int offset = 0,
    int limit = 30,
    String query = '',
  }) async {
    reads.add((offset, limit));
    if (offline) throw StateError('offline fixture');
    if (offset > 0) await continuation?.future;
    final end = (offset + limit).clamp(offset, tracks.length);
    return TrackPage(
      tracks.sublist(offset, end),
      offset: offset,
      nextOffset: end,
      total: tracks.length,
      hasMore: end < tracks.length,
    );
  }
}

Future<void> until(bool Function() condition) async {
  final timer = Stopwatch()..start();
  while (!condition()) {
    if (timer.elapsed > const Duration(seconds: 20)) {
      fail('condition timed out');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    const dll = String.fromEnvironment('SQLITE3_TEST_DLL');
    if (Platform.isWindows && dll.isNotEmpty) {
      open.overrideFor(OperatingSystem.windows, () => DynamicLibrary.open(dll));
    }
  });
  late AppDatabase database;
  setUp(() => database = AppDatabase(NativeDatabase.memory()));
  tearDown(() => database.close());

  test(
    'prefetch adapts to fast motion and latency with a bounded working range',
    () {
      final policy = ScrollPrefetchPolicy();
      final idle = policy.distance(800);
      policy.observe(0, Duration.zero);
      policy.observe(1000, const Duration(milliseconds: 100));
      policy.completed(const Duration(seconds: 2));
      expect(policy.distance(800), greaterThan(idle));
      expect(policy.distance(800), lessThanOrEqualTo(4800));
      policy.observe(1000, const Duration(seconds: 3));
      expect(policy.distance(800), idle);
    },
  );

  test(
    'Soda production cursor controller prepares all pages and restores offline',
    () async {
      final abort = Completer<void>();
      final store = CollectionSnapshotStore(database, 'qishui:7');
      final calls = <String>[];
      final pager = QishuiPlaylistPaging(
        prepareAll: true,
        current: () => true,
        pageAbort: abort.future,
        snapshots: store,
        collectionId: 'favorites',
        request: (cursor, _) async {
          calls.add(cursor);
          return QishuiCatalogPage(
            cursor: cursor,
            items: [song(cursor.isEmpty ? 1 : 2, source: TrackSource.qishui)],
            hasMore: cursor.isEmpty,
            nextCursor: cursor.isEmpty ? 'tail' : null,
          );
        },
      );
      await pager.reload();
      await pager.persistence;
      expect(pager.complete, true);
      expect(calls, ['', 'tail']);
      expect((await pager.preparedTracks()).length, 2);
      pager.dispose();
      final offline = QishuiPlaylistPaging(
        prepareAll: true,
        current: () => true,
        pageAbort: abort.future,
        snapshots: store,
        collectionId: 'favorites',
        request: (_, _) async => throw StateError('offline'),
      );
      await offline.reload();
      expect(offline.complete, true);
      expect(offline.items.length, 2);
      expect(offline.error, isNotNull);
      offline.dispose();
    },
  );

  for (final size in [100, 1000, 10000]) {
    test(
      '$size songs prepare without any scroll and publish a complete durable directory',
      () async {
        final repo = Catalogue(database, List.generate(size, song));
        final window = FavoriteTrackWindow(repo, prepareAll: true);
        addTearDown(window.dispose);
        addTearDown(repo.changes.close);
        await until(() => !window.hasMore && window.items.length == size);
        await window.preparation;
        final requests = repo.reads.length;
        await window.loadMore();
        expect((await window.complete()).length, size);
        expect(
          repo.reads.length,
          requests,
          reason: 'scroll/play-all cannot reload a complete collection',
        );
        final saved = await repo.collectionSnapshots.read('favorites');
        expect(saved!.tracks.map((t) => t.id), window.items.map((t) => t.id));
        final search = await window.search('歌曲 ${size - 1}');
        expect(search.items.single.id, 'netease_${size - 1}');
      },
    );
  }

  for (final source in [
    TrackSource.netease,
    TrackSource.kugou,
    TrackSource.qishui,
  ]) {
    test(
      '$source first screen is available before continuation; all modes use the same preparation',
      () async {
        final repo = Catalogue(
          database,
          List.generate(420, (i) => song(i, source: source)),
          ownerId: '${source.name}:7',
        )..continuation = Completer<void>();
        final window = FavoriteTrackWindow(repo, prepareAll: true);
        addTearDown(window.dispose);
        addTearDown(repo.changes.close);
        await until(() => window.items.length == 30 && repo.reads.length == 2);
        final joined = window.complete();
        repo.continuation!.complete();
        expect((await joined).length, 420);
        expect(window.hasMore, false);
        expect(repo.reads.map((r) => r.$1), [0, 30, 230]);
      },
    );
  }

  test(
    'offline restart reads the complete snapshot; another account never sees it',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'mesting-collection224-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/library.sqlite');
      var db = AppDatabase(NativeDatabase(file));
      final store = CollectionSnapshotStore(db, 'netease:7');
      await store.replace(
        'favorites',
        List.generate(1000, song),
        1000,
        isCurrent: () => true,
      );
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      final repo = Catalogue(db, [])..offline = true;
      final window = FavoriteTrackWindow(repo, prepareAll: true);
      await until(() => window.items.length == 1000 && window.error != null);
      expect(window.hasMore, false);
      expect(
        await CollectionSnapshotStore(db, 'netease:8').read('favorites'),
        isNull,
      );
      window.dispose();
      await repo.changes.close();
      await db.close();
    },
  );

  test(
    'failed refresh preserves complete rows; a successful refresh atomically applies order and deletion',
    () async {
      final repo = Catalogue(database, List.generate(100, song));
      final window = FavoriteTrackWindow(repo, prepareAll: true);
      addTearDown(window.dispose);
      addTearDown(repo.changes.close);
      await until(() => window.items.length == 100 && !window.hasMore);
      repo.offline = true;
      repo.changes.add(null);
      await until(() => window.error != null);
      expect(window.items.length, 100);
      repo.offline = false;
      repo.tracks = [song(99), song(4), song(1)];
      repo.changes.add(null);
      await until(() => window.items.length == 3);
      await window.preparation;
      expect(window.items.map((t) => t.id), [
        'netease_99',
        'netease_4',
        'netease_1',
      ]);
      expect(
        (await repo.collectionSnapshots.read(
          'favorites',
        ))!.tracks.map((t) => t.id),
        ['netease_99', 'netease_4', 'netease_1'],
      );
    },
  );

  test(
    'retired controller cannot overwrite a complete snapshot with late continuation',
    () async {
      final repo = Catalogue(database, List.generate(1000, song))
        ..continuation = Completer<void>();
      await repo.collectionSnapshots.replace(
        'favorites',
        [song(42)],
        1,
        isCurrent: () => true,
      );
      final window = FavoriteTrackWindow(repo, prepareAll: true);
      await until(() => repo.reads.length == 2);
      window.dispose();
      repo.continuation!.complete();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(
        (await repo.collectionSnapshots.read('favorites'))!.tracks.single.id,
        'netease_42',
      );
      await repo.changes.close();
    },
  );

  test(
    'version 7 upgrade preserves local favorites and adds separate mirror tables',
    () async {
      final folder = await Directory.systemTemp.createTemp(
        'mesting-migration224-',
      );
      addTearDown(() => folder.delete(recursive: true));
      final file = File('${folder.path}/library.sqlite');
      var db = AppDatabase(NativeDatabase(file));
      await db.setFavorite('local-owner', song(1), favorite: true);
      await db.customStatement('DROP TABLE content_collection_tracks');
      await db.customStatement('DROP TABLE content_collections');
      await db.customStatement('PRAGMA user_version = 7');
      await db.close();
      db = AppDatabase(NativeDatabase(file));
      expect(await db.isFavorite('local-owner', 'netease_1'), true);
      final store = CollectionSnapshotStore(db, 'netease:7');
      await store.replace('favorites', [song(2)], 1, isCurrent: () => true);
      expect((await store.read('favorites'))!.tracks.single.id, 'netease_2');
      expect(await db.isFavorite('local-owner', 'netease_2'), false);
      await db.close();
    },
  );
}
