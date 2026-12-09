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

  test('handoff skips only a verified duplicate at both HTTP cursors', () {
    const piece = 1024 * 1024;
    final progress = AppUpgradeHttpsBootstrapProgress();
    bool duplicate(int initial, int body, int ready) {
      progress.observeHandoff(
        initialBytes: initial,
        bodyBytes: body,
        pieceBytes: piece,
        isReady: (index) => index == ready,
      );
      return progress.duplicateAtHandoff;
    }

    expect(duplicate(17, 0, 0), false);
    progress.received(65536, sameRoute: true);
    expect(duplicate(0, 65536, 0), true);
    expect(duplicate(0, 65536, 1), false);
    expect(duplicate(0, 65535, 0), false);
    expect(duplicate(0, piece + 1, 0), false);
    expect(duplicate(piece - 65536, 65536, 1), false);
    expect(duplicate(piece - 1, 65536, 1), true);
    progress.received(piece, sameRoute: true);
    expect(duplicate(0, piece + 65536, 1), true);
    expect(progress.hasRecentRangeEvidence, false);
  });

  test('headers and a partial body do not prove a whole-piece route', () {
    final progress = AppUpgradeHttpsBootstrapProgress();
    progress.yieldAtBoundary();
    expect(progress.hasRecentRangeEvidence, false);
    progress.received(1024, sameRoute: true);
    expect(progress.hasRecentRangeEvidence, false);
  });
}
