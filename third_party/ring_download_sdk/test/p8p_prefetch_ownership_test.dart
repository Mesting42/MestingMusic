import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/src/p8p/leases.dart';

void main() {
  var now = 0;
  P8PLeaseBook make({bool prefetch = true, int active = 8, int window = 32}) =>
      P8PLeaseBook(
        contentKey: 'fixture/app/hash',
        fileSha256: 'a' * 64,
        generation: 1,
        fileBytes: 64 * 1048576,
        pieceBytes: 1048576,
        clockMicros: () => now,
        maxReservations: prefetch ? active : 4,
        prefetchWindowPieces: prefetch ? window : null,
        repeatBudgetBytes: 2 * 1048576,
      );
  const timeout = Duration(seconds: 8);
  setUp(() => now = 0);

  P8PLeaseBook distant({
    int? lookahead = 128,
    int buffers = 32,
    bool prefetch = true,
  }) => P8PLeaseBook(
    contentKey: 'fixture/distant/hash',
    fileSha256: 'a' * 64,
    generation: 1,
    fileBytes: 256 * 1048576,
    pieceBytes: 1048576,
    clockMicros: () => now,
    maxReservations: prefetch ? 8 : 4,
    prefetchWindowPieces: prefetch ? buffers : null,
    prefetchLookaheadPieces: lookahead,
    repeatBudgetBytes: 2 * 1048576,
  );

  test('128-piece selection distance never allocates a 128-piece cache', () {
    final book = distant();
    final prefix = book.request(0, 'slow', timeout: timeout)!;
    final far = book.request(127, 'peer', timeout: timeout)!;
    expect(book.request(128, 'outside', timeout: timeout), isNull);
    expect(book.verified(far), true);
    for (var index = 1; index <= 30; index++) {
      expect(
        book.verified(book.request(index, 'fast', timeout: timeout)!),
        true,
      );
    }
    expect(book.reservations, 32);
    expect(book.readyReservations, 31);
    expect(book.peakReservedBytes, 32 * 1048576);
    expect(book.request(31, 'overflow', timeout: timeout), isNull);
    expect(book.persistedBytes, 0);
    book.close();
    book.acknowledgeStopped(prefix);
    expect(book.reservations, 0);
  });

  test('distant owners keep the same deadline and charged replacement', () {
    final book = distant();
    final far = book.request(127, 'peer', timeout: timeout)!;
    now = 8000000;
    book.expire();
    expect(book.accepts(far), false);
    expect(book.activeReservations, 1);
    expect(book.request(127, 'fast', timeout: timeout), isNull);
    expect(book.acknowledgeStopped(far), true);
    final replacement = book.request(127, 'fast', timeout: timeout)!;
    expect(book.repeatReservedBytes, 1048576);
    book.close();
    book.acknowledgeStopped(replacement);
    expect(book.reservations, 0);
  });

  test('selection distance cannot bypass resource or legacy bounds', () {
    expect(() => distant(lookahead: 257), throwsArgumentError);
    expect(() => distant(lookahead: 31), throwsArgumentError);
    expect(() => distant(buffers: 33), throwsArgumentError);
    expect(() => distant(prefetch: false), throwsArgumentError);
    expect(distant(lookahead: 256).maxBufferedReservations, 32);
  });

  test('legacy four ready slots retain the original combined bound', () {
    final book = make(prefetch: false);
    final prefix = book.request(0, 'slow', timeout: timeout)!;
    for (var index = 1; index < 4; index++) {
      final lease = book.request(index, 'fast', timeout: timeout)!;
      expect(book.verified(lease), true);
    }
    expect(book.request(4, 'fast', timeout: timeout), isNull);
    expect(book.activeReservations, 1);
    expect(book.readyReservations, 3);
    expect(book.beginWrite(), isNull);
    book.close();
    book.acknowledgeStopped(prefix);
    expect(book.reservations, 0);
  });

  test('ready lookahead no longer consumes physical transfer capacity', () {
    final book = make();
    final prefix = book.request(0, 'slow', timeout: timeout)!;
    for (var index = 1; index < 32; index++) {
      final lease = book.request(index, 'fast', timeout: timeout)!;
      expect(book.verified(lease), true);
      expect(book.activeReservations, 1);
      expect(book.reservations, index + 1);
    }
    expect(book.reservations, 32);
    expect(book.request(32, 'fast', timeout: timeout), isNull);
    expect(book.peakReservedBytes, 32 * 1048576);
    expect(book.persistedBytes, 0);
    expect(book.beginWrite(), isNull);
    book.verified(prefix);
    for (var index = 0; index < 32; index++) {
      final write = book.beginWrite()!;
      expect(write.index, index);
      book.persisted(write);
    }
    expect(book.persistedPieces, 32);
    expect(book.reservations, 0);
    expect(book.request(63, 'fast', timeout: timeout), isNotNull);
    expect(book.request(64, 'fast', timeout: timeout), isNull);
  });

  test('physical cancellations keep all eight owners until actual stop', () {
    final book = make();
    final owners = [
      for (var index = 0; index < 8; index++)
        book.request(index, 'node-$index', timeout: timeout)!,
    ];
    book.cancel(owners.first);
    expect(book.activeReservations, 8);
    expect(book.request(8, 'replacement', timeout: timeout), isNull);
    expect(book.acknowledgeStopped(owners.first), true);
    expect(book.activeReservations, 7);
    expect(book.request(8, 'replacement', timeout: timeout), isNotNull);
    expect(book.activeReservations, 8);
    expect(book.repeatReservedBytes, 0);
  });

  test(
    'prefetch preserves the original deadline and whole-piece retry charge',
    () {
      final book = make();
      final first = book.request(0, 'slow', timeout: timeout)!;
      now = 8000000;
      book.expire();
      expect(book.accepts(first), false);
      expect(book.activeReservations, 1);
      expect(book.request(0, 'fast', timeout: timeout), isNull);
      book.acknowledgeStopped(first);
      final second = book.request(0, 'fast', timeout: timeout)!;
      expect(book.repeatReservedBytes, 1048576);
      book.cancel(second);
      book.acknowledgeStopped(second);
      final third = book.request(0, 'other', timeout: timeout)!;
      expect(book.repeatReservedBytes, 2 * 1048576);
      book.cancel(third);
      book.acknowledgeStopped(third);
      expect(book.request(0, 'fourth', timeout: timeout), isNull);
      expect(book.request(1, 'fresh', timeout: timeout), isNotNull);
    },
  );

  test('a ready hedge winner never releases the losing physical owner', () {
    final book = make();
    final slow = book.request(0, 'slow', timeout: timeout)!;
    now = 1000000;
    final fast = book.request(0, 'https', timeout: timeout, hedge: true)!;
    expect(book.verified(fast), true);
    expect(book.activeReservations, 1);
    expect(book.readyReservations, 1);
    final write = book.beginWrite()!;
    book.persisted(write);
    expect(book.persistedPieces, 1);
    expect(book.activeReservations, 1);
    expect(book.leasePhase(slow), P8PLeasePhase.cancelling);
    book.acknowledgeStopped(slow);
    expect(book.reservations, 0);
  });

  test('out-of-window and unbounded prefetch configurations are rejected', () {
    expect(() => make(window: 33), throwsArgumentError);
    expect(() => make(active: 9), throwsArgumentError);
    expect(() => make(active: 8, window: 7), throwsArgumentError);
    final book = make();
    expect(book.request(32, 'node', timeout: timeout), isNull);
    expect(book.request(31, 'node', timeout: timeout), isNotNull);
    expect(book.persistedBytes, 0);
    expect(book.beginWrite(), isNull);
  });
}
