import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/data/music_platform_api.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/listening_sync/kugou_history_cloud.dart';
import '../music_platform/listening_sync/kugou_history_recording.dart';
import '../music_platform/listening_sync/kugou_recent_history.dart';
import '../music_platform/listening_sync/listening_sync_models.dart';
import '../music_platform/music_platform_providers.dart';

final kugouQueueHistoryCloudProvider = Provider.autoDispose<KugouHistoryCloud>((
  ref,
) {
  final official = ref.watch(kugouSocialRepositoryProvider).api.official;
  return KugouHistoryCloud(
    client: official.client,
    device: official.device,
    currentIdentity: official.currentIdentity,
    clock: official.clock,
  );
});

/// Queue widgets consume facts and catalogue tracks. Transport selection and
/// account ownership live here, outside either player's presentation.
final kugouQueueSongHistoryProvider =
    FutureProvider.autoDispose<List<OfficialHistoryFact>>((ref) async {
      final owner = ref.watch(platformAccountProvider).value;
      if (owner == null || owner.platform != MusicPlatform.kugou) {
        return const [];
      }
      final api = ref.watch(musicPlatformApiProvider);
      final List<OfficialHistoryFact> history;
      if (owner.kugouStandardToken.isNotEmpty) {
        history = await ref
            .watch(kugouQueueHistoryCloudProvider)
            .history(owner);
      } else {
        history = await KugouRecentHistoryRepository(api).read(owner);
      }
      final seen = <String>{};
      return history.where((item) => seen.add(item.recordingId)).toList();
    });

final kugouHistoryRecordingProvider =
    Provider.autoDispose<KugouHistoryRecordingRepository>((ref) {
      final owner = ref.watch(platformAccountProvider).value;
      final api = ref.watch(musicPlatformApiProvider);
      var active = true;
      ref.onDispose(() => active = false);
      void check() {
        if (!active ||
            owner?.platform != MusicPlatform.kugou ||
            !identical(ref.read(platformAccountProvider).value, owner)) {
          throw const MusicPlatformException('账号已变化，请重新打开足迹');
        }
      }

      return KugouHistoryRecordingRepository((path, query) async {
        check();
        final response = await api.get(
          path,
          query: query,
          expectedSession: owner,
        );
        check();
        return response;
      });
    });
