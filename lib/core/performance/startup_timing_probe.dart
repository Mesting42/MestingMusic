import 'package:flutter/foundation.dart';

/// Fixed, memory-only startup timings are available in connection diagnostics.
/// Verbose device logging remains opt-in. No account or platform error text is
/// accepted at this boundary.
class StartupTimingProbe {
  StartupTimingProbe._();
  static const enabled = bool.fromEnvironment('MESTING_STARTUP_TIMING');
  static final _watch = Stopwatch();
  static final _milestones = <String, int>{};
  static const _allowed = {
    'preferences_ready',
    'appearance_ready',
    'startup_frame',
    'native_audio_ready',
    'glass_ready',
    'optional_cache_indices_ready',
    'account_storage_ready',
    'account_storage_failed',
    'optional_hydration_yielded',
    'optional_hydration_ready',
    'dependencies_ready',
    'bootstrap_app_frame',
    'entry_uncovered',
  };
  static Map<String, int> get snapshot => Map.unmodifiable(_milestones);
  static void start() {
    _milestones.clear();
    _watch
      ..reset()
      ..start();
  }

  static void mark(String milestone) {
    if (!_watch.isRunning || !_allowed.contains(milestone)) return;
    _milestones.putIfAbsent(milestone, () => _watch.elapsedMilliseconds);
    if (enabled) {
      debugPrint('MESTING_STARTUP $milestone ${_watch.elapsedMicroseconds}us');
    }
  }
}
