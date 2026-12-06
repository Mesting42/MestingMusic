import 'package:flutter/foundation.dart';
import 'official_footprint.dart';

enum FootprintFailure { unavailable, format, login, read }

/// A successful reading is immutable and retains its own calendar identity and
/// timestamp. Refresh errors never replace it with a fabricated zero.
class FootprintReading<T> {
  const FootprintReading({
    this.value,
    this.readAt,
    this.key = '',
    this.loading = false,
    this.failed = false,
    this.error,
  });
  final T? value;
  final DateTime? readAt;
  final String key;
  final bool loading, failed;
  final FootprintFailure? error;
  FootprintReading<T> pending() =>
      FootprintReading(value: value, readAt: readAt, key: key, loading: true);
  FootprintReading<T> failure([FootprintFailure? error]) => FootprintReading(
    value: value,
    readAt: readAt,
    key: key,
    failed: true,
    error: error,
  );
}

/// UI-independent read coordinator. Owner/token isolation is provided by the
/// provider lifetime and [current]; request generations also isolate fast month
/// changes, midnight rollover, and responses arriving after the page closes.
class OfficialFootprintReader extends ChangeNotifier {
  OfficialFootprintReader(
    this.source, {
    required this.current,
    DateTime Function()? now,
    FootprintReading<int> initialTotal = const FootprintReading(),
    this.onTotalRead,
  }) : now = now ?? DateTime.now,
       total = initialTotal;
  final OfficialFootprintSource source;
  final bool Function() current;
  final DateTime Function() now;
  FootprintReading<int> today = const FootprintReading();
  FootprintReading<int> month = const FootprintReading();
  FootprintReading<int> total;
  final void Function(FootprintReading<int>)? onTotalRead;
  FootprintReading<OfficialListenPeriod> history = const FootprintReading();
  String _day = '';
  int _generation = 0, _historyGeneration = 0;
  bool _alive = true;
  Future<void>? _currentWork;
  Future<void>? _totalWork;
  String _totalDay = '';
  int _totalGeneration = 0;
  bool get calendarChanged => _day != footprintDay(now());
  bool get loading => today.loading || month.loading || total.loading;
  bool get _valid => _alive && current();

  Future<void> refresh() {
    if (!_valid) return Future.value();
    final day = footprintDay(now()), monthKey = day.substring(0, 7);
    if (_currentWork != null && _day == day) return _currentWork!;
    _day = day;
    final generation = ++_generation;
    today = today.pending();
    month = month.pending();
    notifyListeners();
    bool valid() =>
        _valid && generation == _generation && footprintDay(now()) == day;
    Future<void> read(
      Future<int> Function() fetch,
      String key,
      void Function(FootprintReading<int>) set,
      FootprintReading<int> old,
    ) async {
      try {
        final value = await fetch();
        if (valid()) {
          set(FootprintReading(value: value, readAt: now(), key: key));
        }
      } catch (_) {
        if (valid()) set(old.failure());
      }
      if (valid()) notifyListeners();
    }

    final work = Future.wait([
      read(
        () async => (await source.currentWeek()).today(day),
        day,
        (v) => today = v,
        today,
      ),
      read(
        () async => (await source.currentMonth()).forMonth(monthKey).seconds,
        monthKey,
        (v) => month = v,
        month,
      ),
      refreshTotalOnly(),
    ]).then<void>((_) {});
    _currentWork = work;
    return work.whenComplete(() {
      if (generation == _generation) _currentWork = null;
    });
  }

  /// My's lifetime-duration summary and the footprint header share this exact
  /// official reading. Reading it alone does not fetch unused week/month data,
  /// and simultaneous page requests share one in-flight operation.
  Future<void> refreshTotalOnly() {
    if (!_valid) return Future.value();
    final day = footprintDay(now());
    if (_totalWork != null && _totalDay == day) return _totalWork!;
    _totalDay = day;
    final generation = ++_totalGeneration, old = total;
    total = total.pending();
    notifyListeners();
    bool valid() =>
        _valid && generation == _totalGeneration && footprintDay(now()) == day;
    final work = Future<void>.sync(() async {
      try {
        final value = await source.totalSeconds();
        if (valid()) {
          total = FootprintReading(value: value, readAt: now(), key: day);
          onTotalRead?.call(total);
        }
      } catch (_) {
        if (valid()) total = old.failure();
      }
      if (valid()) notifyListeners();
    });
    _totalWork = work;
    return work.whenComplete(() {
      if (generation == _totalGeneration) _totalWork = null;
    });
  }

  void selectMonth() {
    ++_historyGeneration;
    history = const FootprintReading();
    if (_valid) notifyListeners();
  }

  Future<void> readHistory(String selected) async {
    if (!_valid || (history.loading && history.key == selected)) return;
    footprintMonthStart(selected);
    final generation = ++_historyGeneration;
    final old = history.key == selected
        ? history
        : const FootprintReading<OfficialListenPeriod>();
    history = FootprintReading(
      value: old.value,
      readAt: old.readAt,
      key: selected,
      loading: true,
    );
    notifyListeners();
    bool valid() => _valid && generation == _historyGeneration;
    try {
      final value = (await source.history(selected)).forMonth(selected);
      if (valid()) {
        history = FootprintReading(value: value, readAt: now(), key: selected);
      }
    } catch (_) {
      if (valid()) {
        history = FootprintReading(
          value: old.value,
          readAt: old.readAt,
          key: selected,
          failed: true,
        );
      }
    }
    if (valid()) notifyListeners();
  }

  @override
  void dispose() {
    _alive = false;
    ++_generation;
    ++_historyGeneration;
    ++_totalGeneration;
    super.dispose();
  }
}
