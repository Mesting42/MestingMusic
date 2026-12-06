import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/music_http_client.dart';
import '../../shared/models/track.dart';
import 'data/music_platform_api.dart';
import 'data/embedded_kugou_music_source.dart';
import 'data/platform_search_repository.dart';
import 'domain/platform_session.dart';
import 'guest_platform.dart';
import 'music_platform_providers.dart';
import 'netease/netease_api.dart';
import 'netease/netease_music_repository.dart';
import 'qishui/qishui_api.dart';
import 'qishui/qishui_repository.dart';
import 'qishui/qishui_providers.dart';
import 'qishui/qishui_search_catalog.dart';

// These clients have their own lifetime and never load a retained login,
// account signing helper, or account playback options.
final guestKugouSourceProvider = Provider((ref) {
  final client = MusicHttpClient();
  ref.onDispose(client.close);
  final api = MusicPlatformApi(
    server: ref.watch(musicServerProvider),
    client: client,
    sessionCurrent: () =>
        ref.mounted &&
        ref.read(activeGuestPlatformProvider) == MusicPlatform.kugou,
  );
  return EmbeddedKugouMusicSource(client, api);
});

final guestNeteaseRepositoryProvider = Provider((ref) {
  final client = MusicHttpClient();
  ref.onDispose(client.close);
  return NeteaseMusicRepository(NeteaseApi(client));
});

final guestQishuiRepositoryProvider = Provider((ref) {
  final client = MusicHttpClient();
  final api = QishuiApi(client, trackPlaybackOwner: false);
  ref.onDispose(() {
    api.dispose();
    client.close();
  });
  return QishuiRepository(
    api,
    guest: true,
    mediaClient: ref.watch(qishuiWindowsMediaClientProvider),
  );
});

class GuestCollection {
  const GuestCollection(this.title, this.load);

  final String title;
  final Future<List<Track>> Function() load;
}

class GuestSearchSlice {
  const GuestSearchSlice(this.tracks, this.next);

  final List<Track> tracks;
  final String? next;
}

typedef GuestSearch =
    Future<GuestSearchSlice> Function(
      String query,
      String cursor,
      String searchId,
      Future<void> abort,
    );

final guestSearchProvider = Provider.autoDispose<GuestSearch>((ref) {
  final platform = ref.watch(activeGuestPlatformProvider);
  if (platform == MusicPlatform.qishui) {
    final music = ref.watch(guestQishuiRepositoryProvider);
    final catalog = QishuiSearchCatalog(request: music.call);
    return (query, cursor, searchId, abort) async {
      final page = await catalog.searchTracks(
        query,
        cursor: cursor,
        searchId: searchId,
        abortTrigger: abort,
      );
      return GuestSearchSlice(
        page.items,
        page.hasMore ? page.nextCursor : null,
      );
    };
  }
  final Future<PlatformSearchPage> Function(
    String query,
    int page,
    Future<void> abort,
  )
  search;
  if (platform == MusicPlatform.netease) {
    final music = ref.watch(guestNeteaseRepositoryProvider);
    search = (query, page, abort) =>
        music.search(query, page: page, abort: abort);
  } else if (platform == MusicPlatform.kugou) {
    final repository = PlatformSearchRepository(
      ref.watch(guestKugouSourceProvider).api,
    );
    search = (query, page, abort) =>
        repository.search(query, page: page, abortTrigger: abort);
  } else {
    throw const MusicPlatformException('游客平台已变化，请重新打开搜索');
  }
  return (query, cursor, searchId, abort) async {
    final index = int.parse(cursor) + 1;
    final page = await search(query, index, abort);
    return GuestSearchSlice(page.tracks, page.hasMore ? '$index' : null);
  };
});
