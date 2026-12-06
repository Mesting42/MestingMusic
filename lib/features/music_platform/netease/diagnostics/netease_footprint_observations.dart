import '../../listening_sync/listening_sync_models.dart';
import '../../listening_sync/listening_sync_store.dart';
import '../footprint/listening_footprint_models.dart';
import '../footprint/official_footprint.dart';

const neteaseFootprintObservationKind = 'netease-footprint-observation';
const neteaseFootprintObservationSources = {
  'weekRealtime',
  'weekPublished',
  'weekFromMonth',
  'monthRealtime',
  'monthPublished',
};

/// Store the first and latest values actually returned for each of the last
/// three calendar days. Reads made before/after midnight remain comparable.
/// Missing daily buckets are kept as null, including in a zero-total period.
Future<void> recordNeteaseFootprintObservation({
  required ListeningSyncStore store,
  required String owner,
  required FootprintPeriod selected,
  required OfficialListeningReport report,
  required DateTime readAt,
  required bool Function() current,
}) async {
  if (!current() || selected.scale == FootprintScale.year) return;
  final source = report.fromMonthlyDays
      ? 'weekFromMonth'
      : '${selected.type}${report.isRealtime ? 'Realtime' : 'Published'}';
  final observedDay = footprintDay(readAt);
  final earliestDay = footprintDay(readAt.subtract(const Duration(days: 2)));

  await store.database.transaction(() async {
    for (final day in selected.dayKeys) {
      if (!current()) return;
      if (day.compareTo(earliestDay) < 0 || day.compareTo(observedDay) > 0) {
        continue;
      }
      final key = '$neteaseFootprintObservationKind:$source:$day:$observedDay';
      final previous = await store.entry(owner, key);
      if (!current()) return;
      final seconds = report.days[day]?.songSeconds;
      final payload = {
        'day': day,
        'observedDay': observedDay,
        'source': source,
        'firstSongSeconds': previous == null
            ? seconds
            : previous.payload['firstSongSeconds'],
        'lastSongSeconds': seconds,
        'reads': (previous?.number('reads') ?? 0) + 1,
      };
      if (previous == null) {
        await store.put(
          owner: owner,
          id: key,
          kind: neteaseFootprintObservationKind,
          payload: payload,
          now: readAt,
          state: ListeningSyncState.verified,
        );
      } else {
        await store.change(previous, previous.state, readAt, payload: payload);
      }
    }
  });
}
