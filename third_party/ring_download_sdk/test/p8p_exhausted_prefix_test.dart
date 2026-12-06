import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/compat.dart';
import 'package:ring_download_sdk/src/p8p/coordinator.dart';
import 'package:ring_download_sdk/src/p8p/leases.dart';
import 'package:ring_download_sdk/src/p8p/ordered_writer.dart';
import 'package:ring_download_sdk/src/p8p/sources.dart';

class _Fixture {
  static const chunk = AppUpgradeP2PManifest.chunkSize;
  late Directory directory;
  late Uint8List payload;
  late AppUpgradeP2PManifest manifest;
  late AppUpgradeP2PPieceStore store;
  late P8PLeaseBook book;
  late P8POrderedWriter writer;
  late P8PCoordinator coordinator;
  var now = 1;

  Uint8List piece(int index) => Uint8List.fromList(
    payload.sublist(
      index * chunk,
      ((index + 1) * chunk).clamp(0, payload.length),
    ),
  );

  Future<void> open({int repeat = 2 * chunk, int attempts = 8}) async {
    directory = await Directory.systemTemp.createTemp('p8p-exhausted-prefix-');
    payload = Uint8List.fromList(List.generate(5 * chunk + 31, (i) => i % 251));
    manifest = AppUpgradeP2PManifest(
      fileSize: payload.length,
      sha256: sha256.convert(payload).toString(),
      pieceHashes: [
        for (var i = 0; i < 6; i++) sha256.convert(piece(i)).toString(),
      ],
      stunUrls: const ['stun:example.test:3479'],
      apiBase: 'https://example.test/p2p',
      serverSeedUrl: 'https://example.test/p2p/server-offer',
    );
    store = AppUpgradeP2PPieceStore(
      File('${directory.path}/output'),
      manifest,
      bufferedWrites: true,
    );
    book = P8PLeaseBook(
      contentKey: 'fixture/exhausted-prefix',
      fileSha256: manifest.sha256,
      generation: 1,
      fileBytes: payload.length,
      pieceBytes: chunk,
      clockMicros: () => now,
      maxReservations: 8,
      prefetchWindowPieces: 32,
      prefetchLookaheadPieces: 128,
      repeatBudgetBytes: repeat,
      maxAttempts: attempts,
    );
    writer = await P8POrderedWriter.open(book, store, paused: true);
    coordinator = P8PCoordinator(
      writer,
      clockMicros: () => now,
      requestTimeout: const Duration(seconds: 8),
      hedgeAfter: const Duration(seconds: 1),
    );
  }

  void stoppedAttempt(int index, String source) {
    final lease = book.request(
      index,
      source,
      timeout: const Duration(seconds: 8),
    )!;
    expect(book.cancel(lease), true);
    expect(book.acknowledgeStopped(lease), true);
  }

  Future<void> close() async {
    await coordinator.close();
    await store.close();
    await directory.delete(recursive: true);
  }
}

