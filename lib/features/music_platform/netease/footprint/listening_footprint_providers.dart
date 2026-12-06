import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../listening_sync/listening_sync_providers.dart';
import '../../music_platform_providers.dart';
import '../../platform_backend_providers.dart';
import '../netease_providers.dart';
import '../diagnostics/netease_footprint_observations.dart';
import 'official_footprint_providers.dart';
import 'official_footprint_repository.dart';
import 'listening_footprint_models.dart';
import 'listening_footprint_reader.dart';

final officialFootprintDetailSourceProvider =
    Provider<OfficialFootprintDetailSource>(
      (ref) => OfficialFootprintRepository(
        ref.watch(neteaseApiProvider),
        now: ref.watch(officialFootprintClockProvider),
      ),
    );

/// No request starts just by creating this provider. It retains only this
/// account session's successful reports; owner/token changes dispose the cache
/// and late responses cannot enter the next account's page.
final listeningFootprintReaderProvider = Provider<ListeningFootprintReader?>((
  ref,
) {
  final account = ref.watch(platformAccountProvider).value;
  if (!ref.watch(usesNeteaseProvider) || account == null) return null;
  final owner = account.ownerId, token = account.token;
  bool current() =>
      ref.mounted &&
      ref.read(usesNeteaseProvider) &&
      ref.read(platformAccountProvider).value?.ownerId == owner &&
      ref.read(platformAccountProvider).value?.token == token;
  final reader = ListeningFootprintReader(
    ref.watch(officialFootprintDetailSourceProvider),
    now: ref.watch(officialFootprintClockProvider),
    current: current,
    onOfficialReport: (period, report, readAt) async {
      if (!current()) return;
      await recordNeteaseFootprintObservation(
        store: ref.read(platformListeningSyncStoreProvider),
        owner: owner,
        selected: period,
        report: report,
        readAt: readAt,
        current: current,
      );
    },
  );
  ref.onDispose(reader.dispose);
  return reader;
});
