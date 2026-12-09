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

void main() {
  const chunk = AppUpgradeP2PManifest.chunkSize;
  const timeout = Duration(seconds: 8);
  const tail = 17;
  late Uint8List payload;
  late AppUpgradeP2PManifest manifest;
  late Directory directory;
  late AppUpgradeP2PPieceStore store;
  late P8PLeaseBook book;
  P8POrderedWriter? current;
  final written = <int>[];
  final committed = <int>[];
  var now = 0;

  Uint8List piece(int index) => Uint8List.sublistView(
    payload,
    index * chunk,
    ((index + 1) * chunk).clamp(0, payload.length),
  );

  setUpAll(() {
    payload = Uint8List(6 * chunk + tail);
    for (var i = 0; i < payload.length; i++) {
      payload[i] = (i + 13) % 251;
    }
    manifest = AppUpgradeP2PManifest(
      fileSize: payload.length,
      sha256: sha256.convert(payload).toString(),
      pieceHashes: [
        for (var i = 0; i < 7; i++) sha256.convert(piece(i)).toString(),
      ],
      stunUrls: const ['stun:example.test:3479'],
      apiBase: 'https://example.test/p2p',
      serverSeedUrl: 'https://example.test/p2p/server-offer',
    );
  });

  setUp(() async {
    now = 0;
    written.clear();
    committed.clear();
    current = null;
    directory = await Directory.systemTemp.createTemp('p8p-positioned-');
    store = AppUpgradeP2PPieceStore(
      File('${directory.path}/download.part'),
      manifest,
      bufferedWrites: true,
    );
  });

  tearDown(() async {
    try {
      await current?.close();
    } finally {
      await store.close();
      await directory.delete(recursive: true);
    }
  });

  Future<P8POrderedWriter> open({
    int prefix = 0,
    int generation = 1,
    int lookahead = 7,
    Future<void> Function(P8PLease)? beforeWrite,
    void Function(P8PLease)? afterWrite,
  }) async {
    book = P8PLeaseBook(
      contentKey: 'fixture/positioned',
      fileSha256: manifest.sha256,
      fileBytes: payload.length,
      pieceBytes: chunk,
      generation: generation,
      persistedPieces: prefix,
      clockMicros: () => now,
      maxReservations: 3,
      prefetchWindowPieces: 4,
      prefetchLookaheadPieces: lookahead,
      repeatBudgetBytes: chunk,
    );
    final writer = await P8POrderedWriter.open(
      book,
      store,
      positioned: true,
      beforeWrite: beforeWrite,
      onWritten: (lease) {
        written.add(lease.index);
        afterWrite?.call(lease);
      },
      onPersisted: (lease) => committed.add(lease.index),
    );
    current = writer;
    return writer;
  }

  P8PLease request(int index) => book.request(index, 'peer', timeout: timeout)!;

  Future<void> deliver(P8POrderedWriter writer, int index) async {
    expect(writer.submit(request(index), piece(index)), isTrue);
    await writer.idle;
  }

  test('short tail is readable without advancing resume coverage', () async {
    final writer = await open();
    await deliver(writer, 0);
    final last = request(6);
    final copy = Uint8List.fromList(piece(6));
    expect(writer.submit(last, copy), isTrue);
    copy.fillRange(0, copy.length, 0);
    await writer.idle;

    expect(await store.readVerified(6), orderedEquals(piece(6)));
    await expectLater(
      store.readVerified(1),
      throwsA(isA<AppUpgradeP2PFailure>()),
    );
    expect(book.phase(6), P8PPiecePhase.persisted);
    expect(book.phase(1), P8PPiecePhase.missing);
    expect(book.writtenBytes, chunk + tail);
    expect(book.persistedBytes, chunk);
    expect(book.complete, isFalse);
    expect(written, [0, 6]);
    expect(committed, [0]);
    expect(writer.bufferedPieces, 0);
    expect(book.readyReservations, 0);
    expect(book.verifiedPendingPieces, 1);
    expect(book.remainingNetworkPieces, 5);
    expect(book.reservedBytes, 0);
    expect(writer.submit(last, piece(6)), isFalse);
    expect(book.request(6, 'https', timeout: timeout), isNull);
    expect(book.canRetry(6), isFalse);
    expect(book.repeatReservedBytes, 0);

    for (final index in [2, 4, 5, 3]) {
      await deliver(writer, index);
    }
    expect(book.persistedPieces, 1);
    expect(book.writtenBytes, payload.length - chunk);
    expect(committed, [0]);
    await deliver(writer, 1);
    expect(written, [0, 6, 2, 4, 5, 3, 1]);
    expect(committed, [0, 1, 2, 3, 4, 5, 6]);
    expect(book.complete, isTrue);
    expect(book.writtenBytes, payload.length);
    expect(book.persistedBytes, payload.length);
    await writer.close();
    expect(await store.completeAndVerified(), isTrue);
  });

  test(
    'bad body and late losing hedge cannot replace a written piece',
    () async {
      final writer = await open();
      final original = request(2);
      expect(
        () => writer.submit(original, piece(1)),
        throwsA(isA<AppUpgradeP2PFailure>()),
      );
      expect(written, isEmpty);
      expect(book.writtenBytes, 0);
      now += 1100000;
      final winner = book.request(2, 'https', timeout: timeout, hedge: true)!;
      expect(writer.submit(winner, piece(2)), isTrue);
      await writer.idle;
      expect(book.reservations, 1);
      expect(book.leasePhase(original), P8PLeasePhase.cancelling);
      expect(writer.submit(original, piece(2)), isFalse);
      expect(book.acknowledgeStopped(original), isTrue);
      expect(book.reservations, 0);
      expect(book.repeatReservedBytes, chunk);
      expect(written, [2]);
      expect(committed, isEmpty);
      expect(await store.readVerified(2), orderedEquals(piece(2)));
    },
  );

  test('close waits for the writer and returns just the prefix', () async {
    final entered = Completer<void>();
    final release = Completer<void>();
    final writer = await open(
      beforeWrite: (lease) async {
        if (lease.index == 3) {
          entered.complete();
          await release.future;
        }
      },
    );
    await deliver(writer, 0);
    await deliver(writer, 6);
    final outstanding = request(1);
    expect(writer.submit(request(3), piece(3)), isTrue);
    await entered.future;
    var done = false;
    final closing = writer.close().then((_) => done = true);
    try {
      await Future<void>.delayed(Duration.zero);
      expect(done, isFalse);
      expect(writer.submit(outstanding, piece(1)), isFalse);
    } finally {
      release.complete();
      await closing;
    }
    expect(book.acknowledgeStopped(outstanding), isTrue);
    expect(committed, [0]);
    expect(book.writtenBytes, chunk);
    expect(book.writtenAheadPieces, 0);
    expect(await store.file.length(), chunk);
    expect(await store.verifyPrefix(), chunk);
    expect(store.verifiedPieces, {0});

    // A new generation may fill the gap and request the discarded tail again.
    final next = await open(prefix: 1, generation: 2);
    expect(book.writtenBytes, chunk);
    expect(next.submit(outstanding, piece(1)), isFalse);
    for (final index in [6, 1, 3, 2, 5, 4]) {
      await deliver(next, index);
    }
    await next.close();
    expect(committed, [0, 1, 2, 3, 4, 5, 6]);
    expect(await store.completeAndVerified(), isTrue);
  });

  test('failed gap write preserves an existing resume prefix', () async {
    await store.file.writeAsBytes(piece(0));
    final writer = await open(
      prefix: 1,
      beforeWrite: (lease) async {
        if (lease.index == 1) {
          throw const FileSystemException('injected write failure');
        }
      },
    );
    await deliver(writer, 5);
    expect(writer.submit(request(1), piece(1)), isTrue);
    await expectLater(writer.idle, throwsA(isA<FileSystemException>()));
    expect(book.closed, isTrue);
    expect(written, [5]);
    expect(committed, isEmpty);
    expect(writer.bufferedPieces, 0);
    current = null;
    await expectLater(writer.close(), throwsA(isA<FileSystemException>()));
    expect(book.writtenBytes, chunk);
    expect(await store.file.length(), chunk);
    expect(await store.verifyPrefix(), chunk);
    expect(store.verifiedPieces, {0});
  });

  test('scheduler reuses freed buffers but respects the lookahead', () async {
    final edgeWritten = Completer<void>();
    final release = Completer<void>();
    final requests = <int>[];
    final writer = await open(
      lookahead: 6,
      afterWrite: (lease) {
        if (lease.index == 5) edgeWritten.complete();
      },
    );
    final coordinator = P8PCoordinator(writer, clockMicros: () => now);
    coordinator.add(
      P8PHttpPieceSource(writer, (index, token) async {
        requests.add(index);
        if (index == 0) await release.future;
        return piece(index);
      }, id: 'server'),
    );
    coordinator.add(
      P8PHttpPieceSource(writer, (index, token) async {
        requests.add(index);
        now += 10000;
        return piece(index);
      }),
    );
    expect(coordinator.probe(0, 'server'), isNotNull);
    final done = coordinator.run(active: () => true);
    try {
      // With ordered buffering, the stalled owner and two ready pieces would
      // fill the normal three slots. Five later writes must finish first.
      final reachedEdge = await Future.any<bool>([
        edgeWritten.future.then((_) => true),
        done.then((_) => false),
      ]).timeout(const Duration(seconds: 5));
      expect(reachedEdge, isTrue);
      await writer.idle;
      expect(requests, [0, 1, 2, 3, 4, 5]);
      expect(committed, isEmpty);
      expect(book.writtenBytes, 5 * chunk);
      expect(book.persistedBytes, 0);
      expect(book.readyReservations, 0);
      expect(book.request(6, 'peer', timeout: timeout), isNull);
      expect(book.peakReservations, lessThanOrEqualTo(4));
      expect(book.peakReservedBytes, lessThanOrEqualTo(4 * chunk));
      expect(book.repeatReservedBytes, 0);
    } finally {
      release.complete();
      try {
        await done.timeout(const Duration(seconds: 5));
      } finally {
        await coordinator.close();
      }
    }
    expect(await done, isTrue);
    expect(requests, [0, 1, 2, 3, 4, 5, 6]);
    expect(committed, [0, 1, 2, 3, 4, 5, 6]);
    expect(coordinator.metrics['peak_physical_requests'], lessThanOrEqualTo(3));
    expect(coordinator.activeRequestOwners, 0);
    expect(await store.completeAndVerified(), isTrue);
  });
}
