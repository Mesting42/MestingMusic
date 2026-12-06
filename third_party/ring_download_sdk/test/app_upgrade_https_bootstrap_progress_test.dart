import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/src/core/services/app_upgrade_https_bootstrap_progress.dart';

void main() {
  test(
    'only a deliberate same-route handoff supplies recent Range evidence',
    () {
      for (final redirected in [false, true]) {
        var now = 0;
        final progress = AppUpgradeHttpsBootstrapProgress(
          clockMicros: () => now,
        );
        progress.received(1024 * 1024, sameRoute: !redirected);
        expect(progress.hasRecentRangeEvidence, false);
        progress.yieldAtBoundary();
        expect(progress.hasRecentRangeEvidence, !redirected);
        now = 3000000;
        expect(progress.hasRecentRangeEvidence, false);
      }
    },
  );

  test('headers and a partial body do not prove a whole-piece route', () {
    final progress = AppUpgradeHttpsBootstrapProgress();
    progress.yieldAtBoundary();
    expect(progress.hasRecentRangeEvidence, false);
    progress.received(1024, sameRoute: true);
    expect(progress.hasRecentRangeEvidence, false);
  });
}
