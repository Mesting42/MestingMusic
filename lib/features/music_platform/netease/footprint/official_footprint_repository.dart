import '../netease_api.dart';
import 'official_footprint.dart';
import 'listening_footprint_models.dart';

/// These POST routes read reports, not playback-write APIs. Keep payloads to
/// the official page's type/endTime fields; no local minutes are uploaded.
class OfficialFootprintRepository
    implements OfficialFootprintSource, OfficialFootprintDetailSource {
  OfficialFootprintRepository(this.api, {DateTime Function()? now})
    : credential = api.session?.credentialId,
      _now = now ?? DateTime.now;
  final NeteaseApi api;
  final String? credential;
  final DateTime Function() _now;
  static const _root = '/api/content/activity/listen/data';

  Future<OfficialListenPeriod> _current(String type) async =>
      OfficialListenPeriod.parse(
        await api.request('$_root/realtime/report', {
          'type': type,
        }, expectedCredential: credential),
      );
  @override
  Future<OfficialListenPeriod> currentWeek() => _current('week');
  @override
  Future<OfficialListenPeriod> currentMonth() => _current('month');
  @override
  Future<int> totalSeconds() async {
    final data = footprintData(
      await api.request(
        '$_root/total',
        const {},
        expectedCredential: credential,
      ),
    );
    final value = data['totalDuration'];
    // Reuse the seconds DTO validation without adding widget hour/minute fields.
    final n = value is num ? value : num.tryParse('$value');
    if (n == null ||
        !n.isFinite ||
        n < 0 ||
        n > 1000000000000 ||
        n != n.round()) {
      throw const FormatException('官方总时长暂不可用');
    }
    return n.toInt();
  }

  @override
  Future<OfficialListenPeriod> history(String month) async =>
      OfficialListenPeriod.parse(
        await api.request('$_root/report', {
          'type': 'month',
          'endTime': footprintHistoryEnd(month),
        }, expectedCredential: credential),
      ).forMonth(month);

  /// Source: public listen-home modules 6882/82796/87869. History uses the
  /// selected period's end minus one hour; a fallback response is rejected by
  /// its actual calendar interval, even when the response code is 200.
  @override
  Future<OfficialListeningReport> report(
    FootprintPeriod selection, {
    required bool current,
  }) async {
    OfficialListeningReport? direct;
    try {
      direct = await _directReport(selection, current: current);
      if (selection.scale != FootprintScale.week || direct.period.seconds > 0) {
        return direct;
      }
    } on FootprintPeriodUnavailable {
      if (selection.scale != FootprintScale.week) rethrow;
    }
    try {
      final monthly = await _weekFromMonthlyDays(selection);
      // A populated official week is authoritative. Only an absent/zero week
      // is reconciled with independently returned, complete monthly day rows.
      if (monthly.period.seconds > 0 || direct == null) return monthly;
    } on Object {
      // Failed supplementary reads cannot discard a valid explicit weekly
      // zero. When neither source is complete, keep absence as absence.
    }
    if (direct != null) return direct;
    throw const FootprintPeriodUnavailable();
  }

  /// Recover only a fully covered selected week from at most two official
  /// monthly reports. Missing days, wrong intervals and undated placeholders
  /// cannot be silently added as zero or relabeled into another week.
  Future<OfficialListeningReport> _weekFromMonthlyDays(
    FootprintPeriod selected,
  ) async {
    final today = footprintDay(_now());
    final wanted = selected.dayKeys
        .where((day) => day.compareTo(today) <= 0)
        .toList();
    final days = <String, OfficialFootprintDay>{};
    var provisional = false;
    for (final month in wanted.map((day) => day.substring(0, 7)).toSet()) {
      final live = month == footprintMonth(_now());
      provisional |= live;
      final report = (live ? await currentMonth() : await history(month))
          .forMonth(month);
      if (!report.hasDistribution) throw const FootprintPeriodUnavailable();
      // Some official months omit zero-day rows. They are known zero only
      // when all returned durations and positive-day counts reconcile exactly
      // with that month's explicit aggregate, so no listening is unaccounted.
      final dailyTotal = report.dayDetails.values.fold<int>(
        0,
        (sum, day) => sum + day.seconds,
      );
      final positiveDays = report.dayDetails.values
          .where((day) => day.seconds > 0)
          .length;
      final completeBreakdown =
          dailyTotal == report.seconds && report.listenDays == positiveDays;
      for (final day in wanted.where((day) => day.startsWith(month))) {
        if (day.compareTo(footprintDay(report.end)) > 0) {
          throw const FootprintPeriodUnavailable();
        }
        final item = report.dayDetails[day];
        if (item != null) {
          days[day] = item;
        } else if (completeBreakdown) {
          days[day] = OfficialFootprintDay(
            day: day,
            songSeconds: 0,
            podcastSeconds: 0,
            audiobookSeconds: 0,
          );
        } else {
          throw const FootprintPeriodUnavailable();
        }
      }
    }
    if (days.isEmpty) throw const FootprintPeriodUnavailable();
    final seconds = days.values.fold<int>(0, (sum, day) => sum + day.seconds);
    final count = days.values.where((day) => day.seconds > 0).length;
    return OfficialListeningReport(
      period: OfficialListenPeriod(
        start: selected.start,
        end: selected.end,
        seconds: seconds,
        days: Map.unmodifiable(
          days.map((key, value) => MapEntry(key, value.seconds)),
        ),
        dayDetails: Map.unmodifiable(days),
        listenDays: count,
      ),
      days: Map.unmodifiable(days),
      listenDays: count,
      isRealtime: provisional,
      fromMonthlyDays: true,
    );
  }

  Future<OfficialListeningReport> _directReport(
    FootprintPeriod selection, {
    required bool current,
  }) async {
    if (selection.scale == FootprintScale.year) {
      throw const FormatException('年度足迹请读取官方年度汇总');
    }
    Future<OfficialListeningReport> read({
      required bool realtime,
      int? endTime,
    }) async {
      final response = await api.request(
        '$_root/${realtime ? 'realtime/report' : 'report'}',
        {'type': selection.type, 'endTime': ?endTime},
        expectedCredential: credential,
      );
      final report = OfficialListeningReport.parse(
        response,
        isRealtime: realtime,
      ).forSelection(selection, current: current);
      // A dated but unpopulated weekly response must not terminate fallback
      // with a fabricated zero. Published empty-month calendars are separate.
      if (selection.scale == FootprintScale.week &&
          !report.period.hasDistribution) {
        throw const FootprintPeriodUnavailable();
      }
      return report;
    }

    if (current) return read(realtime: true);
    final previousWeek =
        selection.scale == FootprintScale.week &&
        selection.move(1).isCurrent(_now());
    if (previousWeek) {
      // On the Sunday publication boundary the official page can still show
      // last week's real-time report. Prefer that exact interval before asking
      // for a completed report. Never merge dates or choose the largest value.
      try {
        return await read(realtime: true);
      } on FootprintPeriodUnavailable {
        // A real-time report for the new week cannot fill this selected week.
      }
    }
    try {
      return await read(realtime: false, endTime: selection.historyEnd);
    } on FootprintPeriodUnavailable {
      if (!selection.move(1).isCurrent(_now())) rethrow;
      // The official landing page asks for the latest published period without
      // endTime. Early on Sunday the last week's real-time report can still
      // be available while its completed report is being prepared.
      try {
        return await read(realtime: false);
      } on FootprintPeriodUnavailable {
        if (selection.scale != FootprintScale.week || previousWeek) rethrow;
        return read(realtime: true);
      }
    }
  }

  /// The official yearly module 11461 consumes yearItems[].playDuration in
  /// seconds and playNum as song count. It does not expose monthly durations.
  @override
  Future<OfficialYearlyFootprint> years() async =>
      OfficialYearlyFootprint.parse(
        await api.request(
          '$_root/year/report',
          const {},
          expectedCredential: credential,
        ),
      );

  /// The public todayList endpoint has no historical date argument. Never
  /// relabel these songs as the selected historical day's listening detail.
  @override
  Future<OfficialTodaySongs> todaySongs(String day) async =>
      OfficialTodaySongs.parse(
        await api.request(
          '$_root/today/song/play/rank',
          const {},
          expectedCredential: credential,
        ),
        day: day,
      );
}
