import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/src/p8p/leases.dart';

void main() {
  test('one remaining admission considers the larger possible refund', () {
    const chunk = 1024 * 1024;
    final book = P8PLeaseBook(
      contentKey: 'fixture/admission-refund-order',
      fileSha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      generation: 1,
      fileBytes: 5 * chunk + 31,
      pieceBytes: chunk,
      clockMicros: () => 1,
      maxReservations: 8,
      prefetchWindowPieces: 32,
      prefetchLookaheadPieces: 128,
      repeatBudgetBytes: 2 * chunk,
    );
    P8PLease start(int index, String source) => book.request(
      index, source, timeout: const Duration(seconds: 8),
    )!;
    void stopped(int index) {
      final lease = start(index, 'old');
      expect(book.cancel(lease), true);
      expect(book.acknowledgeStopped(lease), true);
    }

    final admission = start(2, 'https');
    expect(book.rejectAdmission(admission), true);
    expect(book.acknowledgeStopped(admission), true);
    stopped(0);
    stopped(1);
    stopped(5);
    stopped(5);
    final small = start(5, 'https');
    final large = start(1, 'https');
    expect(book.repeatReservedBytes, chunk + 62);
    expect(book.canRetry(0), false);

    expect(
      book.hasUnrecoverablePrefix(pendingBodylessAdmissions: [small, large]),
      false,
      reason: 'The one remaining admission may refund the full-sized request; iteration order cannot discard it',
    );
    expect(
      book.hasUnrecoverablePrefix(pendingBodylessAdmissions: [large, small]),
      false,
    );
    expect(book.repeatReservedBytes, chunk + 62,
      reason: 'A possible refund never changes current byte ownership');
    expect(book.reservations, 2);

    expect(book.rejectAdmission(large), true);
    expect(book.acknowledgeStopped(large), true);
    expect(book.repeatReservedBytes, 62);
    final prefix = start(0, 'replacement');
    expect(book.repeatReservedBytes, chunk + 62);
    for (final lease in [small, prefix]) {
      expect(book.cancel(lease), true);
      expect(book.acknowledgeStopped(lease), true);
    }
    expect(book.reservations, 0);
  });
}
