import 'dart:convert';

const _chinaOffset = Duration(hours: 8);

/// Official report calendars use China civil dates. Keep them independent of
/// the device timezone and of retry time (including a user's travel timezone).
DateTime footprintDate(DateTime instant) => instant.toUtc().add(_chinaOffset);
String footprintDay(DateTime instant) {
  final d = footprintDate(instant);
  return '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

String footprintMonth(DateTime instant) =>
    footprintDay(instant).substring(0, 7);

DateTime footprintMonthStart(String month) {
  if (!RegExp(r'^\d{4}-(0[1-9]|1[0-2])$').hasMatch(month)) {
    throw const FormatException('月份格式无效');
  }
  final y = int.parse(month.substring(0, 4));
  if (y < 2015 || y > 2200) throw const FormatException('月份范围无效');
  return DateTime.utc(
    y,
    int.parse(month.substring(5)),
    1,
  ).subtract(const Duration(hours: 8));
}

/// Match the official month navigation's endOf(month)-one-hour request. The
/// response interval is validated too: a server fallback is never called the
/// requested historical month just because the HTTP request succeeded.
int footprintHistoryEnd(String month) {
  final start = footprintDate(footprintMonthStart(month));
  return DateTime.utc(
    start.year,
    start.month + 1,
  ).subtract(const Duration(hours: 9, milliseconds: 1)).millisecondsSinceEpoch;
}

Map<String, dynamic> _object(Object? value) {
  if (value is String) value = jsonDecode(value);
  if (value is! Map) throw const FormatException('官方报表结构暂不支持');
  return Map<String, dynamic>.from(value);
}

Map<String, dynamic> footprintData(Object? response) {
  final root = _object(response);
  if (root.containsKey('code') && '${root['code']}' != '200') {
    throw const FormatException('官方报表暂不可用');
  }
  return _object(root['data']);
}

/// A successful envelope can arrive before the requested period is published.
/// Keep that distinct from a corrupt payload and from a transport failure.
class FootprintPeriodUnavailable extends FormatException {
  const FootprintPeriodUnavailable() : super('官方尚未返回所选区间报表');
}

Map<String, dynamic> footprintReportData(Object? response) {
  final root = _object(response);
  final data = root['data'];
  final success =
      '${root['code']}' == '200' ||
      !root.containsKey('code') && root.containsKey('data');
  if (success && (data == null || data is Map && data.isEmpty)) {
    throw const FootprintPeriodUnavailable();
  }
  return footprintData(root);
}

int _number(Object? value, {int max = 1000000000000}) {
  final n = value is num ? value : num.tryParse('$value');
  if (n == null || !n.isFinite || n < 0 || n > max || n != n.round()) {
    throw const FormatException('官方时长字段暂不可用');
  }
  return n.toInt();
}

/// The official report's `dp` formatter consumes minutes, while the historical
/// total's `r8` formatter consumes seconds. Normalize report fields at their
/// parser boundary so every reader/page value below uses seconds exactly once.
int _reportSeconds(Object? minutes) => _number(minutes) * 60;

/// Formats the normalized internal seconds shared by reports and totalDuration.
String officialDuration(int seconds) {
  final h = seconds ~/ 3600, m = seconds % 3600 ~/ 60;
  return h > 0 ? '$h 小时 $m 分钟' : '$m 分钟';
}

class OfficialFootprintDay {
  const OfficialFootprintDay({
    required this.day,
    required this.songSeconds,
    required this.podcastSeconds,
    required this.audiobookSeconds,
  });
  final String day;
  final int songSeconds, podcastSeconds, audiobookSeconds;
  int get seconds => songSeconds + podcastSeconds + audiobookSeconds;
}

class OfficialListenPeriod {
  const OfficialListenPeriod({
    required this.start,
    required this.end,
    required this.seconds,
    required this.days,
    this.dayDetails = const {},
    this.listenDays,
    this.hasDistribution = true,
  });
  final DateTime start, end;
  final int seconds;
  final Map<String, int> days;
  final Map<String, OfficialFootprintDay> dayDetails;
  final int? listenDays;

  /// Absence is not an explicit zero, especially before weekly publication.
  final bool hasDistribution;

  static OfficialListenPeriod parse(Object? response) =>
      OfficialListenPeriod.fromData(footprintReportData(response));

  /// Parse the core report once. Supplementary sections have their own reader
  /// and can be missing while the report's dates and totals are valid.
  factory OfficialListenPeriod.fromData(Map<String, dynamic> data) {
    final start = DateTime.fromMillisecondsSinceEpoch(
      _number(data['startTime'], max: 10000000000000),
      isUtc: true,
    );
    final end = DateTime.fromMillisecondsSinceEpoch(
      _number(data['endTime'], max: 10000000000000),
      isUtc: true,
    );
    if (start.year < 2015 || end.year > 2200 || end.isBefore(start)) {
      throw const FormatException('官方报表日期范围无效');
    }
    final rawBlock = data['listenTimeDistributionBlock'];
    // The official listen-home renders its "no listening" state when valid
    // report dates arrive without a distribution block. A missing envelope
    // or an invalid block still fails validation.
    if (rawBlock == null) {
      return OfficialListenPeriod(
        start: start,
        end: end,
        seconds: 0,
        days: const {},
        listenDays: 0,
        hasDistribution: false,
      );
    }
    final block = _object(rawBlock);
    final count = block['listenDays'];
    final listenDays = count == null ? null : _number(count, max: 366);
    final minutes = block['playDuration'];
    // The official chart allows omitted totals for a period with zero days.
    // Require a supplied zero-day count before using that default.
    final seconds = _reportSeconds(minutes ?? (listenDays == 0 ? 0 : null));
    final days = <String, OfficialFootprintDay>{};
    final details = block['durationDetails'];
    if (details != null && details is! List) {
      throw const FormatException('官方每日记录结构暂不支持');
    }
    final firstDay = footprintDay(start);
    final lastDay = footprintDay(end);
    final dayPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
    for (final raw in (details as List? ?? const [])) {
      // Official chart padding has no date and carries no listening. It is
      // not a bucket to attribute to any day in the account's calendar.
      if (raw == null) continue;
      final d = _object(raw), key = '${d['period']}';
      final song = d['duration'];
      final podcast = _reportSeconds(d['podcastDuration'] ?? 0);
      final audiobook = _reportSeconds(d['audiobookDuration'] ?? 0);
      if ((d['period'] == null || key.isEmpty) &&
          _reportSeconds(song ?? 0) == 0 &&
          podcast == 0 &&
          audiobook == 0) {
        continue;
      }
      final parsed = DateTime.tryParse(key);
      if (!dayPattern.hasMatch(key) ||
          parsed == null ||
          '${parsed.year.toString().padLeft(4, '0')}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}' !=
              key ||
          days.containsKey(key) ||
          key.compareTo(firstDay) < 0 ||
          key.compareTo(lastDay) > 0) {
        throw const FormatException('官方每日记录日期无效');
      }
      // A dated row may describe only podcasts or audiobooks. In an empty
      // report, dated placeholders may omit all three counters.
      final day = OfficialFootprintDay(
        day: key,
        songSeconds: _reportSeconds(
          song ??
              (podcast > 0 || audiobook > 0 || (seconds == 0 && listenDays == 0)
                  ? 0
                  : null),
        ),
        podcastSeconds: podcast,
        audiobookSeconds: audiobook,
      );
      if (minutes == null && day.seconds > 0) {
        throw const FormatException('官方收听天数与记录不一致');
      }
      days[key] = day;
    }
    return OfficialListenPeriod(
      start: start,
      end: end,
      seconds: seconds,
      days: Map.unmodifiable(
        days.map((key, day) => MapEntry(key, day.seconds)),
      ),
      dayDetails: Map.unmodifiable(days),
      listenDays: listenDays,
    );
  }

  int today(String day) {
    final value = days[day];
    if (value == null) throw const FormatException('官方暂未返回今日记录');
    return value;
  }

  OfficialListenPeriod forMonth(String month) {
    final first = footprintDate(footprintMonthStart(month));
    final next = DateTime.utc(
      first.year,
      first.month + 1,
    ).subtract(_chinaOffset);
    if (footprintDay(start) != '$month-01' ||
        end.isAfter(next) ||
        days.keys.any((day) => !day.startsWith('$month-'))) {
      throw const FootprintPeriodUnavailable();
    }
    return this;
  }
}

abstract interface class OfficialFootprintSource {
  Future<OfficialListenPeriod> currentWeek();
  Future<OfficialListenPeriod> currentMonth();
  Future<int> totalSeconds();
  Future<OfficialListenPeriod> history(String month);
}
