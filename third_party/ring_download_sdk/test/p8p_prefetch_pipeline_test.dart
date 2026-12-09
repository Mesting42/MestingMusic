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
  const chunk = 1048576;
  late Directory directory;
  late Uint8List payload;
  late AppUpgradeP2PManifest manifest;
  late AppUpgradeP2PPieceStore store;
  late P8PLeaseBook book;
  late P8POrderedWriter writer;
  late P8PCoordinator coordinator;
  var now = 0;
  final persisted = <int>[];

  Uint8List piece(int index) => Uint8List.fromList(
    Uint8List.sublistView(
      payload,
      index * chunk,
      (index * chunk + manifest.pieceSize(index)),
    ),
  );

  Future<void> setup({
    int pieces = 40,
    int lastPieceBytes = 31,
    int? lookahead,
    int repeatBudget = 2 * chunk,
    int physicalSlots = 8,
    bool positioned = false,
    bool enableShortFinalPieceHedge = false,
    bool enableOvertakenPeerHttpsRescue = false,
    bool androidMixedDownload = false,
    Duration hedgeAfter = const Duration(seconds: 1),
  }) async {
    now = 0;
    persisted.clear();
    directory = await Directory.systemTemp.createTemp('p8p-bounded-pipeline-');
    payload = Uint8List(chunk * (pieces - 1) + lastPieceBytes);
    for (var i = 0; i < payload.length; i++) {
      payload[i] = i % 251;
    }
    manifest = AppUpgradeP2PManifest(
      fileSize: payload.length,
      sha256: sha256.convert(payload).toString(),
      pieceHashes: [
        for (var index = 0; index < pieces; index++)
          sha256
              .convert(
                Uint8List.sublistView(
                  payload,
                  index * chunk,
                  ((index + 1) * chunk).clamp(0, payload.length),
                ),
              )
              .toString(),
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
      contentKey: 'fixture/app/release',
      fileSha256: manifest.sha256,
      generation: 1,
      fileBytes: payload.length,
      pieceBytes: chunk,
      maxReservations: physicalSlots,
      prefetchWindowPieces: 32,
      prefetchLookaheadPieces: lookahead,
      repeatBudgetBytes: repeatBudget,
      clockMicros: () => now,
    );
    writer = await P8POrderedWriter.open(
      book,
      store,
      positioned: positioned,
      onPersisted: (lease) {
        persisted.add(lease.index);
        coordinator.sourceCapacityChanged();
      },
    );
    coordinator = P8PCoordinator(
      writer,
      clockMicros: () => now,
      hasRecentHttpsProgress: () => true,
      hedgeAfter: hedgeAfter,
      enableShortFinalPieceHedge: enableShortFinalPieceHedge,
      enableOvertakenPeerHttpsRescue: enableOvertakenPeerHttpsRescue,
      androidMixedDownload: androidMixedDownload,
    );
  }

  Future<void> until(bool Function() done) async {
    final clock = Stopwatch()..start();
    while (!done() && clock.elapsed < const Duration(seconds: 4)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(
      done(),
      true,
      reason:
          'prefix=${book.persistedPieces} slots=${book.reservations} '
          'physical=${coordinator.activeRequestOwners} '
          'metrics=${coordinator.metrics}',
    );
  }

  tearDown(() async {
    await coordinator.close();
    await store.close();
    await directory.delete(recursive: true);
  });

  test('bootstrap leaves separate useful probes for two peers', () async {
    await setup(pieces: 8);
    final first = _ControlledPipelineSource(
      'first', writer, piece, initialProgress: 0,
    );
    final second = _ControlledPipelineSource(
      'second', writer, piece, initialProgress: 0,
    );
    coordinator.add(first, ordinaryPeer: true);
    coordinator.add(second, ordinaryPeer: true);

    expect(coordinator.probeAfterBootstrap(4 * chunk - 1, first.id), isNull);
    expect(first.tickets, isEmpty);
    final coverage = 4 * chunk + chunk ~/ 2;
    final a = coordinator.probeAfterBootstrap(coverage, first.id)!;
    final b = coordinator.probeAfterBootstrap(coverage, second.id)!;
    expect(a.lease.index, inInclusiveRange(5, 7));
    expect(b.lease.index, inInclusiveRange(5, 7));
    expect(a.lease.index, isNot(b.lease.index));
    expect(coordinator.activeRequestOwners, 2);
    expect(book.repeatReservedBytes, 0);
  });

  test('sparse bootstrap probes respect lookahead and allow fallback', () async {
    await setup(pieces: 33, lookahead: 32);
    final sparse = _ControlledPipelineSource(
      'sparse', writer, piece,
      initialProgress: 0,
      owns: (index) => index == 4 || index == 31,
    );
    final outside = _ControlledPipelineSource(
      'outside', writer, piece,
      initialProgress: 0,
      owns: (index) => index == 3 || index == 32,
    );
    coordinator.add(sparse, ordinaryPeer: true);
    coordinator.add(outside, ordinaryPeer: true);
    expect(coordinator.probeAfterBootstrap(4 * chunk, outside.id), isNull);
    expect(coordinator.probeAfterBootstrap(payload.length, sparse.id), isNull);
    final nearLimit = coordinator.probeAfterBootstrap(4 * chunk, sparse.id)!;
    expect(nearLimit.lease.index, 31);
    expect(coordinator.probe(3, outside.id)!.lease.index, 3);
    expect(book.peakReservations, 2);
  });

  test('cached prefix keeps the losing RTC owner until physical stop', () async {
    await setup(pieces: 4, physicalSlots: 2, repeatBudget: chunk);
    final peer = _ControlledPipelineSource(
      'peer', writer, piece, initialProgress: 0,
    );
    coordinator.add(peer, ordinaryPeer: true);
    final original = coordinator.probe(0, peer.id)!;
    final ticket = peer.tickets.single;
    final cached = store.verifyOwnedPiece(0, piece(0));
    for (final invalid in [-1, 0, original.lease.bytes + 1]) {
      ticket.received = invalid;
      expect(coordinator.claimCachedPrefix(0), isNull);
      expect(book.repeatReservedBytes, 0);
    }
    ticket.received = 1000;
    coordinator.poll();
    final hedge = coordinator.claimCachedPrefix(0)!;
    expect(hedge.source, 'https');
    expect(book.repeatReservedBytes, chunk);
    expect(coordinator.claimCachedPrefix(0), isNull);
    ticket.holdStopOnCancel = true;
    try {
      expect(writer.submit(hedge, cached), isTrue);
      coordinator.poll();
      expect(ticket.cancelCalled, isTrue);
      expect(coordinator.activeRequestOwners, 1);
      expect(book.accepts(original.lease), isFalse);
      expect(book.leasePhase(original.lease), P8PLeasePhase.cancelling);
    } finally {
      ticket.holdStopOnCancel = false;
      ticket.releaseStop();
    }
    await until(() => coordinator.activeRequestOwners == 0);
    await writer.idle;
    expect(book.persistedPieces, 1);
    expect(book.reservations, 0);
    expect(book.repeatReservedBytes, chunk);
  });

  test('a cached prefix leaves a proven RTC source working', () async {
    await setup(pieces: 4);
    final peer = _ControlledPipelineSource(
      'peer', writer, piece, initialProgress: 1000,
    );
    coordinator.add(peer, ordinaryPeer: true);
    final proof = coordinator.probe(1, peer.id)!;
    now += 200000;
    peer.tickets.single.deliver();
    await proof.verified;
    await until(() => coordinator.activeRequestOwners == 0);
    final owner = coordinator.prefetchDuringHandoff(0, peer.id)!;
    expect(coordinator.claimCachedPrefix(0), isNull);
    expect(book.accepts(owner.lease), isTrue);
    expect(book.repeatReservedBytes, 0);
  });

  for (final reason in [
    'repeat budget',
    'physical capacity',
    'not prefix',
    'non-RTC source',
  ]) {
    test('cached prefix admission respects $reason', () async {
      await setup(
        pieces: 4,
        physicalSlots: reason == 'physical capacity' ? 1 : 2,
        repeatBudget: reason == 'repeat budget' ? chunk - 1 : chunk,
      );
      final peer = _ControlledPipelineSource(
        'peer', writer, piece, initialProgress: 1000,
      );
      coordinator.add(peer, ordinaryPeer: reason != 'non-RTC source');
      final index = reason == 'not prefix' ? 1 : 0;
      final original = coordinator.probe(index, peer.id)!;
      coordinator.poll();
      expect(coordinator.claimCachedPrefix(index), isNull);
      expect(book.accepts(original.lease), isTrue);
      expect(book.repeatReservedBytes, 0);
      expect(peer.tickets.single.cancelCalled, isFalse);
    });
  }

  group('short final piece rescue', () {
    const shortTail = 768 * 1024;

    Future<_ControlledPipelineSource> warmAlternative({
      bool canServeTail = true,
      bool secondProof = true,
    }) async {
      final source = _ControlledPipelineSource(
        'alternative',
        writer,
        piece,
        initialProgress: 0,
        owns: (index) => index < 2 || (index == 3 && canServeTail),
      );
      coordinator.add(source, ordinaryPeer: true);
      final first = coordinator.probe(0, source.id)!;
      now += 75000;
      source.tickets.single.deliver();
      await first.verified;
      await until(() => coordinator.activeRequestOwners == 0);
      if (secondProof) {
        final second = coordinator.prefetchDuringHandoff(1, source.id)!;
        now += 75000;
        source.tickets.last.deliver();
        await second.verified;
        await until(() => coordinator.activeRequestOwners == 0);
      } else {
        final fixture = book.request(
          1,
          'fixture',
          timeout: const Duration(seconds: 8),
        )!;
        expect(writer.submit(fixture, piece(1)), isTrue);
      }
      await writer.idle;
      expect(book.persistedPieces, 2);
      return source;
    }

    Future<_ControlledPipelineSource> warmOwner(int tailProgress) async {
      final owner = _ControlledPipelineSource(
        'owner',
        writer,
        piece,
        initialProgress: tailProgress,
        owns: (index) => index == 2 || index == 3,
      );
      coordinator.add(owner, ordinaryPeer: true);
      final proof = coordinator.probe(2, owner.id)!;
      now += 75000;
      owner.tickets.single.deliver();
      await proof.verified;
      await until(() => coordinator.activeRequestOwners == 0);
      await writer.idle;
      expect(book.persistedPieces, 3);
      expect(coordinator.prefetchDuringHandoff(3, owner.id), isNotNull);
      return owner;
    }

    Future<void> advance(int elapsedMicros) async {
      now += elapsedMicros;
      coordinator.sourceCapacityChanged();
      await Future<void>.delayed(Duration.zero);
    }

    for (final originalWins in [false, true]) {
      test(
        'verified winner retains the losing slot until stop (original=$originalWins)',
        () async {
          await setup(
            pieces: 4,
            lastPieceBytes: shortTail,
            lookahead: 128,
            positioned: true,
            repeatBudget: shortTail,
            enableShortFinalPieceHedge: true,
          );
          final alternative = await warmAlternative();
          final owner = await warmOwner(128 * 1024);
          final original = owner.tickets.last;
          final run = coordinator.run(active: () => true);
          try {
            await advance(349999);
            expect(alternative.tickets, hasLength(2));
            expect(original.cancelCalled, isFalse);
            expect(book.repeatReservedBytes, 0);

            await advance(10001);
            await until(() => alternative.tickets.length == 3);
            final hedge = alternative.tickets.last;
            expect(hedge.lease.index, original.lease.index);
            expect(coordinator.activeRequestOwners, 2);
            expect(book.accepts(original.lease), isTrue);
            expect(original.cancelCalled, isFalse);
            expect(book.repeatReservedBytes, shortTail);
            expect(coordinator.metrics['short_final_piece_hedges'], 1);

            final winner = originalWins ? original : hedge;
            final loser = originalWins ? hedge : original;
            loser.holdStopOnCancel = true;
            winner.deliver();
            await until(() => loser.cancelCalled);
            expect(book.leasePhase(loser.lease), P8PLeasePhase.cancelling);
            expect(coordinator.activeRequestOwners, 1);

            loser.releaseStop();
            expect(await run, isTrue);
            expect(coordinator.activeRequestOwners, 0);
            expect(
              coordinator.metrics['short_final_piece_hedge_wins'] ?? 0,
              originalWins ? 0 : 1,
            );
            expect(book.complete, isTrue);
            expect(await store.completeAndVerified(), isTrue);
          } finally {
            owner.forceStop();
            alternative.forceStop();
            await coordinator.close();
            await run;
          }
        },
      );
    }

    for (final guard in [
      'disabled',
      'ordered writer',
      'non-final piece',
      'full-sized final piece',
      'empty owner',
      'near complete',
      'recent owner progress',
      'insufficient repeat budget',
      'full physical capacity',
      'sparse alternative',
      'only one alternative proof',
      'stale alternative',
    ]) {
      test('preserves the original request with $guard', () async {
        await setup(
          pieces: guard == 'non-final piece' ? 5 : 4,
          lastPieceBytes: guard == 'full-sized final piece' ? chunk : shortTail,
          lookahead: 128,
          physicalSlots: guard == 'full physical capacity' ? 1 : 8,
          positioned: guard != 'ordered writer',
          repeatBudget: guard == 'insufficient repeat budget'
              ? shortTail - 1
              : 2 * chunk,
          enableShortFinalPieceHedge: guard != 'disabled',
        );
        final alternative = await warmAlternative(
          canServeTail: guard != 'sparse alternative',
          secondProof: guard != 'only one alternative proof',
        );
        final proofCount = alternative.tickets.length;
        if (guard == 'stale alternative') now += 650000;
        final owner = await warmOwner(switch (guard) {
          'empty owner' => 0,
          'near complete' => shortTail - 16 * 1024,
          _ => 128 * 1024,
        });
        final request = owner.tickets.last;
        final run = coordinator.run(active: () => true);
        try {
          await advance(300000);
          if (guard == 'recent owner progress') {
            request.received += 128 * 1024;
            coordinator.poll();
          }
          await advance(150000);
          expect(alternative.tickets, hasLength(proofCount));
          expect(book.accepts(request.lease), isTrue);
          expect(book.repeatReservedBytes, 0);
          expect(request.cancelCalled, isFalse);
        } finally {
          await coordinator.close();
          await run;
        }
      });
    }
  });

  for (final scenario in [
    'stalled-peer',
    'original-wins',
    'too-early',
    'custom-delay',
    'moving-peer',
    'one-proof',
    'last-frame',
    'one-credit',
    'cold-alternative',
    'fresh-burst',
    'https-overtaken',
    'https-catching-up',
    'https-no-credit',
    'https-deadline',
  ]) {
    test('prefix recovery evidence: $scenario', () async {
      final http = scenario.startsWith('https-');
      final burst = scenario == 'fresh-burst';
      final cold = scenario == 'cold-alternative';
      final proofs = http || scenario == 'one-proof' || burst ? 1 : 2;
      final pieces = http ? 2 : 9;
      await setup(
        pieces: pieces,
        lastPieceBytes: chunk,
        lookahead: 128,
        hedgeAfter: scenario == 'custom-delay'
            ? const Duration(milliseconds: 1100)
            : const Duration(seconds: 1),
        repeatBudget: scenario == 'https-no-credit'
            ? 0
            : scenario == 'one-credit'
            ? chunk
            : 2 * chunk,
      );
      for (var index = proofs + 1; index < pieces; index++) {
        final lease = book.request(
          index,
          'fixture',
          timeout: const Duration(seconds: 8),
        )!;
        expect(writer.submit(lease, piece(index)), isTrue);
      }
      final release = Completer<void>();
      late void Function(int) progress;
      final origin = _LeadSelectiveSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        http ? 'https' : 'ordinary',
        (index) => index == 0,
        readWithProgress: (_, token, report) async {
          progress = report;
          report(
            http || burst
                ? 65536
                : scenario == 'last-frame'
                ? chunk - 16384
                : 884448,
          );
          await Future.any([
            release.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          report(chunk);
          return piece(0);
        },
      );
      final peer = _ControlledPipelineSource(
        'other',
        writer,
        piece,
        initialProgress: 0,
      );
      coordinator.add(origin, ordinaryPeer: !http);
      coordinator.add(peer, ordinaryPeer: true);
      final original = coordinator.probe(0, origin.id)!;
      if (burst) {
        // An old lookahead becomes writable. The first new burst is inside
        // the 250 ms window, so there is no mature prefix rate yet.
        now = 1000000;
      }
      final run = coordinator.run(active: () => true);
      try {
        for (var i = 0; i < proofs; i++) {
          await until(() => peer.tickets.length > i);
          expect(peer.tickets[i].lease.index, i + 1);
          now += http ? 800000 : 100000;
          peer.tickets[i].deliver();
          await until(
            () =>
                coordinator.activeRequestOwners == 1 ||
                peer.tickets.length > i + 1,
          );
        }
        await until(() => book.readyReservations == pieces - 1);
        if (cold) {
          coordinator.add(
            _LeadSelectiveSource(
              writer,
              (_, _) async => throw StateError('cold origin cannot rescue'),
              'cold',
              (index) => index == 0,
            ),
            ordinaryPeer: true,
          );
        }
        if (http) {
          now = scenario == 'https-deadline' ? 7300000 : 1100000;
          progress(scenario == 'https-catching-up' ? 990000 : 131072);
        } else if (burst) {
          now = 1200000;
          progress(984000);
          coordinator.poll();
          now = 1270000;
        } else {
          now = cold
              ? 1200000
              : scenario == 'too-early'
              ? 499999
              : 600000;
          if (scenario == 'moving-peer') progress(933584);
        }
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        final rescue =
            cold ||
            scenario == 'stalled-peer' ||
            scenario == 'original-wins' ||
            scenario == 'https-overtaken';
        if (rescue) {
          await until(() => peer.tickets.length > proofs);
          final hedge = peer.tickets.last;
          expect(hedge.lease.index, 0);
          expect(book.repeatReservedBytes, chunk);
          expect(coordinator.activeRequestOwners, 2);
          expect(origin.closed, isFalse);
          if (!cold) {
            expect(
              coordinator.metrics[http
                  ? 'https_owner_peer_rescues'
                  : 'stalled_peer_rescues'],
              1,
            );
          }
          if (scenario == 'original-wins') {
            release.complete();
            await original.verified;
            await until(() => hedge.cancelCalled);
          } else {
            hedge.deliver();
          }
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 75));
          expect(peer.tickets.length, proofs);
          expect(book.repeatReservedBytes, 0);
          release.complete();
        }
        expect(original.lease.deadlineMicros, 8000000);
        expect(await run.timeout(const Duration(seconds: 4)), isTrue);
        expect(persisted, List.generate(pieces, (i) => i));
        expect(await store.completeAndVerified(), isTrue);
      } finally {
        if (!release.isCompleted) release.complete();
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final positioned in [true, false]) {
    test('cold Range gets unfinished lead with positioned=$positioned', () async {
      await setup(pieces: 13, lookahead: 128, positioned: positioned);
      final seed = _ControlledPipelineSource(
        'server', writer, piece, initialProgress: 0,
      );
      final http = _ControlledPipelineSource(
        'https', writer, piece, initialProgress: 0,
      );
      coordinator.add(seed);
      final proof = coordinator.probe(0, seed.id)!;
      now = 100000;
      seed.tickets.single.deliver();
      await proof.verified;
      await proof.stopped;
      await writer.idle;
      // The startup probe has already delivered piece 2, leaving a hole at 1.
      final ready = book.request(
        2,
        'server',
        timeout: const Duration(seconds: 8),
      )!;
      expect(writer.submit(ready, piece(2)), isTrue);
      await writer.idle;
      coordinator.add(http);
      final run = coordinator.run(active: () => true);
      try {
        await until(() => http.tickets.isNotEmpty);
        expect(seed.tickets.last.lease.index, 1);
        expect(http.tickets.single.lease.index, positioned ? 10 : 3);
        expect(book.repeatReservedBytes, 0);
      } finally {
        await coordinator.close();
        await run;
      }
    });
  }

  for (final (positioned, extra, withSeed, expected) in [
    (true, 0, false, <int>[8]),
    (true, 1, false, <int>[8, 13]),
    (true, 32, false, <int>[8, 13]),
    (true, 32, true, <int>[11, 18]),
    (false, 0, false, <int>[8, 12]),
  ]) {
    test('peer lead excludes occupied work: positioned=$positioned '
        'extra=$extra seed=$withSeed',
        () async {
      await setup(
        pieces: 13 + extra,
        lastPieceBytes: chunk,
        lookahead: 128,
        positioned: positioned,
      );
      final fast = _ControlledPipelineSource(
        'https', writer, piece, initialProgress: 0,
      );
      final peer = _ControlledPipelineSource(
        'node', writer, piece, initialProgress: 0,
      );
      coordinator.add(fast);
      coordinator.add(peer, ordinaryPeer: true);

      Future<void> prove(_ControlledPipelineSource source, int index, int us) async {
        final request = source.tickets.isEmpty
            ? coordinator.probe(index, source.id)
            : coordinator.prefetchDuringHandoff(index, source.id);
        expect(request, isNotNull);
        now += us;
        source.tickets.last.deliver();
        await request!.verified;
        await request.stopped;
        await writer.idle;
      }

      await prove(fast, 0, 100000);
      await prove(fast, 1, 100000);
      await prove(peer, 2, 300000);
      await prove(peer, 3, 300000);
      if (withSeed) {
        // HTTPS is 3x the peer's rate. A 1.5x seed drains prefix work too.
        final seed = _ControlledPipelineSource(
          'server', writer, piece, initialProgress: 0,
        );
        coordinator.add(seed);
        await prove(seed, 4, 200000);
      }
      final run = coordinator.run(active: () => true);
      try {
        await until(() => peer.tickets.length >= 3);
        // The peer's own outstanding piece cannot keep either faster lane
        // busy. With the seed, the second job needs 11.25 pieces of lead.
        expect(fast.tickets.skip(2), hasLength(2));
        if (!withSeed) {
          expect(fast.tickets.skip(2).map((t) => t.lease.index), [4, 5]);
        }
        expect(peer.tickets.skip(2).map((t) => t.lease.index), expected);
        expect(book.repeatReservedBytes, 0);
        expect(
          coordinator.metrics['tail_queue_limited'],
          positioned && extra < 32 ? 1 : null,
        );
        expect(
          coordinator.activeRequestOwners,
          2 + expected.length + (withSeed ? 1 : 0),
        );
        expect(peer.tickets[2].cancelCalled, isFalse);
        if (positioned && extra == 0) {
          // The fast source refills its two slots and finishes the file
          // around the still-owned hole, without racing the peer for 8.
          for (final index in [4, 5, 6, 7, 9, 10, 11, 12]) {
            await until(() => fast.tickets.any((t) => t.lease.index == index));
            now += 100000;
            fast.tickets.singleWhere((t) => t.lease.index == index).deliver();
          }
          await writer.idle;
          expect(book.persistedPieces, 8);
          expect(book.writtenAheadPieces, 4);
          peer.tickets[2].deliver();
          expect(await run.timeout(const Duration(seconds: 4)), isTrue);
          expect(book.repeatReservedBytes, 0);
          expect(await store.completeAndVerified(), isTrue);
        }
      } finally {
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final (android, writtenAhead) in [
    (false, false),
    (true, false),
    (true, true),
  ]) {
    test('mixed download spaces requests on the same peer '
        '(Android=$android, written ahead=$writtenAhead)', () async {
      await setup(
        pieces: 16,
        lastPieceBytes: chunk,
        lookahead: 128,
        positioned: true,
        androidMixedDownload: android,
      );
      final peer = _ControlledPipelineSource(
        'peer', writer, piece, initialProgress: 0,
        owns: (index) => !writtenAhead || index < 2 || index >= 12,
      );
      final https = _ControlledPipelineSource(
        'https', writer, piece, initialProgress: 0,
      );
      final seed = _ControlledPipelineSource(
        'server', writer, piece, initialProgress: 0,
      );
      coordinator.add(peer, ordinaryPeer: true);
      coordinator.add(https);
      coordinator.add(seed);

      for (final (index, source, sampleMicros) in [
        (0, peer, 50000),
        (1, peer, 50000),
        (2, https, 190000),
        (3, seed, 190000),
      ]) {
        final request = index == 1
            ? coordinator.prefetchDuringHandoff(index, source.id)!
            : coordinator.probe(index, source.id)!;
        now += sampleMicros;
        source.tickets.last.deliver();
        await request.verified;
        await request.stopped;
        await writer.idle;
      }
      if (writtenAhead) {
        expect(coordinator.prefetchDuringHandoff(12, peer.id), isNotNull);
        for (var index = 5; index < 12; index++) {
          final lease = book.request(
            index, 'fixture', timeout: const Duration(seconds: 8),
          )!;
          expect(writer.submit(lease, piece(index)), isTrue);
        }
        await writer.idle;
        expect(book.persistedPieces, 4);
        expect(book.writtenAheadPieces, 7);
      }
      final run = coordinator.run(active: () => true);
      try {
        await until(() => peer.tickets.length == 4);
        final expected = writtenAhead ? [12, 15] : [4, android ? 7 : 5];
        expect(peer.tickets.skip(2).map((ticket) => ticket.lease.index), expected);
        expect(coordinator.metrics['android_peer_lead_limited'], android ? 1 : null);
        expect(book.repeatReservedBytes, 0);
      } finally {
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final (credits, androidDrain) in [(1, false), (2, false), (2, true)]) {
    test('prefix race preserves RTC sibling retry '
        '(credits=$credits, Android drain=$androidDrain)', () async {
      await setup(
        pieces: 4,
        lastPieceBytes: chunk,
        lookahead: 128,
        repeatBudget: credits * chunk,
        positioned: true,
        androidMixedDownload: androidDrain,
      );
      final peer = _ControlledPipelineSource(
        'node', writer, piece, initialProgress: 0,
      );
      coordinator.add(peer, ordinaryPeer: true);
      final first = coordinator.probe(0, peer.id)!;
      now = 100000;
      peer.tickets.single.deliver();
      await first.verified;
      await first.stopped;
      final second = coordinator.prefetchDuringHandoff(1, peer.id)!;
      now += 100000;
      peer.tickets.last.deliver();
      await second.verified;
      await second.stopped;
      final run = coordinator.run(active: () => true);
      final ranges = <int>[];
      try {
        await until(() => peer.tickets.length == 4);
        final prefix = peer.tickets[2], sibling = peer.tickets[3];
        expect([prefix.lease.index, sibling.lease.index], [2, 3]);
        coordinator.add(_LeadSelectiveSource(
          writer,
          (index, _) async {
            ranges.add(index);
            return piece(index);
          },
          'https',
          (index) => index == 2 || index == 3,
        ));
        await Future<void>.delayed(const Duration(milliseconds: 60));
        prefix.holdStopOnCancel = true;
        now += 1500000;
        coordinator.sourceCapacityChanged();
        if (credits == 1) {
          await Future<void>.delayed(const Duration(milliseconds: 75));
          expect(ranges, isEmpty);
          expect(book.repeatReservedBytes, 0);
          // Once the sibling is safe, spending the last credit is legal.
          sibling.deliver();
        }
        await until(() => prefix.cancelCalled);
        expect(ranges, [2]);
        expect(book.repeatReservedBytes, chunk);
        if (credits == 2) {
          // The losing cancel goes unacknowledged. Closing its physical
          // transport also removes the sibling, which HTTPS must re-request.
          // Even observed late frames cannot pin this uncovered sibling.
          prefix.drainingAfterCancel = androidDrain;
          now += const Duration(seconds: 1).inMicroseconds;
          coordinator.poll();
          expect(peer.closed, isTrue);
        }
        prefix.releaseStop();
        expect(await run.timeout(const Duration(seconds: 4)), isTrue);
        expect(ranges, credits == 2 ? [2, 3] : [2]);
        expect(await store.completeAndVerified(), isTrue);
        expect(book.repeatReservedBytes, credits * chunk);
        expect(coordinator.activeRequestOwners, 0);
      } finally {
        peer.forceStop();
        await coordinator.close();
        await run;
      }
    });
  }

  test('verified ranges cover the blocked sibling while the RTC loser drains', () async {
    await setup(pieces: 12, lastPieceBytes: chunk, lookahead: 128, positioned: true);
    final peer = _ControlledPipelineSource(
      'node', writer, piece, initialProgress: 0,
    );
    coordinator.add(peer, ordinaryPeer: true);
    final proof = coordinator.probe(0, peer.id)!;
    now += 100000;
    peer.tickets.single.deliver();
    await proof.verified;
    await proof.stopped;
    final next = coordinator.prefetchDuringHandoff(1, peer.id)!;
    now += 100000;
    peer.tickets.last.deliver();
    await next.verified;
    await next.stopped;
    final run = coordinator.run(active: () => true);
    final releaseRange = Completer<void>();
    try {
      await until(() => peer.tickets.length == 4);
      final loser = peer.tickets[2], sibling = peer.tickets[3];
      expect([loser.lease.index, sibling.lease.index], [2, 3]);
      loser.holdStopOnCancel = true;
      var allowLater = false;
      final ranges = <int>[];
      final firstPrefixSeen = Completer<void>();
      final nextPrefixSeen = Completer<void>();
      coordinator.add(_LeadSelectiveSource(
        writer, (_, _) async => throw StateError('expected Range body'), 'https',
        (index) {
          if (index == 2 && !firstPrefixSeen.isCompleted) {
            firstPrefixSeen.complete();
          }
          if (index == 3 && book.persistedPieces == 3 && !nextPrefixSeen.isCompleted) {
            nextPrefixSeen.complete();
          }
          return index == 2 || allowLater && index >= 3;
        },
        readWithProgress: (index, _, report) async {
          ranges.add(index);
          if (index == 3) await releaseRange.future;
          now += 10000;
          report(chunk);
          return piece(index);
        },
      ));
      await firstPrefixSeen.future.timeout(const Duration(seconds: 4));
      now += 1500000;
      coordinator.sourceCapacityChanged();
      await until(() => loser.cancelCalled && book.persistedPieces == 3);
      expect(book.repeatReservedBytes, chunk);
      coordinator.sourceCapacityChanged();
      await nextPrefixSeen.future.timeout(const Duration(seconds: 4));
      now += 50000;
      allowLater = true;
      coordinator.sourceCapacityChanged();
      await until(() => book.writtenAheadPieces == 8);
      expect(ranges, isNot(contains(3)));
      expect(sibling.cancelCalled, isFalse);
      now += 500000;
      coordinator.sourceCapacityChanged();
      await until(() => ranges.contains(3));
      expect(ranges.where((i) => i == 3), hasLength(1));
      expect(coordinator.metrics['draining_sibling_https_rescues'], 1);
      expect(coordinator.metrics['peak_physical_requests'], lessThanOrEqualTo(8));
      expect(book.repeatReservedBytes, 2 * chunk);
      expect(loser.stopped.isCompleted, isFalse);
      expect(peer.closed, isFalse);
      releaseRange.complete();
      loser.releaseStop();
      expect(await run, isTrue);
      expect(await store.completeAndVerified(), isTrue);
    } finally {
      if (!releaseRange.isCompleted) releaseRange.complete();
      peer.forceStop();
      await coordinator.close();
      await run;
    }
    expect(coordinator.activeRequestOwners, 0);
  });

  for (final scenario in [
    'network range',
    'ordinary peer',
    'peer with an uncovered piece',
    'cached winner',
    'last gap with recent ranges',
    'last gap with stale ranges',
    'disabled',
  ]) {
    test('draining peer hands off its next hole with $scenario', () async {
      final uncoveredPiece = scenario == 'peer with an uncovered piece';
      final lastGap = scenario.startsWith('last gap');
      final staleRanges = scenario == 'last gap with stale ranges';
      final usePeer = scenario == 'ordinary peer' || uncoveredPiece;
      await setup(
        pieces: uncoveredPiece ? 9 : 8,
        lastPieceBytes: chunk,
        physicalSlots: 4,
        lookahead: 128,
        positioned: true,
        androidMixedDownload: scenario != 'disabled',
      );
      final owner = _ControlledPipelineSource(
        'owner', writer, piece, initialProgress: 0, owns: (i) => i < 4,
      );
      coordinator.add(owner, ordinaryPeer: true);
      for (final i in [0, 1]) {
        final request = i == 0
            ? coordinator.probe(i, owner.id)!
            : coordinator.prefetchDuringHandoff(i, owner.id)!;
        now += 100000;
        owner.tickets.last.deliver();
        await request.verified;
        await request.stopped;
      }
      // Verified pieces from a third source create pressure without counting
      // as samples from the source that wins the first race.
      for (var i = usePeer ? 6 : 5; i < 8; i++) {
        final lease = book.request(
          i, 'fixture', timeout: const Duration(seconds: 8),
        )!;
        expect(writer.submit(lease, piece(i)), isTrue);
      }
      await writer.idle;
      final run = coordinator.run(active: () => true);
      final releaseRange = Completer<void>();
      _ControlledPipelineSource? backupPeer;
      try {
        await until(() => owner.tickets.length == 4);
        final loser = owner.tickets[2], sibling = owner.tickets[3];
        expect([loser.lease.index, sibling.lease.index], [2, 3]);
        loser.holdStopOnCancel = true;
        var allowLater = false;
        var prefixSeen = -1, prefixSeenAt = -1;
        bool serves(int index) {
          if (index == book.persistedPieces) {
            prefixSeen = index;
            prefixSeenAt = now;
          }
          return index == 2 ||
              index == 3 ||
              (usePeer && index == 5) ||
              (allowLater && (index == 4 || (uncoveredPiece && index == 8)));
        }

        final ranges = <int>[];
        if (usePeer) {
          final peer = _ControlledPipelineSource(
            'backup', writer, piece, initialProgress: 0, owns: serves,
          );
          backupPeer = peer;
          coordinator.add(peer, ordinaryPeer: true);
          final warmup = coordinator.probe(5, peer.id)!;
          now += 10000;
          peer.tickets.single.deliver();
          await warmup.verified;
          await warmup.stopped;
        } else {
          coordinator.add(_LeadSelectiveSource(
            writer, (_, _) async => throw StateError('expected Range reader'),
            'https', serves,
            mayReadLocalCache: true,
            readWithProgress: (i, _, report) async {
              ranges.add(i);
              if (i == 3) await releaseRange.future;
              now += 10000;
              if (i != 2 || scenario != 'cached winner') report(chunk);
              return piece(i);
            },
          ));
        }
        final peer = backupPeer;
        Future<void> deliverPeer(int index) async {
          if (peer == null) return;
          await until(() => peer.tickets.any((t) => t.lease.index == index));
          now += 10000;
          peer.tickets.singleWhere((t) => t.lease.index == index).deliver();
        }

        await until(() => prefixSeen == 2);
        if (lastGap) {
          now += staleRanges ? 100000 : 750000;
          allowLater = true;
          coordinator.sourceCapacityChanged();
          await until(() => ranges.contains(4) && book.writtenAheadPieces == 4);
        }
        now += lastGap && !staleRanges ? 500000 : 1500000;
        coordinator.sourceCapacityChanged();
        await deliverPeer(2);
        await until(() => loser.cancelCalled && prefixSeen == 3);
        final blockedAt = now;
        now += 50000;
        allowLater = true;
        coordinator.sourceCapacityChanged();
        await deliverPeer(4);
        await until(() => book.writtenAheadPieces == 4);
        if (uncoveredPiece) {
          await until(() => peer!.tickets.any((t) => t.lease.index == 8));
        }
        int handoffs() => peer == null
            ? ranges.where((i) => i == 3).length
            : peer.tickets.where((t) => t.lease.index == 3).length;

        now = blockedAt + 249999;
        coordinator.sourceCapacityChanged();
        await until(() => prefixSeenAt == now);
        expect(handoffs(), 0);
        expect(book.repeatReservedBytes, chunk);
        now = blockedAt + 300000;
        coordinator.sourceCapacityChanged();
        if (scenario == 'cached winner' ||
            scenario == 'disabled' ||
            staleRanges ||
            uncoveredPiece) {
          await until(() => prefixSeenAt == now);
          expect(handoffs(), 0);
          expect(book.repeatReservedBytes, chunk);
          sibling.deliver();
          if (uncoveredPiece) await deliverPeer(8);
        } else {
          await until(() => handoffs() == 1);
          final metric = usePeer
              ? 'draining_sibling_peer_rescues'
              : 'draining_sibling_https_rescues';
          expect(coordinator.metrics[metric], 1);
          expect(book.repeatReservedBytes, 2 * chunk);
          expect(book.accepts(sibling.lease), isTrue);
          expect(loser.stopped.isCompleted, isFalse);
          expect(owner.closed, isFalse);
          releaseRange.complete();
          await deliverPeer(3);
        }
        loser.releaseStop();
        expect(await run.timeout(const Duration(seconds: 4)), isTrue);
        expect(await store.completeAndVerified(), isTrue);
        expect(coordinator.activeRequestOwners, 0);
      } finally {
        if (!releaseRange.isCompleted) releaseRange.complete();
        backupPeer?.forceStop();
        owner.forceStop();
        await coordinator.close();
        await run;
      }
    });
  }

  test('full window keeps the only prefix when no retry is affordable', () async {
    await setup(
      pieces: 2,
      lastPieceBytes: chunk,
      lookahead: 128,
      physicalSlots: 1,
      repeatBudget: 0,
    );
    final owner = _ControlledPipelineSource(
      'owner', writer, piece, initialProgress: chunk ~/ 2,
    );
    final other = _ControlledPipelineSource(
      'other', writer, piece, initialProgress: 0,
    );
    coordinator.add(owner, ordinaryPeer: true);
    coordinator.add(other, ordinaryPeer: true);
    final proof = coordinator.probe(1, other.id)!;
    now = 100000;
    other.tickets.single.deliver();
    await proof.verified;
    await proof.stopped;
    expect(coordinator.probe(0, owner.id), isNotNull);
    final run = coordinator.run(active: () => true);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      now += 1200000;
      coordinator.sourceCapacityChanged();
      await Future<void>.delayed(const Duration(milliseconds: 75));
      expect(owner.tickets.single.cancelCalled, isFalse);
      expect(coordinator.activeRequestOwners, 1);
      expect(book.repeatReservedBytes, 0);
      owner.tickets.single.deliver();
      expect(await run.timeout(const Duration(seconds: 4)), isTrue);
      expect(persisted, [0, 1]);
      expect(await store.completeAndVerified(), isTrue);
    } finally {
      await coordinator.close();
      await run;
    }
  });

  for (final scenario in [
    'positioned',
    'ordered',
    'one-credit',
    'last-frame',
    'accelerating',
  ]) {
    test('released slot can race an overtaken seed: $scenario', () async {
      await setup(
        pieces: 5,
        lastPieceBytes: chunk,
        lookahead: 128,
        physicalSlots: 3,
        positioned: scenario != 'ordered',
        repeatBudget: scenario == 'one-credit' ? chunk : 2 * chunk,
      );
      final releaseSeed = Completer<void>();
      final releaseHeld = Completer<void>();
      final releases = List.generate(4, (_) => Completer<void>());
      final started = <int>[];
      late void Function(int) seedProgress;
      final seed = _LeadSelectiveSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        'server',
        (index) => index == 0,
        readWithProgress: (index, token, report) async {
          seedProgress = report;
          report(scenario == 'last-frame' ? chunk - 8192 : chunk ~/ 4);
          await Future.any([
            releaseSeed.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        },
      );
      coordinator.add(seed);
      final original = coordinator.probe(0, seed.id)!;
      final fast = _LeadSelectiveSource(
        writer,
        (index, token) async {
          started.add(index);
          await Future.any([
            releases[index].future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        },
        'peer',
        (index) => index < 4,
        capacityLimit: 1,
      );
      coordinator.add(fast, ordinaryPeer: true);
      final run = coordinator.run(active: () => true);
      try {
        for (final index in [1, 2]) {
          await until(() => started.contains(index));
          now += 100000;
          releases[index].complete();
        }
        await until(() => started.contains(3));
        final held = _LeadSelectiveSource(
          writer,
          (index, _) async {
            await releaseHeld.future;
            return piece(index);
          },
          'held',
          (index) => index == 4,
        );
        coordinator.add(held);
        expect(coordinator.probe(4, held.id), isNotNull);
        if (scenario == 'accelerating') {
          now = 750000;
          seedProgress(chunk ~/ 3);
          coordinator.poll();
        }
        now = 790000;
        if (scenario == 'accelerating') seedProgress(chunk * 2 ~/ 3);
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        expect(coordinator.activeRequestOwners, 3);
        expect(book.repeatReservedBytes, 0);
        expect(book.leasePhase(original.lease), P8PLeasePhase.active);

        releases[3].complete(); // Let the peer yield its own slot.
        if (scenario == 'positioned') {
          await until(() => started.contains(0));
          expect(coordinator.metrics['overtaken_seed_rescues'], 1);
          expect(book.repeatReservedBytes, chunk);
          expect(coordinator.activeRequestOwners, 3);
          expect(book.leasePhase(original.lease), P8PLeasePhase.active);
          releases[0].complete();
          await until(() => book.persistedPieces >= 4);
        } else {
          await until(() => coordinator.activeRequestOwners == 2);
          await Future<void>.delayed(const Duration(milliseconds: 40));
          expect(started, [1, 2, 3]);
          expect(book.repeatReservedBytes, 0);
        }
      } finally {
        for (final gate in [releaseSeed, releaseHeld, ...releases]) {
          if (!gate.isCompleted) gate.complete();
        }
        await run;
      }
      expect(await run, isTrue);
      expect(coordinator.metrics['peak_physical_requests'], 3);
      expect(await store.completeAndVerified(), isTrue);
    });
  }

  for (final (ordinary, cachedSecond, peerRescue, credit) in [
    (false, false, false, 2),
    (false, true, false, 2),
    (true, false, true, 2),
    (true, true, true, 2),
    (true, false, false, 2),
    (true, false, true, 1),
  ]) {
    test(
      'moving RTC prefix, peer=$ordinary cached=$cachedSecond '
      'peer rescue=$peerRescue credits=$credit',
      () async {
        await setup(
          pieces: 3,
          lastPieceBytes: chunk,
          lookahead: 128,
          positioned: ordinary,
          enableOvertakenPeerHttpsRescue: peerRescue,
          repeatBudget: credit * chunk,
        );
        final sourceId = ordinary ? 'ordinary-peer' : 'server';
        final releaseOwner = Completer<void>();
        late void Function(int) ownerProgress;
        final owner = _LeadSelectiveSource(
          writer,
          (_, _) async => throw StateError('use progress reader'),
          sourceId,
          (index) => index == 0,
          readWithProgress: (index, token, report) async {
            ownerProgress = report;
            await Future.any([
              releaseOwner.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            return piece(index);
          },
        );
        coordinator.add(owner, ordinaryPeer: ordinary);
        expect(coordinator.probe(0, sourceId), isNotNull);
        final releases = {1: Completer<void>(), 2: Completer<void>()};
        final started = <int>[];
        coordinator.add(
          _LeadSelectiveSource(
            writer,
            (_, _) async => throw StateError('use progress reader'),
            'https',
            (_) => true,
            capacityLimit: 1,
            mayReadLocalCache: true,
            readWithProgress: (index, token, report) async {
              started.add(index);
              if (index != 0) await releases[index]!.future;
              if (index != 2 || !cachedSecond) report(chunk);
              return piece(index);
            },
          ),
          diagnosticAlias: 'https',
        );
        final run = coordinator.run(active: () => true);
        try {
          for (final index in [1, 2]) {
            await until(() => started.contains(index));
            now += 100000;
            releases[index]!.complete();
          }
          await until(() => book.verifiedPendingPieces == 2);
          for (final (time, bytes) in [
            (300000, 32768),
            (850000, 65536),
            (1100000, 98304),
          ]) {
            now = time;
            ownerProgress(bytes);
            coordinator.poll();
            coordinator.sourceCapacityChanged();
            await Future<void>.delayed(const Duration(milliseconds: 30));
          }
          if (cachedSecond || (ordinary && (!peerRescue || credit < 2))) {
            expect(started, [1, 2]);
            expect(book.repeatReservedBytes, 0);
          } else {
            await until(() => started.contains(0));
            final counter = ordinary
                ? 'moving_peer_https_rescues'
                : 'moving_seed_https_rescues';
            expect(coordinator.metrics[counter], 1);
            expect(book.repeatReservedBytes, chunk);
          }
        } finally {
          releaseOwner.complete();
          for (final release in releases.values) {
            if (!release.isCompleted) release.complete();
          }
          expect(await run, isTrue);
        }
        expect(persisted, [0, 1, 2]);
        expect(await store.completeAndVerified(), isTrue);
      },
    );
  }

  for (final scenario in [
    'two network ranges',
    'original wins the race',
    'tail stalls after the first burst',
    'tail never sent a body',
    'cached second range',
    'owner accelerates',
    'owner on first trial',
    'below window pressure',
    'only one retry',
    'Windows timing',
  ]) {
    test('moving ordinary prefix at the half-second boundary: $scenario', () async {
      final tailStall = scenario == 'tail stalls after the first burst';
      final noBody = scenario == 'tail never sent a body';
      await setup(
        pieces: 4,
        lastPieceBytes: chunk,
        lookahead: 128,
        physicalSlots: scenario == 'below window pressure' ? 4 : 3,
        positioned: true,
        repeatBudget: scenario == 'only one retry' ? chunk : 2 * chunk,
        androidMixedDownload: scenario != 'Windows timing',
        enableOvertakenPeerHttpsRescue: scenario == 'Windows timing',
      );
      final owner = _ControlledPipelineSource(
        'peer', writer, piece, initialProgress: 0,
        owns: (index) => index == 0 || index == 3,
      );
      coordinator.add(owner, ordinaryPeer: true);
      final P8PSourceRequest original;
      if (scenario == 'owner on first trial') {
        final ahead = book.request(3, 'fixture', timeout: const Duration(seconds: 8))!;
        expect(writer.submit(ahead, piece(3)), isTrue);
        await writer.idle;
        original = coordinator.probe(0, owner.id)!;
      } else {
        final proof = coordinator.probe(3, owner.id)!;
        now += 75000;
        owner.tickets.single.deliver();
        await proof.verified;
        await proof.stopped;
        await writer.idle;
        original = coordinator.prefetchDuringHandoff(0, owner.id)!;
      }
      final ticket = owner.tickets.last;
      final prefixStart = now;
      final ranges = <int>[];
      final release = List.generate(3, (_) => Completer<void>());
      var checkedAt = -1;
      coordinator.add(_LeadSelectiveSource(
        writer, (_, _) async => throw StateError('expected Range reader'), 'https',
        (index) {
          if (index == 0) checkedAt = now;
          return index < 3;
        },
        capacityLimit: 1,
        mayReadLocalCache: true,
        readWithProgress: (index, _, report) async {
          ranges.add(index);
          await release[index].future;
          if (index != 2 || scenario != 'cached second range') report(chunk);
          return piece(index);
        },
      ));
      final run = coordinator.run(active: () => true);
      try {
        for (final index in [1, 2]) {
          await until(() => ranges.contains(index));
          if (index == 1 && tailStall) {
            now = prefixStart + 1000;
            ticket.received = 32768;
            coordinator.poll();
          }
          now += 100000;
          release[index].complete();
        }
        await until(() => book.writtenAheadPieces == 3);
        // Give the original two slow, positive increments. A later fast
        // increment must be allowed to supersede its measured average.
        if (!tailStall && !noBody) {
          now = prefixStart + 300000;
          ticket.received = 32768;
          coordinator.poll();
          now = prefixStart + 498000;
          ticket.received = 65536;
          coordinator.poll();
        }
        final hedgeAt = prefixStart + (tailStall ? 501000 : 500000);
        now = hedgeAt - 1;
        coordinator.sourceCapacityChanged();
        await until(() => checkedAt == now);
        expect(ranges, [1, 2]);
        expect(book.repeatReservedBytes, 0);
        now = hedgeAt;
        if (scenario == 'owner accelerates') ticket.received = 400000;
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        if (scenario == 'two network ranges' ||
            scenario == 'original wins the race' ||
            tailStall) {
          await until(() => ranges.contains(0));
          expect(ranges, [1, 2, 0]);
          expect(coordinator.metrics['moving_peer_https_rescues'], 1);
          expect(book.repeatReservedBytes, chunk);
          expect(book.accepts(original.lease), isTrue);
          if (scenario == 'original wins the race') ticket.deliver();
          release[0].complete();
        } else {
          await until(() => checkedAt == now);
          expect(ranges, [1, 2]);
          expect(book.repeatReservedBytes, 0);
          ticket.deliver();
        }
        expect(await run.timeout(const Duration(seconds: 4)), isTrue);
        expect(
          coordinator.metrics['moving_peer_https_wins'] ?? 0,
          scenario == 'two network ranges' || tailStall ? 1 : 0,
        );
        expect(await store.completeAndVerified(), isTrue);
        expect(coordinator.activeRequestOwners, 0);
      } finally {
        for (final gate in release) {
          if (!gate.isCompleted) gate.complete();
        }
        owner.forceStop();
        await coordinator.close();
        await run;
      }
    });
  }

  for (final scenario in [
    'proven-fast',
    'near-complete',
    'unproven-alternative',
    'no-physical-slot',
    'no-retry-credit',
    'slow-alternative',
    'stale-proof',
    'cached-proof',
    'queued-then-accelerating',
    'accelerating-inside-window',
    'no-own-later-proof',
    'own-proof-before-prefix',
    'own-proof-during-prefix-handoff',
    'own-proof-before-prefix-handoff-window',
    'peer-proof-during-prefix-handoff',
    'cached-proof-during-prefix-handoff',
  ]) {
    test('prefix ETA rescue preserves bounded work: $scenario', () async {
      await setup(
        pieces: 8,
        lastPieceBytes: chunk,
        lookahead: 128,
        repeatBudget: scenario == 'no-retry-credit' ? 0 : 2 * chunk,
        physicalSlots: scenario == 'no-physical-slot' ? 1 : 8,
      );
      final proofReleased = Completer<void>();
      final continuationReleased = Completer<void>();
      var continuationStarted = false;
      final fastCalls = <int>[];
      var allowFastPrefix = false;
      var warming = true;
      final ownProofBeforePrefix = scenario == 'own-proof-before-prefix';
      final recentHandoff = scenario == 'own-proof-during-prefix-handoff';
      final staleHandoff =
          scenario == 'own-proof-before-prefix-handoff-window';
      final peerHandoff = scenario == 'peer-proof-during-prefix-handoff';
      final cachedHandoff = scenario == 'cached-proof-during-prefix-handoff';
      final prefixIndex =
          recentHandoff || staleHandoff || peerHandoff || cachedHandoff ? 1 : 0;
      final nextIndex = prefixIndex + 1;
      final slowId = peerHandoff ? 'ordinary-fixture' : 'server';
      final warmFirstIndex = ownProofBeforePrefix ? 3 : 5;
      final warmReleased = <int, Completer<void>>{
        warmFirstIndex: Completer<void>(),
        6: Completer<void>(),
      };
      final warmStarted = <int>{};
      final ownLaterReleased = Completer<void>();
      var ownLaterStarted = false;
      var prefixStarted = false;
      late void Function(int) seedProgress;
      final fast = _LeadSelectiveSource(
        writer,
        (_, _) async => throw StateError('use actual range progress'),
        'https',
        (index) => index == 4 || index == prefixIndex && allowFastPrefix,
        readWithProgress: (index, token, report) async {
          fastCalls.add(index);
          if (index == 4) {
            await Future.any([
              proofReleased.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
          }
          if (index != 4 || scenario != 'cached-proof' && !cachedHandoff) {
            report(chunk);
          }
          return piece(index);
        },
      );
      coordinator.add(fast, diagnosticAlias: 'https');
      final proofMicros = scenario == 'slow-alternative'
          ? 700000
          : scenario == 'queued-then-accelerating' ||
                scenario == 'accelerating-inside-window'
          ? 200000
          : 100000;
      if (scenario == 'unproven-alternative') {
        // Ready work establishes a blocked writer, not another origin's rate.
        final fixture = book.request(
          4,
          'fixture',
          timeout: const Duration(seconds: 8),
        )!;
        expect(writer.submit(fixture, piece(4)), true);
        now = proofMicros;
      } else {
        final proof = coordinator.probe(4, 'https')!;
        await until(() => fastCalls.contains(4));
        now = proofMicros;
        proofReleased.complete();
        await proof.verified;
        await proof.stopped;
        await until(
          () => coordinator.metrics['source_https_verified_bytes'] == chunk,
        );
      }
      expect(book.readyReservations, 1);
      expect(book.persistedPieces, 0);
      if (scenario == 'stale-proof') now = 11000000;
      final slow = _LeadSelectiveSource(
        writer,
        (_, _) async => throw StateError('use isolated prefix body progress'),
        slowId,
        (index) => warming
            ? index == warmFirstIndex || index == 6
            : index == prefixIndex ||
                  !ownProofBeforePrefix && index == 3 ||
                  (scenario == 'proven-fast' || recentHandoff) &&
                      index == nextIndex &&
                      book.persistedPieces > prefixIndex,
        readWithProgress: (index, token, report) async {
          if (warming) {
            warmStarted.add(index);
            await Future.any([
              warmReleased[index]!.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            report(chunk);
            return piece(index);
          }
          if (index == 3) {
            ownLaterStarted = true;
            await Future.any([
              ownLaterReleased.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            report(chunk);
            return piece(index);
          }
          if (index == nextIndex) {
            continuationStarted = true;
            await Future.any([
              continuationReleased.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            report(chunk);
            return piece(index);
          }
          prefixStarted = true;
          allowFastPrefix = true;
          seedProgress = report;
          report(65536);
          await token.whenCancel;
          throw P8PLeaseCancelled();
        },
      );
      coordinator.add(slow, diagnosticAlias: 'seed', ordinaryPeer: peerHandoff);
      // Warm the actual origin with two independently SHA-verified pieces.
      // The second uses the existing one-request handoff API; no fake source
      // goodput, private state mutation or extra physical allowance is used.
      final firstWarm = coordinator.probe(warmFirstIndex, slowId)!;
      await until(() => warmStarted.contains(warmFirstIndex));
      now += 1000000;
      warmReleased[warmFirstIndex]!.complete();
      await firstWarm.verified;
      await firstWarm.stopped;
      await until(() => coordinator.metrics['source_seed_verified_bytes'] == chunk);
      final secondWarm = coordinator.prefetchDuringHandoff(6, slowId)!;
      await until(() => warmStarted.contains(6));
      now += 1000000;
      warmReleased[6]!.complete();
      await secondWarm.verified;
      await secondWarm.stopped;
      await until(() => coordinator.metrics['source_seed_verified_bytes'] == 2 * chunk);
      warming = false;
      now += 1; // Old far proofs are strictly earlier than prefix ownership.
      final started = now;
      final preceding = prefixIndex == 0
          ? null
          : book.request(0, 'fixture', timeout: const Duration(seconds: 8))!;
      var active = true;
      final run = coordinator.run(active: () => active);
      await until(() => prefixStarted);
      final prefixLease = book.diagnosticReservations
          .singleWhere((reservation) => reservation.lease.index == prefixIndex)
          .lease;
      expect(prefixLease.deadlineMicros - started, 8000000);
      try {
        // The first pass starts the writable-prefix clock. The next pass is
        // still inside the existing one-second minimum request age.
        await Future<void>.delayed(const Duration(milliseconds: 40));
        final ownLaterAfterPrefix = scenario != 'no-own-later-proof' &&
            !ownProofBeforePrefix && scenario != 'no-physical-slot';
        if (ownLaterAfterPrefix) {
          await until(() => ownLaterStarted);
          now = started + 100000;
          ownLaterReleased.complete();
          await until(() => coordinator.metrics['source_seed_verified_bytes'] == 3 * chunk);
        }
        if (preceding != null) {
          // The same seed verified piece 3 while it already held piece 1.
          // Piece 1 only blocks ordered writes once piece 0 is committed.
          now += staleHandoff ? 400000 : 100000;
          expect(writer.submit(preceding, piece(0)), true);
          await until(() => book.persistedPieces == prefixIndex);
          coordinator.sourceCapacityChanged();
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
        final accelerating = scenario == 'queued-then-accelerating';
        now = started + 850000;
        seedProgress(accelerating ? 131072 : 98304);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        now = started + 999999;
        seedProgress(accelerating ? 400000 : 131072);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(fastCalls.contains(prefixIndex), false);
        expect(book.repeatReservedBytes, 0);
        expect(book.readyReservations, ownLaterAfterPrefix ? 4 : 3);
        now = started +
            (scenario == 'accelerating-inside-window' ? 1050000 : 1100000);
        seedProgress(
          scenario == 'near-complete'
              ? chunk - 16384
              : accelerating || scenario == 'accelerating-inside-window'
              ? 638768
              : 196608,
        );
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final expectedRescue = scenario == 'proven-fast' || recentHandoff;
        expect(
          fastCalls.contains(prefixIndex),
          expectedRescue,
          reason:
              'A moving writable prefix must price a recent verified faster '
              'alternative before eight buffers accumulate, while preserving '
              'near-tail, proof, physical ownership and repeat-credit guards.',
        );
        if (expectedRescue) {
          await until(() => book.persistedPieces == nextIndex);
          expect(coordinator.metrics['prefix_eta_rescues'], 1);
          expect(book.repeatReservedBytes, chunk);
          expect(coordinator.metrics['source_seed_cancelled'], 1);
          expect(prefixLease.deadlineMicros - started, 8000000);
          // Keep the task live with real further work from the same source.
          await until(() => continuationStarted);
          expect(slow.closed, false);
          expect(coordinator.metrics['source_seed_failures'] ?? 0, 0);
          continuationReleased.complete();
          await until(() => book.persistedPieces > nextIndex);
          expect(coordinator.metrics['source_seed_verified_bytes'], 4 * chunk);
        } else {
          expect(book.persistedPieces, prefixIndex);
          expect(coordinator.metrics['prefix_eta_rescues'] ?? 0, 0);
          expect(coordinator.metrics['source_seed_cancelled'] ?? 0, 0);
          expect(book.repeatReservedBytes, 0);
          expect(coordinator.activeRequestOwners, scenario == 'no-own-later-proof' ? 2 : 1);
        }
        expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
        expect(book.reservations, lessThanOrEqualTo(32));
        expect(book.repeatReservedBytes, lessThanOrEqualTo(2 * chunk));
      } finally {
        active = false;
        if (!proofReleased.isCompleted) proofReleased.complete();
        if (!continuationReleased.isCompleted) continuationReleased.complete();
        if (!ownLaterReleased.isCompleted) ownLaterReleased.complete();
        for (final gate in warmReleased.values) {
          if (!gate.isCompleted) gate.complete();
        }
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final scenario in [
    'near-complete-finishes',
    'queued-then-accelerating-finishes',
    'moving-slow-rescued',
    'near-complete-then-stalled-rescued',
    'accelerating-inside-window-finishes',
    'near-complete-slow-trickle-rescued',
  ]) {
    test('queue pressure preserves useful owner work: $scenario', () async {
      await setup(pieces: 16, lastPieceBytes: chunk, lookahead: 128);
      final proofGate = Completer<void>();
      final prefixGate = Completer<void>();
      final fastCalls = <int>[];
      late void Function(int) prefixProgress;
      final fast = _LeadSelectiveSource(
        writer,
        (_, _) async => throw StateError('actual range progress required'),
        'https',
        (index) => index == 0 || index == 8,
        readWithProgress: (index, token, report) async {
          fastCalls.add(index);
          if (index == 8) {
            await Future.any([
              proofGate.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
          }
          report(chunk);
          return piece(index);
        },
      );
      coordinator.add(fast, diagnosticAlias: 'https');
      // One real whole Range establishes 1 MiB / 200 ms, not cache progress.
      final proof = coordinator.probe(8, 'https')!;
      await until(() => fastCalls.contains(8));
      now = 200000;
      proofGate.complete();
      await proof.verified;
      await proof.stopped;
      await until(
        () => coordinator.metrics['source_https_verified_bytes'] == chunk,
      );
      // Seven independent valid later buffers create the original pressure
      // threshold. They establish blocked ordered writes, never HTTPS rate.
      for (var index = 1; index < 8; index++) {
        final ready = book.request(
          index,
          'fixture',
          timeout: const Duration(seconds: 8),
        )!;
        expect(writer.submit(ready, piece(index)), true);
      }
      expect(book.readyReservations, 8);
      final started = now;
      final owner = _LeadSelectiveSource(
        writer,
        (_, _) async => throw StateError('actual owner progress required'),
        'origin-seed',
        (index) => index == 0,
        readWithProgress: (_, token, report) async {
          prefixProgress = report;
          report(65536);
          await Future.any([
            prefixGate.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          report(chunk);
          return piece(0);
        },
      );
      coordinator.add(owner, diagnosticAlias: 'seed');
      final prefix = coordinator.probe(0, 'origin-seed')!;
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        final movingSlow = scenario == 'moving-slow-rescued';
        final accelerating = scenario == 'queued-then-accelerating-finishes';
        now = started + 850000;
        prefixProgress(accelerating ? 131072 : 98304);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 30));
        now = started + 999999;
        prefixProgress(accelerating ? 400000 : 131072);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(fastCalls.contains(0), false);
        expect(book.repeatReservedBytes, 0);
        now = started +
            (scenario == 'accelerating-inside-window-finishes'
                ? 1050000
                : 1100000);
        prefixProgress(
          movingSlow
              ? 196608
              : accelerating || scenario == 'accelerating-inside-window-finishes'
              ? 638768
              : chunk - 16384,
        );
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          fastCalls.contains(0),
          movingSlow,
          reason:
              'Eight ready pieces cannot justify replacing an owner whose '
              'recent remaining work wins. A genuinely slow moving owner '
              'must retain its original bounded rescue.',
        );
        if (movingSlow) {
          await until(() => book.persistedPieces == 9);
          expect(book.repeatReservedBytes, chunk);
          expect(coordinator.metrics['queue_pressure_rescues'], 1);
        } else if (scenario == 'near-complete-slow-trickle-rescued') {
          // A fresh positive body increment is not proof of a fast tail.
          // After a full recent window, this last 15 KiB costs about 4.5 s;
          // the proven 200 ms Range must rescue despite idle staying <1 s.
          now += 300000;
          prefixProgress(chunk - 15360);
          coordinator.poll();
          coordinator.sourceCapacityChanged();
          await until(() => fastCalls.contains(0));
          await until(() => book.persistedPieces == 9);
          expect(book.repeatReservedBytes, chunk);
          expect(coordinator.metrics['queue_pressure_rescues'], 1);
        } else if (scenario == 'near-complete-then-stalled-rescued') {
          // Near completion is only a veto on pressure speculation. A real
          // subsequent idle interval still uses the unchanged fallback.
          now += 1100000;
          coordinator.poll();
          coordinator.sourceCapacityChanged();
          await until(() => fastCalls.contains(0));
          await until(() => book.persistedPieces == 9);
          expect(book.repeatReservedBytes, chunk);
        } else {
          now += accelerating ? 60000 : 20000;
          prefixGate.complete();
          await prefix.verified;
          await prefix.stopped;
          await until(() => book.persistedPieces == 9);
          expect(fastCalls.contains(0), false);
          expect(book.repeatReservedBytes, 0);
          expect(coordinator.metrics['source_seed_cancelled'] ?? 0, 0);
          expect(coordinator.metrics['source_seed_verified_bytes'], chunk);
        }
        expect(prefix.lease.deadlineMicros - started, 8000000);
        expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
        expect(book.reservations, lessThanOrEqualTo(32));
        expect(book.repeatReservedBytes, lessThanOrEqualTo(2 * chunk));
      } finally {
        active = false;
        if (!proofGate.isCompleted) proofGate.complete();
        if (!prefixGate.isCompleted) prefixGate.complete();
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final scenario in [
    'slow-seed',
    'fast-seed',
    'similar-rate',
    'unique-seed',
  ]) {
    test('source lead time protects prefix from seed queue: $scenario', () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      final calls = <String, List<int>>{};
      final replies = <String, List<Completer<void>>>{};
      final progress = <String, List<void Function(int)>>{};
      int? fastExclusiveEnd;
      P8PHttpPieceSource held(String id) {
        calls[id] = [];
        replies[id] = [];
        progress[id] = [];
        return _LeadSelectiveSource(
          writer,
          (_, _) async => throw StateError('use physical body progress'),
          id,
          (index) =>
              id != 'https' ||
              fastExclusiveEnd == null ||
              index < fastExclusiveEnd,
          readWithProgress: (index, token, report) async {
            calls[id]!.add(index);
            final reply = Completer<void>();
            replies[id]!.add(reply);
            progress[id]!.add(report);
            await Future.any([
              reply.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            return piece(index);
          },
        );
      }

      coordinator.add(held('origin-seed'), diagnosticAlias: 'seed');
      var active = true;
      final run = coordinator.run(active: () => active);
      final seedProofMicros = scenario == 'fast-seed'
          ? 100000
          : scenario == 'similar-rate'
          ? 1000000
          : 2000000;
      final fastProofMicros = scenario == 'fast-seed'
          ? 2000000
          : scenario == 'similar-rate'
          ? 800000
          : 100000;
      try {
        // Real writer verification proves both origins' whole-piece rates.
        // No partial bytes are counted as a verified throughput sample.
        for (var i = 0; i < 2; i++) {
          await until(() => calls['origin-seed']!.length == i + 1);
          now += seedProofMicros;
          replies['origin-seed']![i].complete();
        }
        await until(() => calls['origin-seed']!.length == 4);
        coordinator.add(held('https'), diagnosticAlias: 'https');
        for (var i = 0; i < 2; i++) {
          await until(() => calls['https']!.length == i + 1);
          now += fastProofMicros;
          // Keep the already-owned seed prefix genuinely moving while the
          // other source proves its rate; this is not a stalled-prefix test.
          progress['origin-seed']![2]((i + 1) * chunk ~/ 4);
          coordinator.poll();
          replies['https']![i].complete();
        }
        await until(() => calls['https']!.length == 4);
        final firstMissing = List.generate(
          book.pieceCount,
          (i) => i,
        ).firstWhere((i) => book.phase(i) == P8PPiecePhase.missing);
        if (scenario == 'unique-seed') fastExclusiveEnd = firstMissing;
        now += 100000;
        replies['origin-seed']![2].complete();
        await until(() => calls['origin-seed']!.length == 5);
        final assignment = calls['origin-seed']![4];
        if (scenario == 'slow-seed') {
          expect(
            assignment,
            greaterThanOrEqualTo(firstMissing + 8),
            reason:
                'A materially slower seed needs unfinished network lead time; being a seed must not put its new work immediately behind the writable prefix.',
          );
        } else {
          expect(
            assignment,
            firstMissing,
            reason:
                'A faster or comparable seed, and a seed with unique pieces, remain eligible at the earliest useful gap.',
          );
        }
        expect(coordinator.metrics['source_seed_verified_bytes'], 3 * chunk);
        expect(coordinator.metrics['source_https_verified_bytes'], 2 * chunk);
        expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
        expect(book.reservations, lessThanOrEqualTo(32));
        expect(book.repeatReservedBytes, 0);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final (description, slowMicros, firstEighths, hedgeEighths, expected)
      in const <(String, int, int, int?, int)>[
        ('unstarted body', 300000, 0, null, 4),
        ('moving body', 300000, 6, null, 5),
        ('hedge further advanced', 300000, 2, 6, 5),
        ('original further advanced', 300000, 6, 2, 5),
        ('overlapping hedge bytes', 260000, 5, 4, 4),
      ]) {
    test('slow source lead uses unfinished unique bytes: $description', () async {
      await setup(pieces: 12, lastPieceBytes: chunk, lookahead: 128);
      final started = <String, List<int>>{};
      final prefixReports = <String, void Function(int)>{};
      final proofs = <int, Completer<void>>{8: Completer(), 9: Completer()};
      var allowLookahead = false;
      void add(String id, bool Function(int) canServe) {
        started[id] = [];
        coordinator.add(
          _LeadSelectiveSource(
            writer,
            (_, _) async => throw StateError('use physical progress'),
            id,
            canServe,
            readWithProgress: (index, token, report) async {
              started[id]!.add(index);
              final proof = proofs[index];
              if (proof != null) {
                await Future.any([proof.future, token.whenCancel]);
                if (token.isCancelled) throw P8PLeaseCancelled();
                report(chunk);
                return piece(index);
              }
              if (index == 0) prefixReports[id] = report;
              await token.whenCancel;
              throw P8PLeaseCancelled();
            },
          ),
        );
      }

      add('https', (index) => index == 8 || index == 0 || allowLookahead);
      add('slow-seed', (index) => index == 9 || allowLookahead && index > 0);
      for (final (id, index, micros) in [
        ('https', 8, 100000),
        ('slow-seed', 9, slowMicros),
      ]) {
        final request = coordinator.probe(index, id)!;
        await until(() => started[id]!.contains(index));
        now += micros;
        proofs[index]!.complete();
        await request.verified;
        await request.stopped;
      }

      final prefixSource = hedgeEighths == null ? 'https' : 'prefix-only';
      if (hedgeEighths == null) {
        expect(coordinator.prefetchDuringHandoff(0, 'https'), isNotNull);
      } else {
        add(prefixSource, (index) => index == 0);
        expect(coordinator.probe(0, prefixSource), isNotNull);
      }
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        await until(() => prefixReports.containsKey(prefixSource));
        if (hedgeEighths != null) {
          now += const Duration(seconds: 1).inMicroseconds;
          coordinator.sourceCapacityChanged();
          await until(() => prefixReports.containsKey('https'));
          prefixReports['https']!(chunk * hedgeEighths ~/ 8);
        }
        prefixReports[prefixSource]!(chunk * firstEighths ~/ 8);
        allowLookahead = true;
        coordinator.sourceCapacityChanged();
        await until(() => started['slow-seed']!.length == 2);

        // Fast goodput is one piece per 100 ms. With the 25% margin the slow
        // source needs 3.75 (or 3.25) pieces of network work before its slot.
        // Both prefix owners cover the same leading bytes of the same piece.
        expect(started['slow-seed']!.last, expected);
        expect(book.repeatReservedBytes, hedgeEighths == null ? 0 : chunk);
        expect(book.persistedPieces, 0);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
    });
  }

  test(
    'proven request tail permits one next request within the same time budget',
    () async {
      await setup(pieces: 8);
      final calls = <int>[];
      final replies = <int, Completer<void>>{};
      final progress = <int, void Function(int)>{};
      final source = P8PHttpPieceSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        id: 'tail-pipeline',
        readWithProgress: (index, token, report) async {
          calls.add(index);
          progress[index] = report;
          final reply = replies[index] = Completer<void>();
          await Future.any([
            reply.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        },
      );
      coordinator.add(source, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var index = 0; index < 2; index++) {
          await until(() => calls.length == index + 1);
          now += 3000000;
          replies[index]!.complete();
        }
        await until(() => calls.length == 3);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(
          calls,
          [0, 1, 2],
          reason:
              'Two complete pieces would exceed the same four-second work budget',
        );
        now += 2500000;
        progress[2]!(chunk - 128 * 1024);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await until(() => calls.length == 4);
        expect(calls, [0, 1, 2, 3]);
        expect(coordinator.activeRequestOwners, 2);
        expect(
          coordinator.metrics['source_peer1_verified_bytes'],
          2 * chunk,
          reason:
              'Partial bytes shorten remaining work but never earn verified goodput',
        );
        expect(book.repeatReservedBytes, 0);
        for (var index = 2; index < 8; index++) {
          await until(() => replies.containsKey(index));
          replies[index]!.complete();
        }
        expect(await run, true);
        expect(persisted, List.generate(8, (index) => index));
        expect(await store.completeAndVerified(), true);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(book.reservations, 0);
      expect(coordinator.activeRequestOwners, 0);
    },
  );

  test(
    'one remaining byte still prevents an over-budget queued whole piece',
    () async {
      await setup(pieces: 8);
      final calls = <int>[];
      final replies = <int, Completer<void>>{};
      final progress = <int, void Function(int)>{};
      final source = P8PHttpPieceSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        id: 'tail-without-headroom',
        readWithProgress: (index, token, report) async {
          calls.add(index);
          progress[index] = report;
          final reply = replies[index] = Completer<void>();
          await Future.any([
            reply.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        },
      );
      coordinator.add(source, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var index = 0; index < 2; index++) {
          await until(() => calls.length == index + 1);
          now += 4000000;
          replies[index]!.complete();
        }
        await until(() => calls.length == 3);
        now += 500000;
        progress[2]!(chunk - 1);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(calls, [0, 1, 2]);
        expect(coordinator.activeRequestOwners, 1);
        expect(coordinator.metrics['source_peer1_verified_bytes'], 2 * chunk);
        expect(book.repeatReservedBytes, 0);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(book.reservations, 0);
      expect(coordinator.activeRequestOwners, 0);
    },
  );

  test(
    'proven ordinary node does not displace a fast pipeline before prefix progress',
    () async {
      await setup(
        pieces: 64,
        lastPieceBytes: chunk,
        lookahead: 128,
        hedgeAfter: const Duration(seconds: 8),
      );
      final calls = <String, List<int>>{};
      final replies = <String, List<Completer<void>>>{};
      P8PHttpPieceSource held(String id) {
        calls[id] = [];
        replies[id] = [];
        return P8PHttpPieceSource(writer, (index, token) async {
          calls[id]!.add(index);
          final reply = Completer<void>();
          replies[id]!.add(reply);
          await Future.any([
            reply.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        }, id: id);
      }

      final ordinary = held('ordinary');
      coordinator.add(ordinary, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => calls['ordinary']!.length == i + 1);
          now += 1000000;
          replies['ordinary']![i].complete();
        }
        await until(() => calls['ordinary']!.length == 4);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        // Each other source earns two actual SHA-verified samples. Their
        // requests then stay pending, reproducing six competing fast owners.
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => replies[id]!.length > sample);
            now += 100000;
            replies[id]![sample].complete();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        await until(() => coordinator.activeRequestOwners == 7);
        // The ordinary source completes one of its two requests. It remains
        // well within the existing half-deadline queue budget, and distant
        // unfinished network work gives its next piece ample lead time.
        replies['ordinary']![2].complete();
        await until(
          () => coordinator.metrics['source_peer1_verified_bytes'] == 3 * chunk,
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          calls['ordinary']!.length,
          4,
          reason:
              'A nonprogressing prefix must retain the ordinary source at one request and keep fast lanes full',
        );
        expect(coordinator.activeRequestOwners, lessThanOrEqualTo(7));
        expect(book.repeatReservedBytes, 0);
        expect(book.reservations, lessThanOrEqualTo(32));
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    },
  );

  for (final scenario in [
    'moving',
    'quarter',
    'stale',
    'queue-too-long',
    'capacity-one',
  ]) {
    test('idle physical slot warms proven peer pipeline: $scenario', () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      final replies = <String, List<Completer<void>>>{};
      final reports = <String, List<void Function(int)>>{};
      P8PHttpPieceSource held(String id) {
        replies[id] = [];
        reports[id] = [];
        return _IdleSlotHttpSource(
          writer,
          (_, _) async => throw StateError('use physical progress'),
          id: id,
          capacityLimit:
              id == 'other-peer' ||
                  id == 'ordinary' && scenario == 'capacity-one'
              ? 1
              : 2,
          readWithProgress: (index, token, report) async {
            final reply = Completer<void>();
            replies[id]!.add(reply);
            reports[id]!.add(report);
            if (id != 'ordinary') report(chunk ~/ 2);
            await Future.any([
              reply.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            return piece(index);
          },
        );
      }

      coordinator.add(
        held('ordinary'),
        ordinaryPeer: true,
        diagnosticAlias: 'peer1',
      );
      var active = true;
      final run = coordinator.run(active: () => active);
      final proofMicros = scenario == 'queue-too-long' ? 4500000 : 3000000;
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => replies['ordinary']!.length == i + 1);
          now += proofMicros;
          replies['ordinary']![i].complete();
        }
        await until(() => replies['ordinary']!.length == 3);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        var progressStep = 0;
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => replies[id]!.length > sample);
            now += 300000;
            reports['ordinary']![2](++progressStep * chunk ~/ 16);
            replies[id]![sample].complete();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        now += proofMicros - 1800000;
        reports['ordinary']![2](chunk - 1);
        replies['ordinary']![2].complete();
        await until(
          () => book.persistedPieces > 2 && replies['ordinary']!.length == 4,
        );
        reports['ordinary']![3](
          scenario == 'quarter' ? chunk ~/ 4 : chunk ~/ 2,
        );
        if (scenario == 'stale') {
          // Progress is timestamped by the coordinator's poll. Observe the
          // half-body first, then age it before a fresh prefix permits a loan.
          coordinator.poll();
          now += 300000;
        }
        for (final id in ['https', 'seed', 'other-peer']) {
          for (var i = 0; i < replies[id]!.length; i++) {
            if (!replies[id]![i].isCompleted) reports[id]![i](3 * chunk ~/ 4);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final ordinary = replies['ordinary']!
            .where((r) => !r.isCompleted)
            .length;
        expect(
          ordinary,
          scenario == 'moving' ? 2 : 1,
          reason:
              'A proven moving source must be able to use otherwise idle physical room before every competing origin fills two slots; faster queues and the original deadline remain intact.',
        );
        expect(
          {
            for (final id in ['https', 'seed', 'other-peer'])
              id: replies[id]!.where((r) => !r.isCompleted).length,
          },
          {'https': 2, 'seed': 2, 'other-peer': 1},
        );
        expect(coordinator.activeRequestOwners, scenario == 'moving' ? 7 : 6);
        expect(book.repeatReservedBytes, 0);
        expect(book.reservations, lessThanOrEqualTo(32));
        if (scenario == 'moving') {
          // The prefix has paused long enough to consider returning a loan,
          // but the eighth physical reservation is still free for its rescue.
          // Keep unique peer work instead of cancelling it needlessly.
          now += 800000;
          coordinator.poll();
          coordinator.sourceCapacityChanged();
          await Future<void>.delayed(const Duration(milliseconds: 100));
          expect(replies['ordinary']!.where((r) => !r.isCompleted).length, 2);
          expect(coordinator.metrics['source_peer1_cancelled'], 0);
          expect(book.repeatReservedBytes, 0);
          expect(coordinator.activeRequestOwners, 7);
        }
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final scenario in ['moving', 'quarter', 'stale', 'queue-too-long']) {
    test('spare peer queue uses remaining physical deadline: $scenario', () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      final replies = <String, List<Completer<void>>>{};
      final reports = <String, List<void Function(int)>>{};
      P8PHttpPieceSource held(String id) {
        replies[id] = [];
        reports[id] = [];
        return P8PHttpPieceSource(
          writer,
          (_, _) async => throw StateError('use physical progress'),
          id: id,
          readWithProgress: (index, token, report) async {
            final reply = Completer<void>();
            replies[id]!.add(reply);
            reports[id]!.add(report);
            if (id != 'ordinary') report(chunk ~/ 2);
            await Future.any([
              reply.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            return piece(index);
          },
        );
      }

      coordinator.add(
        held('ordinary'),
        ordinaryPeer: true,
        diagnosticAlias: 'peer1',
      );
      var active = true;
      final run = coordinator.run(active: () => active);
      final proofMicros = scenario == 'queue-too-long' ? 4500000 : 3000000;
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => replies['ordinary']!.length == i + 1);
          now += proofMicros;
          replies['ordinary']![i].complete();
        }
        await until(() => replies['ordinary']!.length == 3);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        var progressStep = 0;
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => replies[id]!.length > sample);
            now += 300000;
            reports['ordinary']![2](++progressStep * chunk ~/ 16);
            replies[id]![sample].complete();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        now += proofMicros - 1800000;
        reports['ordinary']![2](chunk - 1);
        replies['ordinary']![2].complete();
        await until(
          () => book.persistedPieces > 2 && replies['ordinary']!.length == 4,
        );
        reports['ordinary']![3](
          scenario == 'quarter' ? chunk ~/ 4 : chunk ~/ 2,
        );
        if (scenario == 'stale') {
          // Progress is timestamped by the coordinator's poll. Observe the
          // half-body first, then age it before a fresh prefix permits a loan.
          coordinator.poll();
          now += 300000;
        }
        for (final id in ['https', 'seed', 'other-peer']) {
          for (var i = 0; i < replies[id]!.length; i++) {
            if (!replies[id]![i].isCompleted) reports[id]![i](3 * chunk ~/ 4);
          }
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final ordinary = replies['ordinary']!
            .where((r) => !r.isCompleted)
            .length;
        expect(
          ordinary,
          scenario == 'moving' ? 2 : 1,
          reason:
              'The sole spare must use a proven, moving source and fit the original real lease; normal faster queues keep both requests.',
        );
        expect(
          {
            for (final id in ['https', 'seed', 'other-peer'])
              id: replies[id]!.where((r) => !r.isCompleted).length,
          },
          {'https': 2, 'seed': 2, 'other-peer': 2},
        );
        expect(coordinator.activeRequestOwners, scenario == 'moving' ? 8 : 7);
        expect(book.repeatReservedBytes, 0);
        expect(book.reservations, lessThanOrEqualTo(32));
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  test(
    'ordinary pipeline replenishes after the earlier physical owner stops',
    () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      final sources = <String, _ControlledPipelineSource>{};
      _ControlledPipelineSource held(String id) =>
          sources[id] = _ControlledPipelineSource(
            id,
            writer,
            piece,
            initialProgress: id == 'ordinary' ? 0 : chunk ~/ 2,
          );
      final ordinary = held('ordinary');
      coordinator.add(ordinary, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => ordinary.tickets.length == i + 1);
          now += 3000000;
          ordinary.tickets[i].deliver();
        }
        await until(() => ordinary.tickets.length == 3);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        var progressStep = 0;
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => sources[id]!.tickets.length > sample);
            now += 300000;
            ordinary.tickets[2].received = ++progressStep * chunk ~/ 16;
            sources[id]!.tickets[sample].deliver();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        now += 1200000;
        ordinary.tickets[2].deliver();
        await until(
          () => book.persistedPieces > 2 && ordinary.tickets.length == 4,
        );
        ordinary.tickets[3].received = chunk ~/ 2;
        void freshPrefix() {
          for (final source in sources.values) {
            if (source.id == 'ordinary') continue;
            for (final ticket in source.tickets.where(
              (t) => !t.stopped.isCompleted,
            )) {
              ticket.received++;
            }
          }
          coordinator.poll();
          coordinator.sourceCapacityChanged();
        }

        freshPrefix();
        await until(
          () =>
              ordinary.tickets.length == 5 &&
              coordinator.activeRequestOwners == 8,
        );
        final earlier = ordinary.tickets[3];
        final borrowed = ordinary.tickets[4];
        now += 3000000;
        earlier.deliver(stop: false);
        borrowed.received = chunk ~/ 2;
        freshPrefix();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(earlier.stopped.isCompleted, false);
        expect(
          ordinary.tickets.length,
          5,
          reason: 'Verification must not rotate a still-owned physical slot',
        );
        expect(coordinator.activeRequestOwners, 8);
        earlier.releaseStop();
        freshPrefix();
        await Future<void>.delayed(const Duration(milliseconds: 120));
        expect(
          ordinary.tickets.where((t) => !t.stopped.isCompleted).length,
          2,
          reason:
              'The surviving request is normal work after the earlier owner stops; its next spare must replenish the pipeline',
        );
        expect(ordinary.tickets.length, 6);
        expect(coordinator.activeRequestOwners, 8);
        for (final id in ['https', 'seed', 'other-peer']) {
          expect(
            sources[id]!.tickets.where((t) => !t.stopped.isCompleted).length,
            2,
          );
        }
        expect(book.repeatReservedBytes, 0);
        expect(book.reservations, lessThanOrEqualTo(32));
      } finally {
        active = false;
        for (final source in sources.values) {
          source.forceStop();
        }
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    },
  );

  for (final spentCredit in [1, 2]) {
    test('ordinary peer after duplicate credit: $spentCredit', () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      // Model fully stopped earlier attempts and SHA-verified replacement
      // pieces through public lease/writer operations. Cancellation never
      // refunds the finite duplicate budget.
      for (var index = 0; index < spentCredit; index++) {
        final old = book.request(
          index,
          'past-source',
          timeout: const Duration(seconds: 8),
        )!;
        expect(book.cancel(old), true);
        expect(book.acknowledgeStopped(old), true);
        final replacement = book.request(
          index,
          'past-replacement',
          timeout: const Duration(seconds: 8),
        )!;
        expect(writer.submit(replacement, piece(index)), true);
        await writer.idle;
      }
      expect(book.repeatReservedBytes, spentCredit * chunk);
      expect(book.persistedPieces, spentCredit);
      expect(book.activeReservations, 0);

      final replies = <String, List<Completer<void>>>{};
      P8PHttpPieceSource held(String id) {
        replies[id] = [];
        return P8PHttpPieceSource(
          writer,
          (_, _) async => throw StateError('use progress'),
          id: id,
          readWithProgress: (index, token, report) async {
            final reply = Completer<void>();
            replies[id]!.add(reply);
            if (id != 'ordinary') report(chunk ~/ 2);
            await Future.any([
              reply.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            return piece(index);
          },
        );
      }

      coordinator.add(
        held('ordinary'),
        ordinaryPeer: true,
        diagnosticAlias: 'peer1',
      );
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => replies['ordinary']!.length == i + 1);
          now += 1000000;
          replies['ordinary']![i].complete();
        }
        await until(() => replies['ordinary']!.length == 4);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => replies[id]!.length > sample);
            now += 100000;
            replies[id]![sample].complete();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        for (var i = 2; i < 4; i++) {
          replies['ordinary']![i].complete();
          await until(
            () =>
                coordinator.metrics['source_peer1_verified_bytes'] ==
                (i + 1) * chunk,
          );
        }
        await until(() => book.persistedPieces > 3);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        expect(
          {
            for (final id in ['https', 'seed', 'other-peer'])
              id: replies[id]!.where((r) => !r.isCompleted).length,
          },
          {'https': 2, 'seed': 2, 'other-peer': 2},
          reason:
              'The ordinary second request must not displace a faster pipeline',
        );
        expect(
          replies['ordinary']!.where((r) => !r.isCompleted).length,
          spentCredit == 2 ? 2 : 1,
          reason:
              'An exhausted rescue budget cannot use its reserved slot; a proven moving peer should keep its second unique request without displacing faster queues.',
        );
        expect(coordinator.activeRequestOwners, spentCredit == 2 ? 8 : 7);
        expect(book.reservations, lessThanOrEqualTo(32));
        if (spentCredit == 2) {
          now += 800000;
          coordinator.sourceCapacityChanged();
          await Future<void>.delayed(const Duration(milliseconds: 80));
          expect(
            coordinator.metrics['source_peer1_cancelled'] ?? 0,
            0,
            reason:
                'The eighth unique request must not be cancelled when no duplicate credit remains to retry it.',
          );
          expect(coordinator.activeRequestOwners, 8);
        }

        expect(book.repeatReservedBytes, spentCredit * chunk);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final (slowNearlyDone, androidRefill) in [
    (false, false),
    (true, false),
    (false, true),
  ]) {
    test('peer spare replenishes the first queue to drain '
        '(slow nearly done=$slowNearlyDone, Android refill=$androidRefill)', () async {
      // Two peers and a prefix owner fill the normal slots. The production
      // scheduler reserves the last physical slot for the same single loan.
      await setup(
        pieces: 32,
        lastPieceBytes: chunk,
        lookahead: 128,
        physicalSlots: 4,
        positioned: androidRefill,
        androidMixedDownload: androidRefill,
        hedgeAfter: const Duration(seconds: 8),
      );
      final owners = <int, String>{};
      final proofs = <int, Completer<void>>{};
      final reports = <int, void Function(int)>{};
      String? secondProof;
      var startSteady = false, offerEdge = false;
      const edge = 31;
      void add(String id, int first, int second, int steady, String alias) {
        coordinator.add(
          _LeadSelectiveSource(
            writer,
            (_, _) async => throw StateError('use physical progress'),
            id,
            (index) =>
                index == first ||
                secondProof == id && index == second ||
                (id == 'https' || startSteady) && index == steady ||
                offerEdge && index == edge,
            readWithProgress: (index, token, report) async {
              owners[index] = id;
              if (index == first || index == second) {
                final release = proofs[index] = Completer<void>();
                await Future.any([release.future, token.whenCancel]);
                if (token.isCancelled) throw P8PLeaseCancelled();
                report(chunk);
                return piece(index);
              }
              reports[index] = report;
              await token.whenCancel;
              throw P8PLeaseCancelled();
            },
          ),
          ordinaryPeer: id != 'https',
          diagnosticAlias: alias,
        );
      }

      add('slow', 10, 11, 1, 'peer1');
      add('quick', 12, 13, 2, 'peer2');
      add('https', 14, -1, 0, 'https');
      for (final (id, index, micros) in [
        ('slow', 10, 1000000),
        ('quick', 12, 500000),
        ('https', 14, androidRefill ? 400000 : 100000),
      ]) {
        final request = coordinator.probe(index, id)!;
        await until(() => proofs.containsKey(index));
        now += micros;
        proofs[index]!.complete();
        await request.verified;
        await request.stopped;
      }
      expect(coordinator.prefetchDuringHandoff(0, 'https'), isNotNull);
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (final (id, alias, index, micros) in [
          ('slow', 'peer1', 11, 1000000),
          ('quick', 'peer2', 13, 500000),
        ]) {
          secondProof = id;
          coordinator.sourceCapacityChanged();
          await until(() => proofs.containsKey(index));
          now += micros;
          proofs[index]!.complete();
          await until(
            () => coordinator.metrics['source_${alias}_verified_bytes'] == 2 * chunk &&
                coordinator.activeRequestOwners == 1,
          );
        }
        startSteady = true;
        coordinator.sourceCapacityChanged();
        await until(() => reports.containsKey(1) && reports.containsKey(2));
        expect(coordinator.activeRequestOwners, 3);

        // At 1 and 2 MiB/s, half a piece drains in 500 and 250 ms. With
        // only 1/8 MiB remaining the slower peer drains in 125 ms instead.
        reports[0]!(chunk ~/ 2);
        reports[1]!(slowNearlyDone ? 7 * chunk ~/ 8 : chunk ~/ 2);
        reports[2]!(androidRefill ? 7 * chunk ~/ 8 : chunk ~/ 2);
        offerEdge = true;
        coordinator.sourceCapacityChanged();
        await until(() => owners.containsKey(edge));
        expect(owners[edge], slowNearlyDone ? 'slow' : 'quick');
        expect(coordinator.activeRequestOwners, 4);
        expect(book.repeatReservedBytes, 0);
        expect(coordinator.metrics['android_peer_spare_refills'], androidRefill ? 1 : null);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
    });
  }

  test('proven ordinary spare preserves every faster pipeline', () async {
    await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
    final replies = <String, List<Completer<void>>>{};
    P8PHttpPieceSource held(String id) {
      replies[id] = [];
      return P8PHttpPieceSource(
        writer,
        (_, _) async => throw StateError('use progress'),
        id: id,
        readWithProgress: (index, token, report) async {
          final reply = Completer<void>();
          replies[id]!.add(reply);
          if (id != 'ordinary') report(chunk ~/ 2);
          await Future.any([
            reply.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        },
      );
    }

    coordinator.add(
      held('ordinary'),
      ordinaryPeer: true,
      diagnosticAlias: 'peer1',
    );
    var active = true;
    final run = coordinator.run(active: () => active);
    try {
      for (var i = 0; i < 2; i++) {
        await until(() => replies['ordinary']!.length == i + 1);
        now += 1000000;
        replies['ordinary']![i].complete();
      }
      await until(() => replies['ordinary']!.length == 4);
      for (final id in ['https', 'seed', 'other-peer']) {
        coordinator.add(
          held(id),
          ordinaryPeer: id == 'other-peer',
          diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
        );
      }
      for (var sample = 0; sample < 2; sample++) {
        for (final id in ['https', 'seed', 'other-peer']) {
          await until(() => replies[id]!.length > sample);
          now += 100000;
          replies[id]![sample].complete();
          await until(
            () =>
                (coordinator
                        .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                    0) >=
                (sample + 1) * chunk,
          );
        }
      }
      for (var i = 2; i < 4; i++) {
        replies['ordinary']![i].complete();
        await until(
          () =>
              coordinator.metrics['source_peer1_verified_bytes'] ==
              (i + 1) * chunk,
        );
      }
      await until(() => book.persistedPieces > 3);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(
        {
          for (final id in ['https', 'seed', 'other-peer'])
            id: replies[id]!.where((r) => !r.isCompleted).length,
        },
        {'https': 2, 'seed': 2, 'other-peer': 2},
        reason:
            'The ordinary second request must not displace a faster pipeline',
      );
      expect(
        replies['ordinary']!.where((r) => !r.isCompleted).length,
        2,
        reason: 'A healthy prefix permits the bounded spare ordinary request',
      );
      expect(coordinator.activeRequestOwners, 8);
      expect(book.reservations, lessThanOrEqualTo(32));
      expect(book.repeatReservedBytes, 0);
    } finally {
      active = false;
      await coordinator.close();
      await run;
    }
    expect(coordinator.activeRequestOwners, 0);
    expect(book.reservations, 0);
  });

  for (final gap in [300000, 600000]) {
    test('ordinary spare survives transient prefix gap: $gap', () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      final sources = <String, _ControlledPipelineSource>{};
      _ControlledPipelineSource held(String id) =>
          sources[id] = _ControlledPipelineSource(
            id,
            writer,
            piece,
            initialProgress: id == 'ordinary' ? 0 : chunk ~/ 2,
          );
      final ordinary = held('ordinary');
      coordinator.add(ordinary, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => ordinary.tickets.length == i + 1);
          now += 1000000;
          ordinary.tickets[i].deliver();
        }
        await until(() => ordinary.tickets.length == 4);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => sources[id]!.tickets.length > sample);
            now += 100000;
            sources[id]!.tickets[sample].deliver();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        for (var i = 2; i < 4; i++) {
          ordinary.tickets[i].deliver();
          await until(
            () =>
                coordinator.metrics['source_peer1_verified_bytes'] ==
                (i + 1) * chunk,
          );
        }
        await until(
          () =>
              book.persistedPieces > 3 &&
              coordinator.activeRequestOwners == 8 &&
              book.phase(book.persistedPieces) == P8PPiecePhase.leased,
        );
        final loan = ordinary.tickets.last;
        final starts = ordinary.tickets.length;
        now += gap;
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(
          loan.cancelCalled,
          false,
          reason:
              'A transient prefix gap before rescue eligibility must not discard the healthy ordinary pipeline',
        );
        expect(coordinator.activeRequestOwners, 8);
        for (final id in ['https', 'seed', 'other-peer']) {
          for (final ticket in sources[id]!.tickets.where(
            (t) => !t.stopped.isCompleted,
          )) {
            ticket.received++;
          }
        }
        coordinator.poll();
        final earlier = ordinary.tickets[ordinary.tickets.length - 2];
        earlier.deliver();
        loan.received = chunk ~/ 2;
        coordinator.sourceCapacityChanged();
        await until(() => ordinary.tickets.length == starts + 1);
        expect(loan.cancelCalled, false);
        expect(
          coordinator.metrics['peer_spare_promotions'] ?? 0,
          greaterThanOrEqualTo(1),
        );
        expect(ordinary.tickets.where((t) => !t.stopped.isCompleted).length, 2);
        for (final id in ['https', 'seed', 'other-peer']) {
          expect(
            sources[id]!.tickets.where((t) => !t.stopped.isCompleted).length,
            2,
          );
        }
        expect(coordinator.activeRequestOwners, 8);
        expect(book.repeatReservedBytes, 0);
        expect(book.reservations, lessThanOrEqualTo(32));
      } finally {
        active = false;
        for (final source in sources.values) {
          source.forceStop();
        }
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  for (final outcome in ['prefix-stall', 'credit-spent', 'cancel']) {
    test('borrowed peer slot retains physical ownership: $outcome', () async {
      await setup(pieces: 64, lastPieceBytes: chunk, lookahead: 128);
      final sources = <String, _ControlledPipelineSource>{};
      _ControlledPipelineSource held(String id) =>
          sources[id] = _ControlledPipelineSource(
            id,
            writer,
            piece,
            initialProgress: id == 'ordinary' ? 0 : chunk ~/ 2,
          );
      final ordinary = held('ordinary');
      coordinator.add(ordinary, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var i = 0; i < 2; i++) {
          await until(() => ordinary.tickets.length == i + 1);
          now += 1000000;
          ordinary.tickets[i].deliver();
        }
        await until(() => ordinary.tickets.length == 4);
        for (final id in ['https', 'seed', 'other-peer']) {
          coordinator.add(
            held(id),
            ordinaryPeer: id == 'other-peer',
            diagnosticAlias: id == 'other-peer' ? 'peer2' : id,
          );
        }
        for (var sample = 0; sample < 2; sample++) {
          for (final id in ['https', 'seed', 'other-peer']) {
            await until(() => sources[id]!.tickets.length > sample);
            now += 100000;
            sources[id]!.tickets[sample].deliver();
            await until(
              () =>
                  (coordinator
                          .metrics['source_${id == 'other-peer' ? 'peer2' : id}_verified_bytes'] ??
                      0) >=
                  (sample + 1) * chunk,
            );
          }
        }
        for (var i = 2; i < 4; i++) {
          ordinary.tickets[i].deliver();
          await until(
            () =>
                coordinator.metrics['source_peer1_verified_bytes'] ==
                (i + 1) * chunk,
          );
        }
        await until(
          () =>
              book.persistedPieces > 3 &&
              coordinator.activeRequestOwners == 8 &&
              book.phase(book.persistedPieces) == P8PPiecePhase.leased,
        );
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 40));
        final loan = ordinary.tickets.last..holdStopOnCancel = true;
        final starts = sources.values.fold(0, (n, s) => n + s.tickets.length);
        if (outcome == 'credit-spent') {
          // A different physical request fails and consumes a replacement
          // while the loan is outstanding. Returning the loan now would
          // require two full repeats with credit for only one.
          final unrelated = sources['other-peer']!.tickets.last;
          expect(unrelated.lease.index, isNot(book.persistedPieces));
          unrelated.cancel();
          await until(() =>
              coordinator.activeRequestOwners == 8 &&
              book.repeatReservedBytes == chunk);
          now += 800000;
          coordinator.sourceCapacityChanged();
          await Future<void>.delayed(const Duration(milliseconds: 75));
          expect(loan.cancelCalled, isFalse);
          expect(coordinator.activeRequestOwners, 8);
        } else if (outcome == 'prefix-stall') {
          now += 800000;
          coordinator.sourceCapacityChanged();
          await until(() => loan.cancelCalled);
          await Future<void>.delayed(const Duration(milliseconds: 60));
          expect(loan.stopped.isCompleted, false);
          expect(
            coordinator.activeRequestOwners,
            8,
            reason: 'A cancel frame cannot release the borrowed physical owner',
          );
          expect(
            sources.values.fold(0, (n, s) => n + s.tickets.length),
            starts,
          );
          loan.releaseStop();
          await until(() => coordinator.activeRequestOwners == 7);
          // Fresh prefix progress must not repeatedly loan/cancel tail work.
          for (final source in sources.values) {
            if (source.id == 'ordinary') continue;
            for (final ticket in source.tickets.where(
              (t) => !t.stopped.isCompleted,
            )) {
              ticket.received++;
            }
          }
          coordinator.poll();
          coordinator.sourceCapacityChanged();
          await Future<void>.delayed(const Duration(milliseconds: 80));
          expect(coordinator.activeRequestOwners, 7);
          expect(
            sources.values.fold(0, (n, s) => n + s.tickets.length),
            starts,
            reason: 'One returned optional slot disables further loans',
          );
          expect(coordinator.metrics['source_failures'] ?? 0, 0);
        } else {
          var closed = false;
          final closing = coordinator.close().then((_) => closed = true);
          await until(
            () => loan.cancelCalled && coordinator.activeRequestOwners == 1,
          );
          expect(
            closed,
            false,
            reason: 'Global cancellation must join the real borrowed owner',
          );
          expect(
            sources.values.fold(0, (n, s) => n + s.tickets.length),
            starts,
          );
          loan.releaseStop();
          await closing;
          await run;
          expect(closed, true);
        }
        expect(book.repeatReservedBytes, lessThanOrEqualTo(2 * chunk));
      } finally {
        active = false;
        for (final source in sources.values) {
          source.forceStop();
        }
        await coordinator.close();
        await run;
      }
      expect(coordinator.activeRequestOwners, 0);
      expect(book.reservations, 0);
    });
  }

  test('distant selection still uses at most 32 combined buffers', () async {
    await setup(lookahead: 128);
    final prefix = book.request(
      0,
      'slow',
      timeout: const Duration(seconds: 8),
    )!;
    for (var index = 9; index < 40; index++) {
      final lease = book.request(
        index,
        'fast',
        timeout: const Duration(seconds: 8),
      )!;
      expect(writer.submit(lease, piece(index)), true);
    }
    expect(book.lookaheadPieces, 128);
    expect(book.maxBufferedReservations, 32);
    expect(book.reservations, 32);
    expect(book.reservedBytes, lessThanOrEqualTo(32 * chunk));
    expect(
      book.request(1, 'extra', timeout: const Duration(seconds: 8)),
      isNull,
    );
    expect(book.persistedBytes, 0);
    book.cancel(prefix);
    expect(book.acknowledgeStopped(prefix), true);
  });

  test('completed far piece does not strand a cold ordinary source', () async {
    await setup(lookahead: 128);
    final calls = <int>[];
    final fast = P8PHttpPieceSource(writer, (index, token) async {
      if (index >= 2) {
        await token.whenCancel;
        throw P8PLeaseCancelled();
      }
      return piece(index);
    });
    coordinator.add(fast, diagnosticAlias: 'https');
    var active = true;
    final run = coordinator.run(active: () => active);
    try {
      await until(() => book.persistedPieces == 2);
      final far = book.request(
        39,
        'fixture',
        timeout: const Duration(seconds: 8),
      )!;
      expect(writer.submit(far, piece(39)), true);
      final cold = P8PHttpPieceSource(writer, (index, token) async {
        calls.add(index);
        await token.whenCancel;
        throw P8PLeaseCancelled();
      }, id: 'cold-ordinary');
      coordinator.add(cold, ordinaryPeer: true, diagnosticAlias: 'peer1');
      await until(() => calls.isNotEmpty);
      expect(calls, [38]);
      expect(book.persistedPieces, 2);
      expect(book.reservations, lessThanOrEqualTo(32));
    } finally {
      active = false;
      await coordinator.close();
      await run;
    }
  });

  for (final origin in ['seed', 'https']) {
    for (final credit in [true, false]) {
      test(
        'one physical window behind a moving prefix rescues $origin credit=$credit',
        () async {
          await setup(lookahead: 128, repeatBudget: credit ? 2 * chunk : 0);
          late void Function(int) progress;
          final fastCalls = <int>[];
          final slow = P8PHttpPieceSource(
            writer,
            (_, _) async => throw StateError('use physical progress'),
            id: origin,
            readWithProgress: (_, token, report) async {
              progress = report;
              report(65536);
              await token.whenCancel;
              throw P8PLeaseCancelled();
            },
          );
          final alternative = origin == 'seed' ? 'https' : 'seed';
          final fast = _OneReadyWindowSource(writer, (index, token) async {
            fastCalls.add(index);
            if (index == 9) {
              await token.whenCancel;
              throw P8PLeaseCancelled();
            }
            return piece(index);
          }, id: alternative);
          coordinator.add(slow, diagnosticAlias: origin);
          coordinator.add(fast, diagnosticAlias: alternative);
          var active = true;
          final run = coordinator.run(active: () => active);
          try {
            await until(
              () => book.readyReservations == 8 && fastCalls.contains(9),
            );
            expect(book.persistedPieces, 0);
            expect(coordinator.activeRequestOwners, 2);
            now = 999999;
            progress(131072);
            coordinator.poll();
            coordinator.sourceCapacityChanged();
            await Future<void>.delayed(const Duration(milliseconds: 60));
            expect(
              fastCalls.contains(0),
              false,
              reason: 'Keep the original hedge interval',
            );
            now = 1100000;
            progress(196608);
            coordinator.poll();
            coordinator.sourceCapacityChanged();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            expect(
              fastCalls.contains(0),
              credit,
              reason:
                  'Eight verified pieces are a full physical window blocked by the prefix; moving body alone cannot require sixteen ready pieces',
            );
            if (credit) {
              await until(() => book.persistedPieces == 9);
              expect(coordinator.metrics['queue_pressure_rescues'], 1);
              expect(book.repeatReservedBytes, chunk);
            } else {
              expect(book.persistedPieces, 0);
              expect(book.repeatReservedBytes, 0);
            }
            expect(slow.closed, false);
            expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
            expect(book.reservations, lessThanOrEqualTo(32));
          } finally {
            active = false;
            await coordinator.close();
            await run;
          }
          expect(coordinator.activeRequestOwners, 0);
          expect(book.reservations, 0);
        },
      );
    }
  }

  for (final origin in ['seed', 'https']) {
    for (final credit in [true, false]) {
      test(
        'moving origin prefix releases ready buffers: $origin credit=$credit',
        () async {
          await setup(lookahead: 128, repeatBudget: credit ? 2 * chunk : 0);
          late void Function(int) progress;
          final fastCalls = <int>[];
          final slow = P8PHttpPieceSource(
            writer,
            (_, _) async => throw StateError('use physical progress'),
            id: origin,
            readWithProgress: (_, token, report) async {
              progress = report;
              report(65536);
              await token.whenCancel;
              throw P8PLeaseCancelled();
            },
          );
          final alternative = origin == 'seed' ? 'https' : 'seed';
          final fast = P8PHttpPieceSource(writer, (index, _) async {
            fastCalls.add(index);
            return piece(index);
          }, id: alternative);
          coordinator.add(slow, diagnosticAlias: origin);
          coordinator.add(fast, diagnosticAlias: alternative);
          var active = true;
          final run = coordinator.run(active: () => active);
          try {
            await until(() => book.readyReservations == 30);
            expect(book.persistedPieces, 0);
            now = 1100000;
            progress(131072);
            coordinator.poll();
            coordinator.sourceCapacityChanged();
            await Future<void>.delayed(const Duration(milliseconds: 100));
            expect(
              fastCalls.contains(0),
              credit,
              reason:
                  'A moving seed or HTTPS prefix must use the same bounded pressure rescue as an ordinary node, with retry credit',
            );
            if (credit) {
              await until(() => book.persistedPieces > 0);
              expect(coordinator.metrics['queue_pressure_rescues'], 1);
              expect(book.repeatReservedBytes, chunk);
            } else {
              expect(book.persistedBytes, 0);
              expect(coordinator.metrics['queue_pressure_rescues'] ?? 0, 0);
              expect(book.repeatReservedBytes, 0);
              expect(coordinator.activeRequestOwners, 1);
            }
            expect(slow.closed, false);
            expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
            expect(book.reservations, lessThanOrEqualTo(32));
          } finally {
            active = false;
            await coordinator.close();
            await run;
          }
          expect(coordinator.activeRequestOwners, 0);
          expect(book.reservations, 0);
        },
      );
    }
  }

  test(
    'moving prefix cannot hold thirty verified pieces until hard expiry',
    () async {
      await setup(lookahead: 128);
      late void Function(int) progress;
      final fastCalls = <int>[];
      final slow = P8PHttpPieceSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        id: 'moving-ordinary',
        readWithProgress: (index, token, report) async {
          progress = report;
          report(65536);
          await token.whenCancel;
          throw P8PLeaseCancelled();
        },
      );
      final fast = P8PHttpPieceSource(writer, (index, _) async {
        fastCalls.add(index);
        return piece(index);
      });
      coordinator.add(slow, ordinaryPeer: true, diagnosticAlias: 'peer1');
      coordinator.add(fast, diagnosticAlias: 'https');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        await until(() => book.readyReservations == 30);
        expect(book.persistedPieces, 0);
        now = 1100000;
        progress(131072);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await until(() => fastCalls.contains(0));
        await until(() => book.persistedPieces > 0);
        expect(coordinator.metrics['queue_pressure_rescues'], 1);
        expect(book.repeatReservedBytes, chunk);
        expect(slow.closed, false);
        expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
        expect(book.reservations, lessThanOrEqualTo(32));
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
    },
  );

  test(
    'queue pressure without retry credit cannot cancel a moving owner',
    () async {
      await setup(lookahead: 128, repeatBudget: 0);
      late void Function(int) progress;
      final slow = P8PHttpPieceSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        id: 'moving-no-retry',
        readWithProgress: (_, token, report) async {
          progress = report;
          report(65536);
          await token.whenCancel;
          throw P8PLeaseCancelled();
        },
      );
      final fast = P8PHttpPieceSource(writer, (index, _) async => piece(index));
      coordinator.add(slow, ordinaryPeer: true, diagnosticAlias: 'peer1');
      coordinator.add(fast, diagnosticAlias: 'https');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        await until(() => book.readyReservations == 30);
        now = 1100000;
        progress(131072);
        coordinator.poll();
        coordinator.sourceCapacityChanged();
        await Future<void>.delayed(const Duration(milliseconds: 75));
        expect(book.persistedBytes, 0);
        expect(slow.closed, false);
        expect(coordinator.metrics['source_peer1_cancelled'] ?? 0, 0);
        expect(coordinator.metrics['queue_pressure_rescues'] ?? 0, 0);
        expect(book.repeatReservedBytes, 0);
        expect(coordinator.activeRequestOwners, 1);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
    },
  );

  for (final outcome in ['refill', 'wait-expired', 'bodyless', 'seed-only']) {
    test('tail refill gives a moving provider bounded time: $outcome', () async {
      await setup(pieces: 5, lastPieceBytes: chunk, lookahead: 128);
      final owner = <int, String>{};
      final replies = <int, Completer<void>>{};
      final progress = <int, void Function(int)>{};
      _LeadSelectiveSource source(String id, bool Function(int) owns) =>
          _LeadSelectiveSource(
            writer,
            (_, _) async => throw StateError('use progress reader'),
            id,
            owns,
            capacityLimit: 1,
            readWithProgress: (index, token, report) async {
              expect(owner.containsKey(index), false, reason: 'unique request');
              owner[index] = id;
              final reply = replies[index] = Completer<void>();
              progress[index] = report;
              await Future.any([reply.future, token.whenCancel]);
              if (token.isCancelled) throw P8PLeaseCancelled();
              report(chunk);
              return piece(index);
            },
          );

      var offerTail = false;
      coordinator.add(
        source(
          'ordinary',
          (index) =>
              index == 0 ||
              index == 2 ||
              index == 3 ||
              offerTail && index == 4 && outcome != 'seed-only',
        ),
        ordinaryPeer: true,
      );
      coordinator.add(
        source('seed', (index) => index == 1 || offerTail && index == 4),
      );

      Future<void> prove(P8PSourceRequest? request, int index, int elapsed) async {
        expect(request, isNotNull);
        await until(() => replies.containsKey(index));
        now += elapsed;
        replies[index]!.complete();
        await request!.verified;
        await request.stopped;
      }

      await prove(coordinator.probe(0, 'ordinary'), 0, 100000);
      await prove(coordinator.probe(1, 'seed'), 1, 175000);
      await prove(coordinator.prefetchDuringHandoff(2, 'ordinary'), 2, 100000);

      final completion = coordinator.run(active: () => true);
      try {
        await until(() => progress.containsKey(3));
        if (outcome != 'bodyless') progress[3]!(3 * chunk ~/ 4);
        offerTail = true;
        coordinator.sourceCapacityChanged();
        if (outcome == 'refill' || outcome == 'wait-expired') {
          await until(
            () =>
                coordinator.metrics['tail_refill_waits'] == 1 ||
                owner.containsKey(4),
          );
          expect(owner.containsKey(4), false);
          if (outcome == 'refill') {
            now += 25000;
            replies[3]!.complete();
          } else {
            // Even fresh body progress cannot extend the 125 ms wait.
            now += 125001;
            progress[3]!(7 * chunk ~/ 8);
            coordinator.sourceCapacityChanged();
          }
        }

        await until(() => owner.containsKey(4));
        expect(owner[4], outcome == 'refill' ? 'ordinary' : 'seed');
        expect(
          coordinator.metrics['tail_refill_waits'] ?? 0,
          outcome == 'refill' || outcome == 'wait-expired' ? 1 : 0,
        );
        now += 100000;
        if (!replies[3]!.isCompleted) replies[3]!.complete();
        replies[4]!.complete();
        expect(await completion, true);
        expect(await store.completeAndVerified(), true);
        expect(book.repeatReservedBytes, 0);
        expect(book.reservations, 0);
        expect(coordinator.activeRequestOwners, 0);
      } finally {
        await coordinator.close();
        await completion;
      }
    });
  }

  test('ready bytes do not buy another slow request near completion', () async {
    await setup(lookahead: 128, hedgeAfter: const Duration(seconds: 8));
    final replies = <Completer<void>>[];
    final slowCalls = <int>[];
    final slow = P8PHttpPieceSource(writer, (index, token) async {
      slowCalls.add(index);
      final reply = Completer<void>();
      replies.add(reply);
      await Future.any([
        reply.future,
        token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
      ]);
      return piece(index);
    }, id: 'proven-slow');
    coordinator.add(slow, ordinaryPeer: true, diagnosticAlias: 'peer1');
    var active = true;
    final run = coordinator.run(active: () => active);
    try {
      await until(() => replies.length == 1);
      now = 2000000;
      replies.first.complete();
      await until(() => replies.length == 2);
      final fast = P8PHttpPieceSource(writer, (index, _) async {
        now += 100000;
        return piece(index);
      });
      coordinator.add(fast, diagnosticAlias: 'https');
      await until(
        () => book.persistedPieces == 1 && book.readyReservations == 30,
      );
      expect(book.persistedPieces, 1);
      expect(now, lessThan(8000000));
      replies[1].complete();
      expect(await run.timeout(const Duration(seconds: 4)), true);
      expect(
        slowCalls,
        [0, 1],
        reason:
            'Thirty already verified pieces cannot justify waiting for a third slow piece',
      );
      expect(coordinator.metrics['source_peer1_verified_bytes'], 2 * chunk);
      expect(await store.completeAndVerified(), true);
      expect(book.reservations, 0);
      expect(coordinator.activeRequestOwners, 0);
    } finally {
      active = false;
      await coordinator.close();
      await run;
    }
  });

  for (final outcome in ['complete', 'cancel', 'hedge']) {
    test(
      'bounded pipeline continues behind a slow first piece: $outcome',
      () async {
        await setup();
        final release = Completer<void>();
        final slowCalls = <int>[];
        final fastCalls = <int>[];
        final slow = P8PHttpPieceSource(
          writer,
          (_, _) async => throw StateError('use progress reader'),
          id: 'ordinary-slow',
          readWithProgress: (index, token, progress) async {
            slowCalls.add(index);
            progress(196608);
            await Future.any([
              release.future,
              token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
            ]);
            return piece(index);
          },
        );
        final fast = P8PHttpPieceSource(writer, (index, _) async {
          fastCalls.add(index);
          return piece(index);
        });
        coordinator.add(slow, ordinaryPeer: true, diagnosticAlias: 'peer1');
        coordinator.add(fast, diagnosticAlias: 'https');
        var active = true;
        final run = coordinator.run(active: () => active);
        try {
          await until(() => book.reservations >= 24 && slowCalls.length == 1);
          expect(book.persistedPieces, 0);
          expect(fastCalls.any((index) => index >= 16), true);
          expect(slow.closed, false);
          expect(coordinator.metrics['warming_requests'] ?? 0, 0);
          expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
          expect(book.reservations, lessThanOrEqualTo(32));
          expect(book.reservedBytes, lessThanOrEqualTo(32 * chunk));
          now = 400000;
          coordinator.poll();
          await Future<void>.delayed(const Duration(milliseconds: 50));
          expect(slow.closed, false);
          expect(coordinator.metrics['prefix_rescues'] ?? 0, 0);
          if (outcome == 'cancel') {
            active = false;
            await coordinator.close();
            expect(await run, false);
            expect(book.reservations, 0);
            expect(coordinator.activeRequestOwners, 0);
            expect(book.persistedBytes, 0);
            expect(await store.completeAndVerified(), false);
            return;
          }
          if (outcome == 'hedge') {
            now = 1600000;
            await until(() => fastCalls.contains(0));
            await until(() => book.persistedPieces > 0);
            expect(
              slow.closed,
              false,
              reason:
                  'A winning request hedge must not retire the whole ordinary node',
            );
            expect(book.repeatReservedBytes, chunk);
          }
          release.complete();
          expect(await run.timeout(const Duration(seconds: 8)), true);
          expect(await store.completeAndVerified(), true);
          expect(
            persisted,
            List<int>.generate(manifest.pieceHashes.length, (i) => i),
          );
          if (outcome == 'complete') {
            expect(
              coordinator.metrics['source_peer1_verified_bytes'],
              greaterThanOrEqualTo(chunk),
            );
          }
          expect(
            coordinator.metrics['peak_physical_requests'],
            lessThanOrEqualTo(8),
          );
          expect(book.peakReservations, lessThanOrEqualTo(32));
          expect(book.repeatReservedBytes, lessThanOrEqualTo(2 * chunk));
          expect(book.reservations, 0);
          expect(coordinator.activeRequestOwners, 0);
        } finally {
          active = false;
          if (!release.isCompleted) release.complete();
          await coordinator.close();
          await run;
        }
      },
    );
  }

  test(
    'late unproven node receives the bounded far edge instead of an early gap',
    () async {
      await setup();
      final fast = P8PHttpPieceSource(writer, (index, _) async {
        await Future<void>.delayed(const Duration(milliseconds: 15));
        return piece(index);
      });
      coordinator.add(fast, diagnosticAlias: 'https');
      var active = true;
      final run = coordinator.run(active: () => active);
      int? allocatedAhead;
      final slow = P8PHttpPieceSource(writer, (index, token) async {
        allocatedAhead = index - book.persistedPieces;
        await token.whenCancel;
        throw P8PLeaseCancelled();
      }, id: 'new-ordinary');
      try {
        await until(() => book.persistedPieces >= 2);
        expect(
          coordinator.add(slow, ordinaryPeer: true, diagnosticAlias: 'peer1'),
          true,
        );
        await until(() => allocatedAhead != null);
        expect(allocatedAhead, 31);
        expect(coordinator.activeRequestOwners, lessThanOrEqualTo(8));
        expect(book.reservations, lessThanOrEqualTo(32));
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
    },
  );

  test(
    'bounded pipeline ramps only after two verified source deliveries',
    () async {
      await setup(pieces: 8);
      final calls = <int>[];
      final replies = <int, Completer<void>>{};
      final source = P8PHttpPieceSource(
        writer,
        (_, _) async => throw StateError('use progress reader'),
        id: 'ordinary-durable',
        readWithProgress: (index, token, progress) async {
          calls.add(index);
          final reply = replies[index] = Completer<void>();
          progress(196608);
          await Future.any([
            reply.future,
            token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
          ]);
          return piece(index);
        },
      );
      coordinator.add(source, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        await until(() => calls.length == 1);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(calls, [
          0,
        ], reason: 'Partial data cannot grant extra pipeline credit');
        replies[0]!.complete();
        await until(() => calls.length == 2);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(
          calls,
          [0, 1],
          reason:
              'One successful piece cannot multiply a subsequent failed body',
        );
        replies[1]!.complete();
        await until(() => calls.length == 4);
        expect(coordinator.activeRequestOwners, 2);
        expect(coordinator.metrics['source_peer1_verified_bytes'], 2 * chunk);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
      expect(book.reservations, 0);
      expect(coordinator.activeRequestOwners, 0);
    },
  );

  test(
    'slow verified source retains one request within the original deadline',
    () async {
      await setup(pieces: 8);
      final calls = <int>[];
      final replies = <int, Completer<void>>{};
      final source = P8PHttpPieceSource(writer, (index, token) async {
        calls.add(index);
        final reply = replies[index] = Completer<void>();
        await Future.any([
          reply.future,
          token.whenCancel.then<void>((_) => throw P8PLeaseCancelled()),
        ]);
        return piece(index);
      }, id: 'slow-verified');
      coordinator.add(source, ordinaryPeer: true, diagnosticAlias: 'peer1');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        for (var index = 0; index < 2; index++) {
          await until(() => calls.length == index + 1);
          now += 4000000;
          replies[index]!.complete();
        }
        await until(() => calls.length == 3);
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(calls, [0, 1, 2]);
        expect(coordinator.activeRequestOwners, 1);
        expect(coordinator.metrics['source_peer1_verified_bytes'], 2 * chunk);
        expect(coordinator.metrics['source_failures'] ?? 0, 0);
      } finally {
        active = false;
        await coordinator.close();
        await run;
      }
    },
  );

  test('a uniquely held piece is eligible before the far edge', () async {
    await setup(pieces: 16, lookahead: 128);
    final fast = _SelectivePieceSource(
      writer,
      (index, _) async {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        return piece(index);
      },
      'https',
      (index) => index != 5,
    );
    final calls = <int>[];
    final unique = _SelectivePieceSource(
      writer,
      (index, _) async {
        calls.add(index);
        return piece(index);
      },
      'unique-ordinary',
      (index) => index == 5,
    );
    coordinator.add(fast, diagnosticAlias: 'https');
    coordinator.add(unique, ordinaryPeer: true, diagnosticAlias: 'peer1');
    expect(await coordinator.run(active: () => true), true);
    expect(calls, [5]);
    expect(await store.completeAndVerified(), true);
    expect(coordinator.metrics['source_peer1_verified_bytes'], chunk);
    expect(coordinator.activeRequestOwners, 0);
    expect(book.reservations, 0);
  });

  test(
    'verified requests retain physical ownership until their actual stop',
    () async {
      await setup(pieces: 16);
      final source = _HeldPhysicalStopSource(writer, piece);
      coordinator.add(source, diagnosticAlias: 'seed');
      var active = true;
      final run = coordinator.run(active: () => active);
      try {
        await until(
          () => source.started.length == 9 && book.persistedPieces == 9,
        );
        expect(book.activeReservations, 0);
        expect(coordinator.activeRequestOwners, 7);
        await Future<void>.delayed(const Duration(milliseconds: 75));
        expect(
          source.started.length,
          9,
          reason: 'An acknowledged SHA is not a stopped native request owner',
        );
        expect(coordinator.metrics['peak_physical_requests'], 7);
        source.releaseStops();
        await until(() => source.started.length > 9);
        active = false;
        await coordinator.close();
        await run;
        expect(coordinator.activeRequestOwners, 0);
        expect(book.reservations, 0);
      } finally {
        active = false;
        source.releaseStops();
        await coordinator.close();
        await run;
      }
    },
  );

  test('failed starts retain the physical bound until actual close', () async {
    await setup(pieces: 16);
    final held = _HeldPhysicalStopSource(
      writer,
      piece,
      servedBefore: 8,
      requestCapacity: 6,
    );
    coordinator.add(held, diagnosticAlias: 'seed');
    var active = true;
    final run = coordinator.run(active: () => active);
    final failed = [
      for (var i = 0; i < 3; i++) _ThrowAfterStartSource('fail-$i'),
    ];
    try {
      await until(() => held.started.length == 8 && book.persistedPieces == 8);
      for (var i = 0; i < failed.length; i++) {
        expect(coordinator.add(failed[i], ordinaryPeer: true), true);
      }
      await until(() => failed.where((source) => source.started).length == 1);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(failed[1].started, false);
      expect(failed[2].started, false);
      expect(coordinator.activeRequestOwners, 7);
      expect(coordinator.metrics['peak_physical_requests'], 7);
      failed[0].release.complete();
      await until(() => failed[1].started);
      expect(failed[2].started, false);
      expect(coordinator.activeRequestOwners, 7);
    } finally {
      active = false;
      for (final source in failed) {
        if (!source.release.isCompleted) source.release.complete();
      }
      held.releaseStops();
      await coordinator.close();
      await run;
    }
    expect(coordinator.activeRequestOwners, 0);
    expect(book.reservations, 0);
  });
}

class _HeldPhysicalStopSource implements P8PPieceSource {
  _HeldPhysicalStopSource(
    this.writer,
    this.piece, {
    this.servedBefore,
    this.requestCapacity = 8,
  });
  final P8POrderedWriter writer;
  final Uint8List Function(int) piece;
  final int? servedBefore;
  final int requestCapacity;
  final started = <int>[];
  final _stops = <Completer<void>>[];
  bool _closed = false;
  @override
  String get id => 'held-physical';
  @override
  int get capacity => requestCapacity;
  @override
  bool get closed => _closed;
  @override
  bool canServe(int index) =>
      !_closed && (servedBefore == null || index < servedBefore!);
  @override
  P8PSourceRequest start(P8PLease lease) {
    started.add(lease.index);
    final stop = Completer<void>();
    _stops.add(stop);
    if (!writer.submit(lease, piece(lease.index))) {
      throw StateError('The controlled request must be accepted');
    }
    // Complete the initial two proof requests normally; later verified
    // requests deliberately retain their physical owner until releaseStops.
    if (started.length <= 2) stop.complete();
    return P8PSourceRequest(
      lease,
      Future.value(),
      stop.future,
      () {},
      receivedBytes: () => lease.bytes,
    );
  }

  void releaseStops() {
    for (final stop in _stops) {
      if (!stop.isCompleted) stop.complete();
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    releaseStops();
  }
}

class _ThrowAfterStartSource implements P8PPieceSource {
  _ThrowAfterStartSource(this.id);
  @override
  final String id;
  final release = Completer<void>();
  bool started = false;
  @override
  int get capacity => 1;
  @override
  bool get closed => release.isCompleted;
  @override
  bool canServe(int index) => !closed;
  @override
  P8PSourceRequest start(P8PLease lease) {
    started = true;
    throw StateError('native operation started before adapter threw');
  }

  @override
  Future<void> close() => release.future;
}

class _SelectivePieceSource extends P8PHttpPieceSource {
  _SelectivePieceSource(super.writer, super.read, String name, this.owns)
    : super(id: name);
  final bool Function(int) owns;
  @override
  bool canServe(int index) => super.canServe(index) && owns(index);
}

class _ControlledPipelineSource implements P8PPieceSource {
  _ControlledPipelineSource(
    this.id,
    this.writer,
    this.piece, {
    required this.initialProgress,
    this.owns,
  });
  @override
  final String id;
  final P8POrderedWriter writer;
  final Uint8List Function(int) piece;
  final int initialProgress;
  final bool Function(int)? owns;
  final tickets = <_ControlledPipelineTicket>[];
  bool _closed = false;
  @override
  int get capacity => 2;
  @override
  bool get closed => _closed;
  @override
  bool canServe(int index) =>
      !_closed &&
      index >= 0 &&
      index < writer.book.pieceCount &&
      (owns?.call(index) ?? true);
  @override
  P8PSourceRequest start(P8PLease lease) {
    if (_closed ||
        tickets.where((t) => !t.stopped.isCompleted).length >= 2 ||
        lease.source != id ||
        !writer.book.accepts(lease)) {
      throw StateError('invalid controlled request');
    }
    final ticket = _ControlledPipelineTicket(
      lease,
      writer,
      piece,
      initialProgress,
    );
    tickets.add(ticket);
    return P8PSourceRequest(
      lease,
      ticket.verified.future,
      ticket.stopped.future,
      ticket.cancel,
      receivedBytes: () => ticket.received,
      drainingAfterCancel: () => ticket.drainingAfterCancel,
    );
  }

  @override
  Future<void> close() async {
    _closed = true;
    for (final ticket in tickets.where((t) => !t.stopped.isCompleted)) {
      ticket.cancel();
    }
    await Future.wait(tickets.map((t) => t.stopped.future));
  }

  void forceStop() {
    _closed = true;
    for (final ticket in tickets.where((t) => !t.stopped.isCompleted)) {
      ticket.cancel();
      ticket.releaseStop();
    }
  }
}

class _ControlledPipelineTicket {
  _ControlledPipelineTicket(this.lease, this.writer, this.piece, this.received);
  final P8PLease lease;
  final P8POrderedWriter writer;
  final Uint8List Function(int) piece;
  final verified = Completer<void>(), stopped = Completer<void>();
  int received;
  bool holdStopOnCancel = false, cancelCalled = false;
  bool drainingAfterCancel = false;
  void deliver({bool stop = true}) {
    final bytes = piece(lease.index);
    if (!writer.submit(lease, bytes)) {
      throw StateError('controlled SHA delivery rejected');
    }
    received = bytes.length;
    verified.complete();
    if (stop) releaseStop();
  }

  void cancel() {
    cancelCalled = true;
    writer.book.cancel(lease);
    if (!verified.isCompleted) verified.completeError(P8PLeaseCancelled());
    if (!holdStopOnCancel) releaseStop();
  }

  void releaseStop() {
    if (!stopped.isCompleted) {
      writer.book.acknowledgeStopped(lease);
      stopped.complete();
    }
  }
}

class _OneReadyWindowSource extends P8PHttpPieceSource {
  _OneReadyWindowSource(super.writer, super.read, {required super.id});
  @override
  bool canServe(int index) => index <= 9 && super.canServe(index);
}

class _IdleSlotHttpSource extends P8PHttpPieceSource {
  _IdleSlotHttpSource(
    super.writer,
    super.read, {
    required this.capacityLimit,
    super.id,
    super.readWithProgress,
  });
  final int capacityLimit;
  @override
  int get capacity => capacityLimit;
}

class _LeadSelectiveSource extends P8PHttpPieceSource {
  _LeadSelectiveSource(
    super.writer,
    super.read,
    String name,
    this.owns, {
    super.readWithProgress,
    super.mayReadLocalCache,
    this.capacityLimit = 2,
  }) : super(id: name);
  final bool Function(int) owns;
  final int capacityLimit;
  @override
  int get capacity => capacityLimit;
  @override
  bool canServe(int index) => super.canServe(index) && owns(index);
}
