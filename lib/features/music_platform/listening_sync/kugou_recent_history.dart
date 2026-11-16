import '../data/music_platform_api.dart';
import '../domain/platform_session.dart';
import 'kugou_history_codec.dart';
import 'listening_sync_models.dart';

/// Recent history belongs to the original playback login, independently of
/// grade/BI authorization. This retains the 1.1.15 adapter and its plat=3 wire
/// contract; saving a supplemental main-app token must not switch this lane.
///
/// Each call is a single transaction. The journal owns dispatch/read-back and
/// never retries an uncertain write through a different credential or route.
class KugouRecentHistoryRepository {
  const KugouRecentHistoryRepository(this.api);

  final MusicPlatformApi api;

  Future<List<OfficialHistoryFact>> read(PlatformSession identity) async =>
      parseKugouHistory(
        await api.get('/user/history', expectedSession: identity),
      );

  Future<bool> upload(
    PlatformSession identity,
    String recordingId,
    int time,
    int count,
  ) async => kugouBusinessAccepted(
    await api.post(
      '/playhistory/upload',
      expectedSession: identity,
      query: {'mxid': recordingId, 'time': '$time', 'pc': '$count'},
    ),
  );
}
