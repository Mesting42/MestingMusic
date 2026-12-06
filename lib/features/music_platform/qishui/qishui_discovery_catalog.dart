import '../../../shared/models/track.dart';
import 'qishui_models.dart';
import 'qishui_repository.dart';

class QishuiChart {
  const QishuiChart(this.id, this.title, this.tracks);

  final String id;
  final String title;
  final List<Track> tracks;

  /// The PC discovery response contains actual chart groups and ranked tracks.
  /// A keyword from the hot search page is never treated as a ranked track.
  static List<QishuiChart> parse(Map<String, dynamic> response) {
    final data = sodaMap(response['data']);
    final groups = <String, QishuiChart>{};
    for (final block in sodaRows((data.isEmpty ? response : data)['blocks'])) {
      if (block['type'] != 'discover_top_song_list') continue;
      for (final group in sodaRows(block['inner_block'])) {
        final id = '${group['inner_block_id'] ?? ''}'.trim();
        final title = '${group['title'] ?? ''}'.trim();
        final tracks = sodaTracks([
          for (final resource in sodaRows(group['resources']))
            sodaMap(sodaMap(resource['entity'])['ranked_track'])['track'],
        ]);
        if (id.isNotEmpty && title.isNotEmpty && tracks.isNotEmpty) {
          groups[id] = QishuiChart(id, title, tracks);
        }
      }
    }
    return List.unmodifiable(groups.values);
  }
}

class QishuiPlaylistCategory {
  const QishuiPlaylistCategory(this.id, this.title);

  final int id;
  final String title;
}

class QishuiPlaylistSquare {
  const QishuiPlaylistSquare(this.categories, this.playlists);

  final List<QishuiPlaylistCategory> categories;
  final List<QishuiPlaylist> playlists;

  static QishuiPlaylistSquare parse(Map<String, dynamic> response) {
    final nested = sodaMap(response['data']);
    final data = nested.isEmpty ? response : nested;
    final categories = <int, QishuiPlaylistCategory>{};
    for (final row in sodaRows(data['categories'])) {
      final id = int.tryParse('${row['id'] ?? ''}');
      final title = '${row['name'] ?? row['title'] ?? ''}'.trim();
      if (id != null && id > 0 && title.isNotEmpty) {
        categories[id] = QishuiPlaylistCategory(id, title);
      }
    }
    // The entity is explicitly a playlist in this response. Marking it here
    // also accepts cards that omit the optional track count.
    final playlists = QishuiPlaylist.parse([
      for (final item in sodaRows(data['items']))
        {...sodaMap(sodaMap(item['entity'])['playlist']), 'type': 'playlist'},
    ]).where((playlist) => playlist.isPrivate != true);
    return QishuiPlaylistSquare(
      List.unmodifiable(categories.values),
      List.unmodifiable(playlists),
    );
  }
}

/// Uses the existing account-scoped, cancellable Soda transport. Only display
/// models leave this adapter, since the response may also contain media grants.
class QishuiDiscoveryCatalog {
  const QishuiDiscoveryCatalog(this.music);

  final QishuiRepository music;

  Future<List<QishuiChart>> charts(Future<void> abort) async =>
      QishuiChart.parse(
        await music.call('/luna/discover', abortTrigger: abort),
      );

  Future<QishuiPlaylistSquare> playlistSquare(
    int category,
    Future<void> abort,
  ) async => QishuiPlaylistSquare.parse(
    await music.call(
      '/luna/feed/playlist-square',
      body: {
        'category_id': category,
        if (category == 0) 'includes': ['playlist_square_include_category'],
      },
      abortTrigger: abort,
    ),
  );

  Future<List<QishuiFeedMode>> scenes(Future<void> abort) async {
    final response = await music.call('/luna/feed/mode', abortTrigger: abort);
    final data = sodaMap(response['data']);
    return List.unmodifiable(
      QishuiFeedMode.parse(
        data.isEmpty ? response : data,
      ).where((mode) => mode.preference.containsKey('scene_mode_id')),
    );
  }
}