void main() {
  test('exhausted prefix cancels moving lookahead before task timeout', () async {
    final f = _Fixture();
    await f.open();
    for (var i = 0; i < 3; i++) {
      f.stoppedAttempt(0, 'old-$i');
    }
    expect(f.book.repeatReservedBytes, 2 * _Fixture.chunk);
    final cancelled = Completer<void>(), physicalStop = Completer<void>();
    f.coordinator.add(
      P8PHttpPieceSource(f.writer, (index, token) async {
        await token.whenCancel;
        cancelled.complete();
        await physicalStop.future;
        throw token.cancelError!;
      }, id: 'seed'),
    );
    final owner = f.coordinator.probe(1, 'seed')!;
    var ended = false;
    final run = f.coordinator.run(active: () => true).then((v) {
      ended = true;
      return v;
    });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(
        cancelled.isCompleted,
        true,
        reason:
            'A stopped prefix with no retry credit cannot use moving future pieces',
      );
      expect(
        ended,
        false,
        reason: 'Fallback still waits for actual physical stop',
      );
      expect(f.coordinator.activeRequestOwners, 1);
      expect(f.book.reservations, 1);
    } finally {
      physicalStop.complete();
      await f.coordinator.close();
      expect(await run, false);
      await owner.stopped;
      expect(f.book.repeatReservedBytes, 2 * _Fixture.chunk);
      expect(f.book.reservations, 0);
      await f.close();
    }
  });

  test(
    'exhausted attempts admit no new lookahead after prefix rejection',
    () async {
      final f = _Fixture();
      await f.open(attempts: 1);
      f.stoppedAttempt(0, 'old');
      final calls = <int>[];
      f.coordinator.add(
        P8PHttpPieceSource(f.writer, (index, token) async {
          calls.add(index);
          if (index == 1) {
            await token.whenCancel;
            throw token.cancelError!;
          }
          return f.piece(index);
        }, id: 'seed'),
      );
      for (final index in [3, 4]) {
        final proof = index == 3
            ? f.coordinator.probe(index, 'seed')!
            : f.coordinator.prefetchDuringHandoff(index, 'seed')!;
        await proof.verified;
        await proof.stopped;
        f.now += 1000;
      }
      final run = f.coordinator.run(active: () => true);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(
          calls,
          [3, 4],
          reason:
              'Failed prefix allocation cannot authorize more future traffic',
        );
      } finally {
        await f.coordinator.close();
        expect(await run, false);
        expect(f.book.repeatReservedBytes, 0);
        await f.close();
      }
    },
  );

  test('zero repeat budget still allows a fresh prefix', () async {
    final f = _Fixture();
    await f.open(repeat: 0);
    f.coordinator.add(
      P8PHttpPieceSource(f.writer, (index, token) async => f.piece(index)),
    );
    try {
      expect(await f.coordinator.run(active: () => true), true);
      expect(await f.store.completeAndVerified(), true);
      expect(f.book.repeatReservedBytes, 0);
    } finally {
      await f.close();
    }
  });

  test('live prefix owner is retained until actual completion', () async {
    final f = _Fixture();
    await f.open(repeat: 0);
    final prefix = Completer<Uint8List>();
    f.coordinator.add(
      P8PHttpPieceSource(f.writer, (index, token) async {
        if (index == 0) return prefix.future;
        return f.piece(index);
      }),
    );
    f.coordinator.probe(0, 'https');
    var ended = false;
    final run = f.coordinator.run(active: () => true).then((v) {
      ended = true;
      return v;
    });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(ended, false);
      expect(f.book.phase(0), P8PPiecePhase.leased);
      expect(f.book.closed, false);
      prefix.complete(f.piece(0));
      expect(await run, true);
      expect(await f.store.completeAndVerified(), true);
    } finally {
      if (!prefix.isCompleted) prefix.complete(f.piece(0));
      await f.close();
    }
  });

  test('pending bodyless HTTP refund can recover a missing prefix', () async {
    final f = _Fixture();
    await f.open();
    f.stoppedAttempt(0, 'old-0');
    f.stoppedAttempt(0, 'old-1');
    f.stoppedAttempt(1, 'old-future');
    final refund = Completer<void>(), prefixStarted = Completer<void>();
    final https = P8PHttpPieceSource(f.writer, (index, token) async {
      if (index == 1) {
        await refund.future;
        throw P8PSourceDeferred(const Duration(milliseconds: 1));
      }
      if (index == 0) {
        prefixStarted.complete();
        await token.whenCancel;
        throw token.cancelError!;
      }
      return f.piece(index);
    });
    f.coordinator.add(https);
    f.coordinator.probe(1, 'https');
    expect(f.book.repeatReservedBytes, 2 * _Fixture.chunk);
    var ended = false;
    final run = f.coordinator.run(active: () => true).then((v) {
      ended = true;
      return v;
    });
    try {
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(ended, false);
      expect(
        https.closed,
        false,
        reason:
            'An active repeated HTTP owner may still refund trusted bodyless admission',
      );
      refund.complete();
      final wait = Stopwatch()..start();
      while ((f.coordinator.metrics['source_deferred'] ?? 0) == 0 &&
          wait.elapsedMilliseconds < 2000) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(f.coordinator.metrics['source_deferred'], 1);
      f.now = 2000;
      await prefixStarted.future.timeout(const Duration(seconds: 2));
      expect(f.book.phase(0), P8PPiecePhase.leased);
      expect(f.book.repeatReservedBytes, 2 * _Fixture.chunk);
    } finally {
      if (!refund.isCompleted) refund.complete();
      await f.coordinator.close();
      expect(await run, false);
      expect(f.book.reservations, 0);
      await f.close();
    }
  });
}
