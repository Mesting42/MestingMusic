import 'dart:async';
import 'dart:math';

import 'diagnostics.dart';
import 'leases.dart';
import 'lifecycle_trace.dart';
import 'ordered_writer.dart';
import 'source_goodput.dart';
import 'sources.dart';

typedef _VerifiedRange = ({
  int index,
  double bytesPerMicrosecond,
  int verifiedAt,
});
typedef _PieceProof = ({int index, int at});

class _SourceState {
  _SourceState(this.source, this.diagnosticAlias, this.ordinaryPeer);
  final P8PPieceSource source;
  final String? diagnosticAlias;
  final bool ordinaryPeer;
  int diagnosticRequests = 0, diagnosticVerifiedBytes = 0;
  int diagnosticCancelled = 0, diagnosticFailures = 0, diagnosticBusyMicros = 0;
  int? diagnosticBusySince;
  final goodput = P8PSourceGoodput();
  _VerifiedRange? previousRange, verifiedRange;
  double? get bytesPerMicrosecond => goodput.bytesPerMicrosecond;
  int get lastSample => goodput.lastSampleMicros ?? 0;
  int get samples => goodput.samples;
  _PieceProof? latestProof, previousProof;
  bool failed = false;
  bool closingRequested = false;
  int availableAfterMicros = 0;
  int prefixRecoveries = 0;
  int? recoveryPrefix, recoveryProbe;
  bool get recovering => recoveryPrefix != null;
  final jobs = <int, _Job>{};
  final prefixRaces = <_Job>{};
  bool get sharesRtcTransport => ordinaryPeer || source is P8PRtcPieceSource;
  final diagnosticEvents = <P8PDiagnosticCode>{};
}

class _Job {
  _Job(this.request, this.source, {this.latePeerTrial = false})
    : lastProgressMicros = request.lease.startedMicros;
  final P8PSourceRequest request;
  final _SourceState source;
  final bool latePeerTrial;
  bool cancelled = false, verified = false;
  bool httpsHedged = false;
  int? cancelAt;
  int? tailRefillWaitAt;
  int? prefixSinceMicros;
  int receivedBytes = 0, lastProgressMicros;
  int? prefixRateWindowMicros, prefixRecentRateAt;
  int prefixRateWindowBytes = 0;
  double? prefixRecentRate;
  double? prefixLastIncrementRate;
  int? prefixLastIncrementAt;
}

/// Fine scheduling keeps physical requests distinct from verified ready buffers.
/// Legacy callers keep four combined slots. Prefetch uses explicit, bounded
/// physical and ready limits without skipping ownership of a missing prefix.
class P8PCoordinator {
  P8PCoordinator(
    this.writer, {
    required this.clockMicros,
    this.requestTimeout = const Duration(seconds: 8),
    this.hedgeAfter = const Duration(seconds: 1),
    this.stopGrace = const Duration(seconds: 1),
    this.onDiagnostic,
    this.onLifecycle,
    this.onSourceFailed,
    this.hasRecentHttpsProgress,
    this.enableShortFinalPieceHedge = false,
    this.enableOvertakenPeerHttpsRescue = false,
    this.androidMixedDownload = false,
  });
  final P8POrderedWriter writer;
  final int Function() clockMicros;
  final Duration requestTimeout, hedgeAfter, stopGrace;
  final P8PDiagnosticObserver? onDiagnostic;
  final P8PLifecycleObserver? onLifecycle;
  final void Function(String source)? onSourceFailed;
  final bool Function()? hasRecentHttpsProgress;
  final bool enableShortFinalPieceHedge;
  final bool enableOvertakenPeerHttpsRescue;
  final bool androidMixedDownload;
  int _snapshotSequence = 0;
  int _unregisteredOwners = 0;
  int get activeRequestOwners => _jobs.length + _unregisteredOwners;
  bool get _canAllocate =>
      !_closed &&
      !book.closed &&
      !book.complete &&
      activeRequestOwners < book.maxReservations &&
      book.reservations < book.maxBufferedReservations;
  bool get _canPrefetch =>
      _canAllocate &&
      (!book.prefetchEnabled ||
          activeRequestOwners <
                  min(
                    book.maxReservations,
                    max(1, book.maxReservations - 1) + (_ownsPeerSpare ? 1 : 0),
                  ) &&
              book.reservations < max(1, book.maxBufferedReservations - 1));
  P8PLeaseBook get book => writer.book;
  final _sources = <String, _SourceState>{};
  final _retiredSources = <String, _SourceState>{};
  final _jobs = <int, _Job>{};
  _Job? _peerSpare;
  bool _peerSpareReturned = false;
  bool _seedHandoffRescued = false;
  bool _stalledPeerRescued = false;
  bool _overtakenSeedRescued = false;
  bool _shortFinalPieceHedged = false;
  bool get _rescueCreditSpent =>
      book.repeatBudgetBytes > 0 &&
      book.repeatReservedBytes >= book.repeatBudgetBytes;
  bool get _ownsPeerSpare =>
      _peerSpare != null &&
      identical(_jobs[_peerSpare!.request.lease.id], _peerSpare);
  final _cleanup = <Future<void>>[];
  Completer<void>? _wake;
  bool _closed = false;
  int? _pendingHttpsPrefix;
  Future<void>? _closing;
  final _metrics = <String, int>{};
  // Only six fixed local aliases are exported; opaque source/session IDs
  // never become metric keys. Reading this snapshot cannot change scheduling,
  // goodput samples, ownership, clocks or source availability.
  Map<String, int> get metrics => Map.unmodifiable({
    ..._metrics,
    ...writer.writeGapMetrics,
    for (final state in [..._retiredSources.values, ..._sources.values])
      if (state.diagnosticAlias case final String alias) ...{
        'source_${alias}_requests': state.diagnosticRequests,
        'source_${alias}_verified_bytes': state.diagnosticVerifiedBytes,
        'source_${alias}_busy_us': state.diagnosticBusyMicros,
        'source_${alias}_cancelled': state.diagnosticCancelled,
        'source_${alias}_failures': state.diagnosticFailures,
      },
  });
  void _count(String key, [int value = 1]) =>
      _metrics.update(key, (old) => old + value, ifAbsent: () => value);

  /// A live source has delivered a SHA-verified piece, rather than just hello.
  bool hasVerifiedSource(String id) {
    final state = _sources[id];
    return state != null && !state.failed && state.samples > 0;
  }

  /// A failed startup probe can be a normally acknowledged lease timeout.
  /// Retire that unproven source without treating cancellation as a wire fault;
  /// its physical requests and native owner still have to stop before reuse.
  void rejectUnprovenSource(String id) {
    final state = _sources[id];
    if (_closed || state == null || state.samples > 0) return;
    _closeSource(state, P8PDiagnosticCode.sourceStopped);
  }

  void _notify() {
    if (_wake?.isCompleted == false) _wake!.complete();
  }

  /// Wake a pending scheduling pass after a source opens another slot.
  void sourceCapacityChanged() => _notify();

  void _markFailed(_SourceState state) {
    if (state.failed) return;
    state.failed = true;
    onSourceFailed?.call(state.source.id);
  }

  void _observe(_SourceState state, P8PDiagnosticCode reason, [_Job? job]) {
    // At most one of each fixed event per source for this coordinator.
    if (!state.diagnosticEvents.add(reason)) return;
    observeP8P(
      onDiagnostic,
      P8PSourceDiagnostic(
        reason,
        alias: state.diagnosticAlias,
        actualBytes: job?.request.receivedBytes,
        expectedBytes: job?.request.lease.bytes,
      ),
    );
  }

  P8PDiagnosticCode _cancelReason(_Job job) =>
      clockMicros() >= job.request.lease.deadlineMicros
      ? P8PDiagnosticCode.requestDeadlineExceeded
      : P8PDiagnosticCode.requestCancelled;

  bool add(
    P8PPieceSource source, {
    String? diagnosticAlias,
    bool ordinaryPeer = false,
  }) {
    if (_closed ||
        source.closed ||
        _sources.containsKey(source.id) ||
        _retiredSources.containsKey(source.id) ||
        _sources.length >= 4 ||
        _sources.length + _retiredSources.length >= 6) {
      return false;
    }
    final alias =
        const {
              'peer1',
              'peer2',
              'peer3',
              'peer4',
              'seed',
              'https',
            }.contains(diagnosticAlias) &&
            ![
              ..._retiredSources.values,
              ..._sources.values,
            ].any((state) => state.diagnosticAlias == diagnosticAlias)
        ? diagnosticAlias
        : null;
    _sources[source.id] = _SourceState(source, alias, ordinaryPeer);
    _notify();
    return true;
  }

  /// A failed source frees admission only after its real close and all request
  /// owners stop. Keep its metrics and identity consumed for this task. Four
  /// live sources and six lifetime records cover HTTPS, seed and four peers.
  Future<bool> retireFailedSource(String id) async {
    final state = _sources[id];
    if (_closed || state == null || !(state.failed || state.source.closed)) {
      return false;
    }
    try {
      _closeSource(state, P8PDiagnosticCode.sourceStopped);
      await state.source.close();
      await Future.wait(state.jobs.values.map((job) => job.request.stopped));
    } catch (_) {
      // Failed or pending physical disposal never grants replacement capacity.
      return false;
    }
    if (_closed || state.jobs.isNotEmpty || !identical(_sources[id], state)) {
      return false;
    }
    _sources.remove(id);
    _retiredSources[id] = state;
    _notify();
    return true;
  }

  int _queuedBytes(_SourceState state) => state.jobs.values.fold(0, (sum, job) {
    // Progress discounts pending transfer work, not slot ownership or the
    // verified-goodput sample. A cancelling owner stays conservatively full
    // until it physically stops; invalid progress never reaches this counter.
    final remaining = job.cancelled
        ? job.request.lease.bytes
        : job.verified
        ? 0
        : job.request.lease.bytes - job.receivedBytes;
    return sum + remaining;
  });

  Iterable<P8PLease> _uniqueSiblings(_SourceState state, int prefix) sync* {
    for (final job in state.jobs.values) {
      final lease = job.request.lease;
      if (lease.index == prefix ||
          book.phase(lease.index) != P8PPiecePhase.leased) {
        continue;
      }
      final covered = _jobs.values.any(
        (other) =>
            !identical(other.source, state) &&
            !other.source.failed &&
            !other.source.source.closed &&
            !other.cancelled &&
            other.request.lease.index == lease.index &&
            book.accepts(other.request.lease),
      );
      if (!covered) yield lease;
    }
  }

  bool _canReplaceSiblings(_SourceState state, int prefix, int credit) {
    for (final lease in _uniqueSiblings(state, prefix)) {
      if (!book.canRetry(lease.index) || lease.bytes > credit) return false;
      credit -= lease.bytes;
    }
    return true;
  }

  // A losing RTC request without a cancel acknowledgement closes its whole
  // channel. Keep enough credit for the unique siblings of either loser.
  bool _canCoverPrefixRace(
    _Job owner,
    _SourceState replacement, {
    bool coveringDrainingSibling = false,
  }) {
    if (!book.prefetchEnabled) return true;
    final prefix = owner.request.lease;
    final afterRace =
        book.repeatBudgetBytes - book.repeatReservedBytes - prefix.bytes;
    // Once a winner advances the prefix its loser may still be waiting for
    // the physical stop. Defer the next optional race if it would overlap
    // an earlier cancellation with unique work on that channel.
    for (final state in _sources.values) {
      for (final race in state.prefixRaces) {
        final lease = race.request.lease;
        if (book.leasePhase(lease) == P8PLeasePhase.cancelling &&
            _uniqueSiblings(state, lease.index).any(
              (sibling) =>
                  !coveringDrainingSibling || !identical(sibling, prefix),
            )) {
          return false;
        }
      }
    }
    for (final state in [owner.source, replacement]) {
      if (state.sharesRtcTransport &&
          !_canReplaceSiblings(state, prefix.index, afterRace)) {
        return false;
      }
    }
    return true;
  }

  bool _canAddDuringRace(_SourceState state, int index) {
    for (final race in state.prefixRaces) {
      final lease = race.request.lease;
      final phase = book.leasePhase(lease);
      if (phase == null) continue;
      if (phase == P8PLeasePhase.cancelling) return false;
      // A first request costs credit only if this transport subsequently
      // closes. A retry also charges its body when admitted.
      final required = book.repeatBytesForStartAndRetry(index);
      if (required == null) return false;
      final credit =
          book.repeatBudgetBytes - book.repeatReservedBytes - required;
      if (credit < 0 || !_canReplaceSiblings(state, lease.index, credit)) {
        return false;
      }
    }
    return true;
  }

  int _tailRecoveryMicros(_Job job, _SourceState replacement, double estimate) {
    final unit = job.request.progressUnitBytes;
    final remaining = job.request.lease.bytes - job.receivedBytes;
    if (unit <= 0 ||
        unit > 64 * 1024 ||
        job.receivedBytes <= 0 ||
        remaining <= 0 ||
        remaining > min(unit, job.request.lease.bytes ~/ 4) ||
        clockMicros() - replacement.lastSample >
            P8PSourceGoodput.sampleTtlMicros) {
      return 0;
    }
    // A nearly complete RTC message may be waiting for one recovery round.
    // Price that wait using the alternative's verified whole-piece cost,
    // capped at one existing rescue interval. Never change the hard lease,
    // request slots, verification rules or source's measured goodput.
    return min(hedgeAfter.inMicroseconds, estimate.ceil());
  }

  bool _hasRecentGoodput(_SourceState state, int now) =>
      !state.recovering &&
      state.samples > 0 &&
      now - state.lastSample <= P8PSourceGoodput.sampleTtlMicros;

  int _capacity(_SourceState state, int now) {
    if (state.recovering) return 1;
    if (book.prefetchEnabled &&
        (!_hasRecentGoodput(state, now) || state.samples < 2)) {
      // One first piece, or partial body progress, is insufficient proof for
      // multiple outstanding failures. Ramp only after two verified pieces;
      // the wider ready queue lets other sources continue in the meantime.
      return 1;
    }
    if (book.prefetchEnabled && state.bytesPerMicrosecond != null) {
      // Price new work after the remaining bytes of every physical owner.
      // Contiguous body progress shortens that queue without earning a rate
      // sample or releasing an owner. A nearly delivered piece therefore
      // need not drain completely before its next bounded request is queued.
      // The two verified proofs, half-time budget and source limit stay fixed.
      final headroom =
          requestTimeout.inMicroseconds * state.bytesPerMicrosecond! / 2 -
          _queuedBytes(state);
      final additional = max(0, (headroom / book.pieceBytes).floor());
      return min(state.source.capacity, max(1, state.jobs.length + additional));
    }
    return state.samples == 0 ? 1 : state.source.capacity;
  }

  bool get _separateSelectionDistance =>
      book.prefetchEnabled &&
      book.lookaheadPieces > book.maxBufferedReservations;

  int _furthestMissingIndex() {
    for (
      var index =
          min(book.pieceCount, book.persistedPieces + book.lookaheadPieces) - 1;
      index >= book.persistedPieces;
      index--
    ) {
      if (book.phase(index) == P8PPiecePhase.missing) return index;
    }
    return -1;
  }

  int _remainingNetworkBytes(int index, P8PPiecePhase phase) {
    if (phase == P8PPiecePhase.missing) return book.sizeOf(index);
    if (phase != P8PPiecePhase.leased) return 0;

    // Two owners of a hedged piece each receive the same contiguous prefix.
    // Only the most advanced live owner can shorten the remaining transfer.
    var received = 0;
    for (final job in _jobs.values) {
      final lease = job.request.lease;
      if (lease.index == index &&
          !job.cancelled &&
          !job.verified &&
          book.leasePhase(lease) == P8PLeasePhase.active) {
        received = max(received, job.receivedBytes);
      }
    }
    return book.sizeOf(index) - received;
  }

  int _remainingNetworkBytesBefore(int index, {int? stopAtBytes}) {
    var bytes = 0;
    for (var piece = book.persistedPieces; piece < index; piece++) {
      bytes += _remainingNetworkBytes(piece, book.phase(piece));
      if (stopAtBytes != null && bytes >= stopAtBytes) break;
    }
    return bytes;
  }

  // Work already leased exclusively to another lane cannot keep these
  // faster sources busy. Visit physical owners only, once per hedged index.
  int _usableLeadBytes(
    int index,
    int remaining,
    Iterable<_SourceState> faster,
  ) {
    final occupied = <int>{
      for (final job in _jobs.values)
        if (job.request.lease.index < index &&
            book.phase(job.request.lease.index) == P8PPiecePhase.leased)
          job.request.lease.index,
    };
    for (final source in faster) {
      for (final job in source.jobs.values) {
        if (!job.cancelled &&
            book.leasePhase(job.request.lease) == P8PLeasePhase.active) {
          occupied.remove(job.request.lease.index);
        }
      }
    }
    for (final piece in occupied) {
      remaining -= _remainingNetworkBytes(piece, P8PPiecePhase.leased);
    }
    return remaining;
  }

  bool _needsMorePeerLead(
    _SourceState peer,
    int index,
    int now,
    List<_SourceState> candidates,
  ) {
    if (!androidMixedDownload ||
        !writer.positioned ||
        !_separateSelectionDistance ||
        !peer.ordinaryPeer ||
        peer.samples < 2 ||
        peer.source.capacity < 2 ||
        peer.jobs.length != 1) {
      return false;
    }
    final head = peer.jobs.values.single;
    final lease = head.request.lease;
    if (head.verified ||
        head.cancelled ||
        lease.index >= index ||
        (head.receivedBytes > 0 &&
            lease.bytes - head.receivedBytes <= 128 * 1024 &&
            now - head.lastProgressMicros <= 250000)) {
      return false;
    }
    final alternatives = candidates.where(
      (state) =>
            !identical(state, peer) &&
            !state.source.closed &&
            _hasRecentGoodput(state, now),
    ).toList();
    if (alternatives.length < 2) return false;

    // Written-ahead pieces can leave a distant index near the actual next
    // gap. Check unfinished bytes before treating that request as far away.
    final windowBytes = book.maxReservations * book.pieceBytes;
    if (lease.index >= book.persistedPieces + book.maxReservations &&
        _remainingNetworkBytesBefore(lease.index, stopAtBytes: windowBytes) >=
            windowBytes) {
      return false;
    }

    // Two nearby requests can become consecutive gaps on one ordered
    // channel. Leave work for the other lanes between them. Already written
    // pieces and the peer's own queued work provide no separation.
    var bytes = 0;
    for (var piece = lease.index + 1; piece < index; piece++) {
      final phase = book.phase(piece);
      if (phase == P8PPiecePhase.missing &&
          alternatives.any((state) => state.source.canServe(piece))) {
        bytes += book.sizeOf(piece);
      } else if (phase == P8PPiecePhase.leased &&
          alternatives.any(
            (state) => state.jobs.values.any(
              (job) =>
                  job.request.lease.index == piece &&
                  book.accepts(job.request.lease),
            ),
          )) {
        bytes += _remainingNetworkBytes(piece, phase);
      }
      if (bytes >= 2 * book.pieceBytes) return false;
    }
    return true;
  }

  bool _waitForTailRefill(
    _SourceState faster,
    double fasterEstimate,
    double availableEstimate,
    int now,
  ) {
    const waitMicros = 125000;
    if (faster.samples < 2 ||
        !_hasRecentGoodput(faster, now) ||
        faster.jobs.isEmpty ||
        fasterEstimate * 1.25 >= availableEstimate) {
      return false;
    }
    final head = faster.jobs.values.first;
    final lease = head.request.lease;
    if (head.cancelled ||
        head.verified ||
        head.receivedBytes < (lease.bytes + 1) ~/ 2 ||
        now - head.lastProgressMicros >= waitMicros ||
        now + waitMicros >= lease.deadlineMicros ||
        (lease.bytes - head.receivedBytes) /
                faster.bytesPerMicrosecond! >
            waitMicros) {
      return false;
    }
    // Once a single window of network work remains, a slow new owner can
    // become the last piece even if the faster path drains soon. Allow a
    // short refill wait once per progressing owner. Later body progress
    // can keep it eligible, but cannot extend the original wait.
    if (head.tailRefillWaitAt == null) {
      head.tailRefillWaitAt = now;
      _count('tail_refill_waits');
    }
    return now - head.tailRefillWaitAt! < waitMicros;
  }

  _SourceState? _choose(
    int index, {
    String? excluding,
    bool excludeHttps = false,
    String? preferredSource,
    bool usePeerSpare = false,
    int? remainingBytesBefore,
    int? furthestMissing,
  }) {
    final now = clockMicros();
    if (excluding == null && _pendingHttpsPrefix == index) {
      _pendingHttpsPrefix = null;
      final https = _httpsForPrefix(index, now);
      if (https != null) return https;
    }
    var candidates = _sources.values
        .where(
          (state) =>
              !state.failed &&
              (state.prefixRaces.isEmpty || _canAddDuringRace(state, index)) &&
              (!state.recovering ||
                  (excluding == null &&
                      book.persistedPieces > state.recoveryPrefix! &&
                      state.jobs.isEmpty)) &&
              now >= state.availableAfterMicros &&
              state.source.id != excluding &&
              (!excludeHttps || state.source.id != 'https') &&
              state.source.canServe(index),
        )
        .toList();
    if (book.prefetchEnabled && excluding == null) {
      final allCandidates = List<_SourceState>.of(candidates);
      final edge = _separateSelectionDistance
          ? furthestMissing ?? _furthestMissingIndex()
          : min(book.pieceCount, book.persistedPieces + book.lookaheadPieces) -
                1;
      late final remaining =
          remainingBytesBefore ?? _remainingNetworkBytesBefore(index);
      candidates.removeWhere((state) {
        if (_needsMorePeerLead(state, index, now, allCandidates)) {
          _metrics['android_peer_lead_limited'] = 1;
          return true;
        }
        // A first network Range can take longer than several RTC pieces.
        // Give it a physical window of unfinished work ahead of the prefix.
        // Only defer when another proven source covers this exact piece.
        if (state.source.id == 'https') {
          return writer.positioned &&
              _separateSelectionDistance &&
              state.samples == 0 &&
              index != edge &&
              remaining < book.maxReservations * book.pieceBytes &&
              allCandidates.any((other) => _hasRecentGoodput(other, now));
        }
        final faster = allCandidates.where(
          (other) =>
              !identical(other, state) &&
              _hasRecentGoodput(other, now) &&
              (!_hasRecentGoodput(state, now) ||
                  other.bytesPerMicrosecond! > state.bytesPerMicrosecond! * 2),
        );
        if (faster.isEmpty) return false;
        if (_separateSelectionDistance) {
          if (!_hasRecentGoodput(state, now)) return index != edge;
          // Only unfinished network work provides lead time. Already verified
          // buffers must not inflate the time available for a slower source.
          // Once an ordinary peer is materially slower than a proven path,
          // count the other proven paths that can also overtake it. A seed
          // can consume prefix work alongside HTTPS without independently
          // being twice as fast as the peer.
          final drainingSources = writer.positioned && state.ordinaryPeer
              ? allCandidates.where(
                  (other) =>
                      !identical(other, state) &&
                      _hasRecentGoodput(other, now) &&
                      other.bytesPerMicrosecond! > state.bytesPerMicrosecond!,
                )
              : faster;
          final aggregate = drainingSources.fold<double>(
            0,
            (rate, other) => rate + other.bytesPerMicrosecond!,
          );
          final delivery =
              (_queuedBytes(state) + book.sizeOf(index)) /
              state.bytesPerMicrosecond!;
          // A bounded margin leaves time for ordinary variation. Without a
          // useful lead, fast owners take this piece; the slow path stays open.
          final requiredLead = delivery * 1.25;
          if (requiredLead > remaining / aggregate) return true;
          final nearTail =
              book.remainingNetworkPieces <= book.maxBufferedReservations;
          if (!writer.positioned ||
              (!state.ordinaryPeer && (state.jobs.isEmpty || !nearTail)) ||
              remaining - book.maxReservations * book.pieceBytes >=
                  requiredLead * aggregate) {
            return false;
          }
          // The peer's own previous piece is already priced in delivery.
          // It provides no prefix work for faster lanes, even mid-file.
          // The same applies to unrelated outstanding owners when this peer
          // becomes idle and is being considered for its last request.
          final usable = _usableLeadBytes(index, remaining, drainingSources);
          if (requiredLead <= usable / aggregate) return false;
          // Repeated polls of the same gap are a single signal per download.
          if (nearTail) _metrics['tail_queue_limited'] = 1;
          return true;
        }
        // Give an unproven or materially slower ordinary path real work,
        // with a whole bounded window of lead time before it blocks writes.
        if (index != edge) return true;
        if (_hasRecentGoodput(state, now) &&
            book.pieceCount - book.persistedPieces < book.lookaheadPieces) {
          final fastest = faster.reduce(
            (a, b) => a.bytesPerMicrosecond! >= b.bytesPerMicrosecond! ? a : b,
          );
          final remaining = book.fileBytes - book.persistedBytes;
          final otherHorizon = remaining / fastest.bytesPerMicrosecond!;
          final delivery =
              (_queuedBytes(state) + book.sizeOf(index)) /
              state.bytesPerMicrosecond!;
          if (delivery > otherHorizon) return true;
        }
        return false;
      });
    }
    // Give a later peer a chance at the far edge rather than the next gap.
    // A short remaining window still allows a trial, and a peer with unique
    // pieces is always usable. The first peer after a seed is unaffected.
    if (!book.prefetchEnabled &&
        excluding == null &&
        candidates.any((s) => s.ordinaryPeer && _hasRecentGoodput(s, now)) &&
        candidates.any((s) => s.ordinaryPeer && s.samples == 0) &&
        index !=
            min(book.pieceCount, book.persistedPieces + book.maxReservations) -
                1) {
      candidates.removeWhere((s) => s.ordinaryPeer && s.samples == 0);
    }
    if (index == book.persistedPieces && excluding == null) {
      final proven = candidates
          .where((state) => _hasRecentGoodput(state, now))
          .toList();
      // Give a new source one lookahead probe while a recently verified
      // origin owns the writable prefix. If all proven owners are busy,
      // wait for capacity instead of putting a cold probe on that prefix.
      // Without a proven provider, cold origins can still make first proof.
      if (proven.isNotEmpty) candidates = proven;
    }
    final rescue = excluding != null && _separateSelectionDistance;
    double estimate(_SourceState state) {
      if (!_hasRecentGoodput(state, now)) {
        // Cold probes get first choice for new work, never for a rescue
        // that requires a verified rate. Keep them as a last resort only.
        if (rescue) return double.infinity;
        return state.jobs.isEmpty ? -1 : double.infinity;
      }
      final queued = _queuedBytes(state);
      final rate = rescue && state.source.id == 'https'
          ? _recentRangeRate(state, now) ?? state.bytesPerMicrosecond!
          : state.bytesPerMicrosecond!;
      return (queued + book.sizeOf(index)) / rate;
    }

    candidates.sort((a, b) => estimate(a).compareTo(estimate(b)));
    if (candidates.isEmpty) return null;
    if (book.prefetchEnabled) {
      final available = candidates
          .where(
            (state) =>
                state.jobs.length < _capacity(state, now) ||
                usePeerSpare && _spareQueueFitsDeadline(state, index, now),
          )
          .toList();
      if (available.isEmpty) return null;
      if (preferredSource != null) {
        for (final state in available) {
          if (state.source.id == preferredSource) return state;
        }
        return null;
      }
      final fastest = candidates.first;
      final next = available.first;
      if (excluding == null &&
          _separateSelectionDistance &&
          book.remainingNetworkPieces <= book.maxReservations &&
          !identical(fastest, next) &&
          _waitForTailRefill(fastest, estimate(fastest), estimate(next), now)) {
        return null;
      }
      if (excluding == null && index > book.persistedPieces) {
        // Preserve one live opportunity for each ordinary node. A slow first
        // piece must not let a faster peer monopolize every later request.
        final idle = available.where(
          (state) => state.ordinaryPeer && state.jobs.isEmpty,
        );
        if (idle.isNotEmpty) return idle.first;
      }
      return next;
    }
    final best = candidates.first;
    // Wait for a proven fast source rather than filling every free slot with
    // a slower source. Cold origins get one finite probe, not a full queue.
    final capacity = best.recovering || best.samples == 0
        ? 1
        : best.source.capacity;
    return best.jobs.length >= capacity ? null : best;
  }

  void _prefetchProvenPeerPipeline() {
    final rescueCreditSpent = _rescueCreditSpent;
    if (!_separateSelectionDistance ||
        (_peerSpareReturned && !rescueCreditSpent) ||
        _ownsPeerSpare ||
        _unregisteredOwners != 0 ||
        !_canAllocate ||
        book.reservations >= max(1, book.maxBufferedReservations - 1) ||
        (!rescueCreditSpent &&
            book.repeatBudgetBytes - book.repeatReservedBytes <
                2 * book.pieceBytes)) {
      return;
    }
    final now = clockMicros();
    // Both peers already own useful work. Refill the one likely to run out
    // first; a slow peer near its last frame can still have the shorter queue.
    double queuedMicros(_SourceState peer) =>
        _queuedBytes(peer) / peer.bytesPerMicrosecond!;
    final peers =
        _sources.values
            .where(
              (state) =>
                  state.ordinaryPeer &&
                  !state.failed &&
                  !state.recovering &&
                  state.samples >= 2 &&
                  _hasRecentGoodput(state, now) &&
                  state.jobs.length == 1 &&
                  state.source.capacity >= 2,
            )
            .toList()
          ..sort((a, b) => queuedMicros(a).compareTo(queuedMicros(b)));
    for (final peer in peers) {
      if (!_healthyPrefixForPeerSpare(peer, now)) continue;
      final edge = _furthestMissingIndex();
      if (edge <= book.persistedPieces) return;
      final faster = _sources.values.any(
        (other) =>
            !identical(other, peer) &&
            !other.failed &&
            !other.recovering &&
            now >= other.availableAfterMicros &&
            other.source.canServe(edge) &&
            _hasRecentGoodput(other, now) &&
            other.bytesPerMicrosecond! > peer.bytesPerMicrosecond! * 2,
      );
      final current = peer.jobs.values.single;
      final refillAtBodyTail =
          androidMixedDownload &&
          writer.positioned &&
          book.remainingNetworkPieces > book.maxReservations &&
          activeRequestOwners == book.maxReservations - 1 &&
          !current.cancelled &&
          !current.verified &&
          current.receivedBytes >= current.request.lease.bytes ~/ 2 &&
          now - current.lastProgressMicros <= 125000 &&
          queuedMicros(peer) <= 125000;
      if (!faster && !refillAtBodyTail) continue;
      // Normal queues have already had their scheduling pass. A proven peer
      // can use idle room even if another origin cannot fill its own queue;
      // waiting for exactly seven owners unnecessarily keeps that peer serial.
      // Keep one revocable loan within the existing physical bound, source
      // capacity, remaining-deadline and lead-time guards.
      final chosen = _choose(
        edge,
        preferredSource: peer.source.id,
        usePeerSpare: true,
        furthestMissing: edge,
      );
      if (!identical(chosen, peer)) continue;
      final request = _start(edge, peer);
      if (request != null) {
        _peerSpare = _jobs[request.lease.id];
        // Once the finite duplicate credit has been spent, keeping this
        // eighth physical slot idle cannot fund another prefix hedge. Keep
        // the same proven-peer, deadline, ready-buffer and physical bounds,
        // but use it for unique work. Do not cancel that work unless later
        // bodyless-admission refunds can again cover both replacements.
        if (rescueCreditSpent) _count('exhausted_reserve_peer_requests');
        if (!faster && refillAtBodyTail) _count('android_peer_spare_refills');
        return;
      }
    }
  }

  bool _spareQueueFitsDeadline(_SourceState peer, int index, int now) {
    if (!book.prefetchEnabled ||
        !peer.ordinaryPeer ||
        peer.failed ||
        peer.recovering ||
        peer.source.closed ||
        peer.samples < 2 ||
        !_hasRecentGoodput(peer, now) ||
        peer.jobs.length != 1 ||
        peer.source.capacity < 2) {
      return false;
    }
    final current = peer.jobs.values.single;
    if (current.cancelled ||
        current.verified ||
        current.receivedBytes < current.request.lease.bytes ~/ 2 ||
        now - current.lastProgressMicros > 250000 ||
        now >= current.request.lease.deadlineMicros) {
      return false;
    }
    final rate = peer.bytesPerMicrosecond!;
    final currentCost =
        (current.request.lease.bytes - current.receivedBytes) / rate;
    if (currentCost > current.request.lease.deadlineMicros - now) {
      return false;
    }
    // This extra request owns the otherwise idle eighth slot. The original
    // half-deadline rule still prices every normal queue. A moving, proven
    // peer may use three quarters here, retaining two seconds of the existing
    // eight-second deadline for variation; neither lease is extended.
    final queuedCost = (_queuedBytes(peer) + book.sizeOf(index)) / rate;
    return queuedCost <= requestTimeout.inMicroseconds * 3 ~/ 4;
  }

  bool _healthyPrefixForPeerSpare(_SourceState peer, int now) {
    // Disk work that is already verified cannot conceal the next network gap.
    var index = book.persistedPieces;
    while (index < book.pieceCount) {
      final phase = book.phase(index);
      if (phase != P8PPiecePhase.ready &&
          phase != P8PPiecePhase.writing &&
          phase != P8PPiecePhase.persisted) {
        break;
      }
      index++;
    }
    if (index == book.pieceCount || book.phase(index) != P8PPiecePhase.leased) {
      return false;
    }
    final owners = _jobs.values.where(
      (job) =>
          job.request.lease.index == index && !job.cancelled && !job.verified,
    );
    if (owners.length != 1) return false;
    final prefix = owners.single;
    return !identical(prefix.source, peer) &&
        _hasRecentGoodput(prefix.source, now) &&
        prefix.receivedBytes > 0 &&
        now - prefix.lastProgressMicros <= 250000;
  }

  void _returnPeerSpareForStalledPrefix() {
    final spare = _peerSpare;
    if (!_ownsPeerSpare ||
        book.closed ||
        book.complete ||
        _canAllocate ||
        _peerSpareReturned ||
        spare!.cancelled ||
        spare.verified ||
        spare.request.lease.index == book.persistedPieces ||
        book.phase(book.persistedPieces) != P8PPiecePhase.leased) {
      return;
    }
    final owners = _jobs.values.where(
      (job) =>
          job.request.lease.index == book.persistedPieces &&
          !job.cancelled &&
          !job.verified,
    );
    if (owners.length != 1) return;
    final prefix = owners.single;
    // Other requests may have spent credit since the spare was granted.
    // Returning it costs a future retry for both pieces.
    final first = prefix.request.lease;
    final loan = spare.request.lease;
    if (!book.canRetry(first.index) ||
        !book.canRetry(loan.index) ||
        book.repeatBudgetBytes - book.repeatReservedBytes <
            first.bytes + loan.bytes) {
      return;
    }
    final now = clockMicros();
    prefix.prefixSinceMicros ??= now;
    // Keep a healthy optional pipeline through brief prefix gaps. Return it
    // near the existing hedge interval, leaving at most 250ms (one quarter
    // of shorter intervals) for cancellation before prefix rescue is due.
    final hedgeDelay = max(0, hedgeAfter.inMicroseconds);
    final returnAfter = hedgeDelay - min(250000, hedgeDelay ~/ 4);
    if (now - max(prefix.lastProgressMicros, prefix.prefixSinceMicros!) <
        returnAfter) {
      return;
    }
    // A free reservation already allows prefix rescue without discarding
    // unique work. Return the optional tail only when capacity is needed.
    // Return it before the usual prefix hedge is due. Its
    // owner remains counted until the adapter actually stops. One return
    // disables further loans, bounding cancelled tail work for this task.
    _peerSpareReturned = true;
    book.cancel(spare.request.lease);
    spare.cancelled = true;
    spare.cancelAt = now;
    spare.source.diagnosticCancelled++;
    _observe(spare.source, _cancelReason(spare), spare);
    spare.request.cancel();
  }

  bool _coldTrialIsSlower(_Job job, double replacementMicros, int age) {
    // The wider, bounded ready queue lets a moving startup complete while
    // other nodes continue. Idle and hard-deadline rescue remain in force.
    if (book.prefetchEnabled) return false;
    // Startup peers can overlap before either has a verified sample. Once a
    // different ordinary peer proves usable, a faster seed/HTTP replacement
    // is also allowed; a seed alone never retires the first ordinary trial.
    final now = clockMicros();
    final competingPeerNow =
        job.source.ordinaryPeer &&
        _sources.values.any(
          (other) =>
              !identical(other, job.source) &&
              other.ordinaryPeer &&
              !other.failed &&
              !other.source.closed &&
              now >= other.availableAfterMicros &&
              _hasRecentGoodput(other, now) &&
              other.source.canServe(job.request.lease.index),
        );
    final lease = job.request.lease;
    final received = job.receivedBytes;
    final remaining = lease.bytes - received;
    if ((!job.latePeerTrial && !competingPeerNow) ||
        job.source.samples != 0 ||
        age < min(hedgeAfter.inMicroseconds, 250000) ||
        received < min(65536, lease.bytes) ||
        remaining <= lease.bytes ~/ 4 ||
        !book.canRetry(lease.index)) {
      return false;
    }
    // Partial progress estimates remaining work only. It never earns a
    // verified-goodput sample or persisted credit. Use a 2x margin, and leave
    // the last quarter alone so one delayed frame does not discard a piece.
    return age * (remaining / received) > replacementMicros * 2;
  }

  double? _recentRangeRate(_SourceState state, int now) {
    final range = state.verifiedRange;
    if (range == null ||
        now - range.verifiedAt > P8PSourceGoodput.sampleTtlMicros) {
      return null;
    }
    return range.bytesPerMicrosecond;
  }

  _SourceState? _httpsForPrefix(int index, int now) {
    final https = _sources['https'];
    if (https == null ||
        https.source is! P8PHttpPieceSource ||
        https.failed ||
        https.recovering ||
        now < https.availableAfterMicros ||
        !https.source.canServe(index) ||
        https.jobs.length >= (https.samples == 0 ? 1 : https.source.capacity) ||
        !(_recentRangeRate(https, now) != null ||
            (hasRecentHttpsProgress?.call() ?? false)) ||
        !book.canRetry(index)) {
      return null;
    }
    return https;
  }

  // A prefix race can leave the losing channel holding the following gap.
  // Only the earlier losing lease on this same transport links the two.
  _Job? _drainingPrefixRace(_Job owner) {
    final onlyGapLeft = androidMixedDownload && book.remainingNetworkPieces == 1;
    if (!writer.positioned ||
        !_canAllocate ||
        !_separateSelectionDistance ||
        !owner.source.ordinaryPeer ||
        hedgeAfter != const Duration(seconds: 1) ||
        (!onlyGapLeft && book.verifiedPendingPieces < book.maxReservations)) {
      return null;
    }
    final lease = owner.request.lease;
    if (lease.bytes - owner.receivedBytes <= min(64 * 1024, lease.bytes ~/ 4)) {
      return null;
    }
    for (final race in owner.source.prefixRaces) {
      final earlier = race.request.lease;
      if (earlier.index < lease.index &&
          book.leasePhase(earlier) == P8PLeasePhase.cancelling) {
        return race;
      }
    }
    return null;
  }

  // Price a free slot from verified network work. One proof may be the
  // actual winner of the earlier race; the next must have passed this gap.
  double? _siblingHandoffRate(
    _SourceState state,
    _Job owner,
    _Job loser,
    int now,
  ) {
    late final _PieceProof previous, latest;
    final double? rate;
    if (state.source.id == 'https' && state.source is P8PHttpPieceSource) {
      final first = state.previousRange, last = state.verifiedRange;
      if (first == null || last == null) return null;
      previous = (index: first.index, at: first.verifiedAt);
      latest = (index: last.index, at: last.verifiedAt);
      rate = min(first.bytesPerMicrosecond, last.bytesPerMicrosecond);
    } else if (androidMixedDownload && state.ordinaryPeer) {
      final first = state.previousProof, last = state.latestProof;
      if (first == null || last == null) return null;
      previous = first;
      latest = last;
      rate = state.bytesPerMicrosecond;
    } else {
      return null;
    }
    final prefix = owner.request.lease.index;
    final since = owner.prefixSinceMicros!;
    final earlier = loser.request.lease.index;
    // Once all other pieces verify, the idle HTTPS lane can no longer
    // produce new evidence past this gap. Accept two full Range samples
    // from the same tail while they still span at most one cancellation
    // interval on either side of this gap becoming the prefix.
    if (androidMixedDownload &&
        state.source.id == 'https' &&
        state.jobs.isEmpty &&
        book.remainingNetworkPieces == 1 &&
        latest.at <= since &&
        since - previous.at <= stopGrace.inMicroseconds &&
        now - latest.at <= stopGrace.inMicroseconds &&
        previous.index >= earlier &&
        latest.index >= earlier) {
      return rate;
    }
    final wonEarlier =
        androidMixedDownload && previous.index == earlier;
    if (latest.at <= since ||
        latest.index <= prefix ||
        now - previous.at > P8PSourceGoodput.sampleTtlMicros ||
        (!wonEarlier && (previous.index <= prefix || previous.at <= since))) {
      return null;
    }
    return rate;
  }

  void _handoffDrainingSibling(_Job owner, _Job loser, int now, int idle) {
    final cancelledAt = loser.cancelAt;
    final lease = owner.request.lease;
    final untilClose = androidMixedDownload && cancelledAt != null
        ? cancelledAt + stopGrace.inMicroseconds - now
        : 0;
    _SourceState? best;
    var bestEstimate = double.infinity;
    for (final state in _sources.values) {
      if (identical(state, owner.source) ||
          state.failed ||
          state.source.closed ||
          !_hasRecentGoodput(state, now) ||
          state.availableAfterMicros > now ||
          state.jobs.length >= _capacity(state, now) ||
          !state.source.canServe(lease.index) ||
          !_canAddDuringRace(state, lease.index)) {
        continue;
      }
      final rate = _siblingHandoffRate(state, owner, loser, now);
      if (rate == null || rate <= 0) continue;
      final estimate = (_queuedBytes(state) + lease.bytes) / rate;
      // Allow one estimated transfer time of silence if the replacement can
      // finish before the old cancel grace expires. Otherwise require two.
      final requiredSilence = estimate < untilClose ? estimate : 2 * estimate;
      if (estimate >= bestEstimate ||
          idle < requiredSilence ||
          now + estimate >= lease.deadlineMicros ||
          !_canCoverPrefixRace(owner, state, coveringDrainingSibling: true)) {
        continue;
      }
      best = state;
      bestEstimate = estimate;
    }
    if (best == null ||
        _start(lease.index, best, hedgeDelay: _drainingSiblingDelay) == null) {
      return;
    }
    _rescuePrefix(owner, hedged: true);
    if (best.source.id == 'https') {
      _count('draining_sibling_https_rescues');
      _count('https_prefix_rescues');
    } else {
      _count('draining_sibling_peer_rescues');
    }
    _count('prefix_rescues');
  }

  Duration get _drainingSiblingDelay => androidMixedDownload
      ? const Duration(milliseconds: 250)
      : const Duration(milliseconds: 500);

  bool _rescueWithHttps(_Job job, int now, int idle) {
    final lease = job.request.lease;
    final delay = hedgeAfter.inMicroseconds;
    final movingPrefix = idle < delay;
    final androidPeer = androidMixedDownload && job.source.ordinaryPeer;
    final androidTail =
        androidPeer &&
        book.pieceCount - book.persistedPieces <= 2 * book.maxReservations &&
        book.remainingNetworkPieces <= book.maxReservations &&
        book.verifiedPendingPieces > 0;
    var earliestHedge = hedgeAfter;
    if (lease.source == 'https' || job.httpsHedged) {
      return false;
    }
    if (movingPrefix) {
      if (!_canAllocate || !_separateSelectionDistance) return false;
      if (lease.source != 'server') {
        // A moving ordinary peer may still win its piece. Only risk the
        // first duplicate credit, leaving a full retry for a later failure.
        if (!writer.positioned ||
            !job.source.ordinaryPeer ||
            book.repeatReservedBytes != 0 ||
            book.repeatBudgetBytes < lease.bytes + book.pieceBytes) {
          return false;
        }
        if (androidPeer) {
          // Leave first-piece trials to startup recovery. Advance the first
          // hedge of a proven peer only under a full window of verified work.
          if (hedgeAfter != const Duration(seconds: 1) ||
              !_hasRecentGoodput(job.source, now) ||
              (!androidTail &&
                  book.verifiedPendingPieces < book.maxReservations)) {
            return false;
          }
          earliestHedge = const Duration(milliseconds: 500);
        } else if (!enableOvertakenPeerHttpsRescue) {
          return false;
        }
      }
    }
    final https = _httpsForPrefix(lease.index, now);
    if (https == null) return false;
    final rangeRate = _recentRangeRate(https, now);
    if (movingPrefix) {
      final since = job.prefixSinceMicros!;
      final latest = https.verifiedRange;
      final previous = https.previousRange;
      if (previous == null ||
          latest == null ||
          rangeRate == null ||
          now - since < earliestHedge.inMicroseconds ||
          previous.verifiedAt < since ||
          (androidPeer && previous.verifiedAt == since) ||
          now - previous.verifiedAt > P8PSourceGoodput.sampleTtlMicros ||
          previous.index <= lease.index ||
          latest.index <= lease.index ||
          previous.index == latest.index ||
          https.jobs.length >= _capacity(https, now) ||
          lease.bytes - job.receivedBytes <= lease.bytes ~/ 4) {
        return false;
      }
      // Two later ranges have overtaken this still-moving RTC piece. Price
      // the next free HTTPS slot at the slower of those observed rates.
      final estimate =
          (_queuedBytes(https) + lease.bytes) /
          min(previous.bytesPerMicrosecond, rangeRate);
      final remaining = _prefixTimes(job, now).estimate;
      // At the end, a first burst can stop before the rate window matures.
      // Price that gap from silence and two real Range completions instead.
      final stalledTail =
          androidTail &&
          remaining == null &&
          job.receivedBytes > 0 &&
          idle >= max(earliestHedge.inMicroseconds, 2 * estimate);
      if ((!stalledTail && (remaining == null || remaining <= estimate * 2)) ||
          (androidPeer &&
              !stalledTail &&
              book.verifiedPendingPieces < book.maxReservations) ||
          now - since < estimate * 2 ||
          now + estimate >= lease.deadlineMicros) {
        return false;
      }
      // If the peer loses, an unacknowledged cancel may close its transport.
      // Keep the remaining retry available for a later genuine failure.
      if (androidPeer &&
          !stalledTail &&
          _uniqueSiblings(job.source, lease.index).isNotEmpty) {
        return false;
      }
    } else if (rangeRate != null) {
      final estimate = (_queuedBytes(https) + lease.bytes) / rangeRate;
      if (idle < delay + _tailRecoveryMicros(job, https, estimate) ||
          now - lease.startedMicros < estimate * 2) {
        return false;
      }
    } else if (job.receivedBytes > 0 &&
        lease.bytes - job.receivedBytes <= lease.bytes ~/ 4 &&
        idle < delay * 2) {
      // Bootstrap progress only establishes range liveness, so protect a
      // nearly received piece for one more interval without pricing it.
      return false;
    }
    if (!_canCoverPrefixRace(job, https)) return false;
    if (_canAllocate) {
      final backup = _start(lease.index, https, hedgeDelay: earliestHedge);
      if (backup == null) return false;
      // Let the original request finish while HTTPS is still unverified.
      // A rejected range or bad hash leaves the existing owner usable.
      job.httpsHedged = true;
      if (book.prefetchEnabled && job.source.sharesRtcTransport) {
        job.source.prefixRaces.add(job);
      }
      if (movingPrefix) {
        _count(
          job.source.ordinaryPeer
              ? 'moving_peer_https_rescues'
              : 'moving_seed_https_rescues',
        );
        if (androidPeer) {
          unawaited(
            backup.verified.then<void>((_) {
              if (backup.receivedBytes == lease.bytes) {
                _count('moving_peer_https_wins');
              }
            }, onError: (Object _) {}),
          );
        }
      }
    } else {
      // The exact prefix is preferred once its physical owner has stopped.
      // Subsequent admission checks still honor route health and Retry-After.
      _pendingHttpsPrefix = lease.index;
      _rescuePrefix(job);
    }
    _count('https_prefix_rescues');
    _count('prefix_rescues');
    return true;
  }

  /// Startup probes share the same ownership, deadlines and physical-stop
  /// accounting as steady requests. A caller must poll while awaiting proof.
  P8PSourceRequest? probe(int index, String source) {
    final state = _sources[source];
    if (_closed ||
        state == null ||
        state.failed ||
        clockMicros() < state.availableAfterMicros ||
        state.samples > 0 ||
        state.jobs.isNotEmpty ||
        !state.source.canServe(index) ||
        index < book.persistedPieces ||
        index >= book.persistedPieces + book.lookaheadPieces ||
        book.phase(index) != P8PPiecePhase.missing) {
      return null;
    }
    return _start(index, state);
  }

  /// When HTTPS has covered the startup window, give each new transport a
  /// chance to prove itself on useful bytes. Skip the current HTTP piece.
  P8PSourceRequest? probeAfterBootstrap(int coveredBytes, String source) {
    final first = coveredBytes ~/ book.pieceBytes;
    if (!book.prefetchEnabled ||
        coveredBytes >= book.fileBytes ||
        first < min(book.pieceCount, book.persistedPieces + 4)) {
      return null;
    }
    final end = min(
      book.pieceCount,
      book.persistedPieces + book.lookaheadPieces,
    );
    for (var index = first + 1; index < end; index++) {
      final request = probe(index, source);
      if (request != null) return request;
    }
    return null;
  }

  /// The stopped bootstrap has supplied a verified local copy of the blocking
  /// piece. Only supersede a sole startup probe that has delivered some body.
  P8PLease? claimCachedPrefix(int index) {
    if (!_canAllocate ||
        index != book.persistedPieces ||
        !book.canRetry(index)) {
      return null;
    }
    for (final job in _jobs.values) {
      final state = job.source;
      if (job.request.lease.index != index) continue;
      final received = job.request.receivedBytes;
      if (job.cancelled ||
          job.verified ||
          !book.accepts(job.request.lease) ||
          received <= 0 ||
          received > job.request.lease.bytes ||
          !state.sharesRtcTransport ||
          state.samples != 0 ||
          state.jobs.length != 1) {
        continue;
      }
      final lease = book.request(
        index,
        'https',
        timeout: requestTimeout,
        hedge: true,
        hedgeAfter: Duration.zero,
      );
      if (lease != null) state.prefixRaces.add(job);
      return lease;
    }
    return null;
  }

  int _handoffRequests = 0;

  /// Keep a proven source working while the independent HTTP stream stops.
  /// Refill once after the first physical stop. Leave room to import the
  /// missing prefix into the four-slot startup writer.
  /// The caller must exclude every piece that bootstrap could still cache.
  P8PSourceRequest? prefetchDuringHandoff(int index, String source) {
    final state = _sources[source];
    final now = clockMicros();
    if (!book.prefetchEnabled ||
        !_canPrefetch ||
        _handoffRequests >= 2 ||
        (_handoffRequests > 0 && book.reservations >= 3) ||
        state == null ||
        state.failed ||
        state.source.closed ||
        state.recovering ||
        !_hasRecentGoodput(state, now) ||
        state.jobs.isNotEmpty ||
        now < state.availableAfterMicros ||
        _capacity(state, now) < 1 ||
        index < book.persistedPieces ||
        index >= book.pieceCount ||
        index >= book.persistedPieces + book.lookaheadPieces ||
        !state.source.canServe(index) ||
        book.phase(index) != P8PPiecePhase.missing) {
      return null;
    }
    final request = _start(index, state);
    if (request != null) _handoffRequests++;
    return request;
  }

  P8PSourceRequest? _start(
    int index,
    _SourceState state, {
    Duration? hedgeDelay,
  }) {
    if (!_canAllocate) return null;
    final lease = book.request(
      index,
      state.source.id,
      timeout: requestTimeout,
      hedge: hedgeDelay != null,
      hedgeAfter: hedgeDelay ?? hedgeAfter,
    );
    if (lease == null) return null;
    try {
      if (onLifecycle != null && state.diagnosticRequests == 0) {
        observeP8PLifecycle(
          onLifecycle,
          P8PLifecycleEvent(
            P8PLifecycleCode.requestAllocated,
            alias: state.diagnosticAlias,
            metrics: {
              'request_timeout_us': lease.deadlineMicros - lease.startedMicros,
              'reserved_slots': book.reservations,
            },
          ),
        );
      }
      final request = state.source.start(lease);
      if (state.recovering) state.recoveryProbe = lease.id;
      state.goodput.started(lease.startedMicros);
      if (state.jobs.isEmpty) state.diagnosticBusySince = lease.startedMicros;
      state.diagnosticRequests++;
      final latePeerTrial =
          state.ordinaryPeer &&
          state.samples == 0 &&
          _sources.values.any(
            (other) =>
                !identical(other, state) &&
                other.ordinaryPeer &&
                !other.failed &&
                !other.source.closed &&
                other.availableAfterMicros <= lease.startedMicros &&
                _hasRecentGoodput(other, lease.startedMicros) &&
                other.source.canServe(index),
          );
      final job = _Job(request, state, latePeerTrial: latePeerTrial);
      if (book.prefetchEnabled &&
          hedgeDelay != null &&
          state.sharesRtcTransport) {
        state.prefixRaces.add(job);
      }
      _jobs[lease.id] = job;
      state.jobs[lease.id] = job;
      _count('requests');
      _metrics['peak_physical_requests'] = max(
        _metrics['peak_physical_requests'] ?? 0,
        activeRequestOwners,
      );
      if (hedgeDelay != null) _count('hedges');
      unawaited(
        request.verified.then<void>(
          (_) {
            job.verified = true;
            final now = clockMicros();
            final source = state.source;
            final fullHttpBody =
                lease.source == 'https' &&
                source is P8PHttpPieceSource &&
                request.receivedBytes == lease.bytes;
            // A verified bootstrap cache hit counts towards file completion.
            // Its local read time cannot price network work on any source.
            if (source is! P8PHttpPieceSource ||
                !source.mayReadLocalCache ||
                fullHttpBody) {
              state.goodput.verified(lease.bytes, now);
              state.previousProof = state.latestProof;
              state.latestProof = (index: lease.index, at: now);
            }
            if (fullHttpBody && now > lease.startedMicros) {
              state.previousRange = state.verifiedRange;
              state.verifiedRange = (
                index: lease.index,
                bytesPerMicrosecond: lease.bytes / (now - lease.startedMicros),
                verifiedAt: now,
              );
            }
            state.diagnosticVerifiedBytes += lease.bytes;
            if (state.recoveryProbe == lease.id) {
              state.recoveryPrefix = state.recoveryProbe = null;
              _count('source_rejoins');
            }
            _count('verified_bytes', lease.bytes);
            _notify();
          },
          onError: (Object error) {
            if (!job.cancelled && !_closed) {
              if (error is P8PLeaseCancelled) {
                // An adapter can observe ledger expiry and receive its cancel
                // acknowledgement between polls. Preserve that provenance;
                // an ordinary error with the same text is still a fault.
                // The adapter's stopped future retains physical ownership.
                state.diagnosticCancelled++;
                job.cancelled = true;
                job.cancelAt = clockMicros();
                _observe(state, _cancelReason(job), job);
              } else if (error is P8PSourceDeferred) {
                state.availableAfterMicros = max(
                  state.availableAfterMicros,
                  clockMicros() + error.retryAfter.inMicroseconds,
                );
                _count('source_deferred');
              } else {
                _count('source_failures');
                state.diagnosticFailures++;
                _closeSource(state, P8PDiagnosticCode.sourceFailed, job);
              }
            }
            _notify();
          },
        ),
      );
      unawaited(
        request.stopped.then<void>(
          (_) {
            final stoppedAt = clockMicros();
            state.goodput.stopped(stoppedAt);
            _jobs.remove(lease.id);
            state.prefixRaces.remove(job);
            if (identical(_peerSpare, job)) _peerSpare = null;
            state.jobs.remove(lease.id);
            final spare = _peerSpare;
            if (!_closed &&
                !book.closed &&
                _ownsPeerSpare &&
                !state.failed &&
                !state.recovering &&
                !state.source.closed &&
                identical(spare!.source, state) &&
                state.jobs.length == 1 &&
                identical(state.jobs.values.single, spare) &&
                !spare.cancelled &&
                !spare.verified &&
                activeRequestOwners <= max(1, book.maxReservations - 1)) {
              // The surviving request now fits the normal physical budget.
              // Keep its real owner in both job maps, but allow the next
              // bounded spare to replenish this pipeline. Verification alone
              // never promotes it: this callback observes an actual stop.
              _peerSpare = null;
              _count('peer_spare_promotions');
            }
            if (state.jobs.isEmpty && state.diagnosticBusySince != null) {
              state.diagnosticBusyMicros += max(
                0,
                stoppedAt - state.diagnosticBusySince!,
              );
              state.diagnosticBusySince = null;
            }
            _notify();
          },
          onError: (Object error) {
            state.diagnosticFailures++;
            _markFailed(state);
            _count('cleanup_failures');
            _observe(state, P8PDiagnosticCode.cleanupFailed, job);
            _notify();
          },
        ),
      );
      return request;
    } catch (_) {
      _observe(state, P8PDiagnosticCode.sourceFailed);
      state.diagnosticFailures++;
      _markFailed(state);
      book.cancel(lease);
      // The source may have started a native operation before throwing. Its
      // close must finish before that reservation is acknowledged stopped.
      // Include owners without a returned request in the same physical bound.
      _unregisteredOwners++;
      _metrics['peak_physical_requests'] = max(
        _metrics['peak_physical_requests'] ?? 0,
        activeRequestOwners,
      );
      final stopped = Future<void>.sync(state.source.close).then((_) {
        book.acknowledgeStopped(lease);
        _unregisteredOwners--;
        _notify();
      });
      _cleanup.add(stopped);
      unawaited(stopped.catchError((Object _) {}));
      return null;
    }
  }

  void _rescuePrefix(
    _Job job, {
    bool hedged = false,
    bool keepHttpsAvailable = false,
  }) {
    final state = job.source;
    if (book.prefetchEnabled && state.sharesRtcTransport) {
      state.prefixRaces.add(job);
    }
    if (book.prefetchEnabled && hedged) {
      // The first verified winner cancels the loser through the same ledger.
      // Keep this transport usable until that real physical stop, without
      // retiring an ordinary node solely because a faster hedge was started.
      if (!keepHttpsAvailable) job.httpsHedged = true;
      _observe(state, P8PDiagnosticCode.prefixRescued, job);
      return;
    }
    // A proven RTC owner supports request-scoped cancel acknowledgement.
    // One prefix stall need not destroy its siblings or the whole transport.
    // Quarantine new work until that prefix is persisted and all existing
    // physical owners stop, then admit one lookahead proof. A second rescue
    // is terminal for this task; cancellation still has the normal stop grace.
    if (state.source is P8PRtcPieceSource &&
        state.samples > 0 &&
        state.prefixRecoveries == 0) {
      _traceRescueSlots();
      state.prefixRecoveries++;
      state.recoveryPrefix = job.request.lease.index;
      _observe(state, P8PDiagnosticCode.prefixRescued, job);
      book.cancel(job.request.lease);
      job.cancelled = true;
      job.cancelAt = clockMicros();
      state.diagnosticCancelled++;
      job.request.cancel();
      _count('source_recoveries');
    } else if (hedged) {
      _markFailed(state);
    } else {
      _closeSource(state, P8PDiagnosticCode.prefixRescued, job);
    }
  }

  void _closeSource(
    _SourceState state,
    P8PDiagnosticCode reason, [
    _Job? cause,
  ]) {
    if (state.closingRequested) return;
    if (reason == P8PDiagnosticCode.prefixRescued) _traceRescueSlots();
    state.closingRequested = true;
    _markFailed(state);
    _observe(state, reason, cause);
    for (final job in state.jobs.values) {
      if (!job.cancelled && !job.verified) state.diagnosticCancelled++;
      job.cancelled = true;
      job.request.cancel();
    }
    final closing = state.source.close();
    _cleanup.add(closing);
    unawaited(closing.catchError((Object _) {}));
  }

  void _traceRescueSlots() {
    if (onLifecycle == null) return;
    final now = clockMicros();
    final sequence = ++_snapshotSequence;
    final leases = book.diagnosticReservations;
    for (var position = 0; position < leases.length; position++) {
      final reservation = leases[position];
      final lease = reservation.lease;
      final phase = reservation.phase;
      final ready =
          phase == P8PReservationPhase.ready ||
          phase == P8PReservationPhase.writing;
      final state = _sources[lease.source] ?? _retiredSources[lease.source];
      observeP8PLifecycle(
        onLifecycle,
        P8PLifecycleEvent(
          P8PLifecycleCode.rescueSlot,
          alias: state?.diagnosticAlias,
          metrics: {
            'snapshot_sequence': sequence, 'slot_position': position + 1,
            'reserved_slots': leases.length,
            'slot_phase': phase.index + 1,
            'piece_ahead': lease.index - book.persistedPieces,
            // The latest ordinary poll owns progress observation; tracing never
            // invokes an adapter getter or discounts unverified ownership.
            'body_bytes': ready
                ? lease.bytes
                : (_jobs[lease.id]?.receivedBytes ?? 0),
            'body_expected_bytes': lease.bytes,
            'request_age_us': max(0, now - lease.startedMicros),
            'request_remaining_us': max(0, lease.deadlineMicros - now),
          },
        ),
      );
    }
  }

  bool _mayWaitForCancelAck(_Job job) {
    if (!androidMixedDownload) return true;
    final state = job.source;
    final index = job.request.lease.index;
    // The cancelling lease is still in the book. Its piece stays leased
    // until a winner verifies, even when both competing requests cancel.
    return state.ordinaryPeer &&
        state.prefixRaces.contains(job) &&
        book.phase(index) != P8PPiecePhase.leased &&
        _uniqueSiblings(state, index).isEmpty;
  }

  /// Also used while the writer is paused and independent HTTPS owns startup.
  void poll() {
    if (_closed) return;
    book.expire();
    final now = clockMicros();
    for (final job in _jobs.values) {
      if (job.cancelled || job.verified) continue;
      final received = job.request.receivedBytes;
      if (received > job.receivedBytes && received <= job.request.lease.bytes) {
        final incrementMicros = now - job.lastProgressMicros;
        if (job.prefixRateWindowMicros != null && incrementMicros >= 1000) {
          job.prefixLastIncrementRate =
              (received - job.receivedBytes) / incrementMicros;
          job.prefixLastIncrementAt = now;
        }
        job.receivedBytes = received;
        job.lastProgressMicros = now;
        final windowStart = job.prefixRateWindowMicros;
        if (windowStart != null && now - windowStart >= 250000) {
          final delta = received - job.prefixRateWindowBytes;
          if (delta > 0) {
            job.prefixRecentRate = delta / (now - windowStart);
            job.prefixRecentRateAt = now;
          }
          job.prefixRateWindowMicros = now;
          job.prefixRateWindowBytes = received;
        }
      }
    }
    for (final lease in book.cancellations) {
      final job = _jobs[lease.id];
      if (job == null) continue;
      if (!job.cancelled) {
        job.source.diagnosticCancelled++;
        job.cancelled = true;
        job.cancelAt = clockMicros();
        _observe(job.source, _cancelReason(job), job);
        job.request.cancel();
      } else if (job.cancelAt != null && !job.source.closingRequested) {
        final checkedAt = clockMicros();
        final elapsed = checkedAt - job.cancelAt!;
        if (elapsed < stopGrace.inMicroseconds) continue;
        // The ordered channel can still be draining body frames ahead of its
        // ACK. In Android mixed mode a lost race may wait only if every other
        // unfinished piece on this channel already has an independent owner.
        if (job.request.drainingAfterCancel &&
            checkedAt < lease.deadlineMicros &&
            elapsed < 2 * stopGrace.inMicroseconds &&
            _mayWaitForCancelAck(job)) {
          continue;
        }
        _closeSource(job.source, P8PDiagnosticCode.stopGraceExceeded, job);
      }
    }
  }

  ({double? estimate, double? veto}) _prefixTimes(_Job job, int now) {
    final rate = job.prefixRecentRate;
    final sampledAt = job.prefixRecentRateAt;
    // A positive increment already observed inside the current window can
    // veto speculation before that longer window matures. This never creates
    // source goodput or a verified sample, and never extrapolates a future burst.
    final incrementRate = job.prefixLastIncrementRate;
    final incrementAt = job.prefixLastIncrementAt;
    final freshIncrement =
        incrementRate != null &&
            incrementAt != null &&
            now - incrementAt <= 250000
        ? incrementRate
        : null;
    final remaining = job.request.lease.bytes - job.receivedBytes;
    if (rate == null || sampledAt == null || now - sampledAt > 500000) {
      // A single burst before the first full window may protect useful work.
      // It must never authorize a speculative duplicate on its own.
      return (
        estimate: null,
        veto: freshIncrement == null ? null : remaining / freshIncrement,
      );
    }
    final estimate = remaining / max(rate, freshIncrement ?? rate);
    return (estimate: estimate, veto: estimate);
  }

  // Only shorten the ordinary-peer wait once, after another peer has
  // verified two later pieces during this blockage. Keep a full retry in
  // reserve and leave the last frame to the original recovery policy.
  Duration? _stalledPeerDelay(
    _Job owner,
    _SourceState other,
    int now,
    int idle,
    double estimate,
  ) {
    final lease = owner.request.lease;
    const minimum = 500000;
    final age = now - lease.startedMicros;
    if (_stalledPeerRescued ||
        hedgeAfter != const Duration(seconds: 1) ||
        !owner.source.ordinaryPeer ||
        !other.ordinaryPeer ||
        age < minimum ||
        age >= hedgeAfter.inMicroseconds ||
        owner.receivedBytes == 0 ||
        lease.bytes - owner.receivedBytes <= 64 * 1024 ||
        idle <= max(250000, (estimate * 2).ceil()) ||
        book.repeatBudgetBytes - book.repeatReservedBytes <
            lease.bytes + book.pieceBytes ||
        (other.previousProof?.index ?? -1) <= lease.index ||
        (other.previousProof?.at ?? -1) <= owner.prefixSinceMicros! ||
        (other.latestProof?.index ?? -1) <= lease.index) {
      return null;
    }
    return const Duration(microseconds: minimum);
  }

  // Two later, verified deliveries on an available source can justify racing
  // a slow seed at its next free slot. Never evict a live owner for this race.
  Duration? _overtakenSeedDelay(
    _Job owner,
    _SourceState other,
    int now,
    int idle,
    double estimate,
  ) {
    const minimum = Duration(milliseconds: 750);
    final lease = owner.request.lease;
    final since = owner.prefixSinceMicros!;
    if (!writer.positioned ||
        _overtakenSeedRescued ||
        owner.httpsHedged ||
        lease.source != 'server' ||
        hedgeAfter != const Duration(seconds: 1) ||
        now - since < minimum.inMicroseconds ||
        lease.bytes - owner.receivedBytes <= lease.bytes ~/ 4 ||
        book.repeatBudgetBytes - book.repeatReservedBytes <
            lease.bytes + book.pieceBytes) {
      return null;
    }

    if (other.source.id == 'https') {
      final previous = other.previousRange, latest = other.verifiedRange;
      if (previous == null ||
          latest == null ||
          previous.verifiedAt <= since ||
          previous.index <= lease.index ||
          latest.index <= lease.index ||
          previous.index == latest.index ||
          now - previous.verifiedAt > P8PSourceGoodput.sampleTtlMicros) {
        return null;
      }
      estimate = max(
        estimate,
        (_queuedBytes(other) + lease.bytes) /
            min(previous.bytesPerMicrosecond, latest.bytesPerMicrosecond),
      );
    } else {
      final previous = other.previousProof, latest = other.latestProof;
      if (!other.ordinaryPeer ||
          previous == null ||
          latest == null ||
          previous.at <= since ||
          previous.index <= lease.index ||
          latest.index <= lease.index ||
          previous.index == latest.index ||
          now - previous.at > P8PSourceGoodput.sampleTtlMicros) {
        return null;
      }
    }

    final margin = estimate * 2;
    if (now + estimate >= lease.deadlineMicros || now - since < margin) {
      return null;
    }
    final times = _prefixTimes(owner, now);
    if (times.veto != null && times.veto! <= margin) return null;
    if (times.estimate == null && idle < max(250000, margin)) return null;
    return minimum;
  }

  bool _raceShortFinalPiece(_Job owner, int now, int idle) {
    const silence = Duration(milliseconds: 350);
    const proofFreshness = Duration(seconds: 1);
    final lease = owner.request.lease;
    final remaining = lease.bytes - owner.receivedBytes;
    // No later piece can demonstrate that an idle alternative has overtaken
    // the final transfer. Require silence and recent, independently verified
    // work on an idle path that can actually serve this short tail.
    if (!enableShortFinalPieceHedge ||
        _shortFinalPieceHedged ||
        !writer.positioned ||
        lease.index != book.pieceCount - 1 ||
        lease.bytes >= book.pieceBytes ||
        !owner.source.ordinaryPeer ||
        owner.source.samples == 0 ||
        !book.accepts(lease) ||
        owner.receivedBytes <= 0 ||
        remaining <= min(64 * 1024, lease.bytes ~/ 4) ||
        idle < silence.inMicroseconds ||
        !_canAllocate) {
      return false;
    }

    _SourceState? replacement;
    var replacementMicros = double.infinity;
    for (final state in _sources.values) {
      if (identical(state, owner.source) ||
          state.failed ||
          state.source.closed ||
          state.jobs.isNotEmpty ||
          now < state.availableAfterMicros ||
          state.samples < 2 ||
          !_hasRecentGoodput(state, now) ||
          now - state.lastSample > proofFreshness.inMicroseconds ||
          !state.source.canServe(lease.index)) {
        continue;
      }
      final rate = state.source.id == 'https'
          ? _recentRangeRate(state, now)
          : state.bytesPerMicrosecond;
      if (rate == null || rate <= 0) continue;
      // Whole-piece goodput omits request dispatch latency. Avoid pricing a
      // short Range or an idle RTC request as effectively instantaneous.
      final estimate = max(125000.0, lease.bytes / rate);
      if (estimate < replacementMicros) {
        replacement = state;
        replacementMicros = estimate;
      }
    }

    final margin = replacementMicros * 2;
    final veto = _prefixTimes(owner, now).veto;
    if (replacement == null ||
        idle < margin ||
        now + replacementMicros >= lease.deadlineMicros ||
        (veto != null && veto <= margin) ||
        !_canCoverPrefixRace(owner, replacement)) {
      return false;
    }

    _shortFinalPieceHedged = true;
    final request = _start(lease.index, replacement, hedgeDelay: silence);
    if (request == null) return false;
    // Both owners stay live until one piece verifies. The ledger retains the
    // other owner's slot until cancellation has physically stopped it.
    _rescuePrefix(
      owner,
      hedged: true,
      keepHttpsAvailable: replacement.source.id != 'https',
    );
    _count('short_final_piece_hedges');
    _count('prefix_rescues');
    unawaited(
      request.verified.then<void>(
        (_) => _count('short_final_piece_hedge_wins'),
        onError: (Object _) {},
      ),
    );
    return true;
  }

  void _pollPrefixRescue() {
    _returnPeerSpareForStalledPrefix();
    if (!book.complete) {
      final owners = _jobs.values
          .where(
            (job) =>
                job.request.lease.index == book.persistedPieces &&
                !job.cancelled &&
                !job.verified,
          )
          .toList();
      if (owners.length == 1) {
        final prefixOwner = owners.single;
        final now = clockMicros();
        prefixOwner.prefixSinceMicros ??= now;
        if (prefixOwner.prefixRateWindowMicros == null) {
          prefixOwner.prefixRateWindowMicros = now;
          prefixOwner.prefixRateWindowBytes = prefixOwner.receivedBytes;
        }
        // A full window can force a cancel before replacement. Preserve
        // the only live owner if the ledger cannot admit that replacement.
        // Normal expiry and cancellation are still handled by poll().
        if (!book.canRetry(book.persistedPieces)) return;
        // A lookahead request begins blocking writes only when it
        // becomes the prefix. Partial body data is liveness only.
        final idle =
            now -
            max<int>(
              prefixOwner.lastProgressMicros,
              prefixOwner.prefixSinceMicros!,
            );
        if (_raceShortFinalPiece(prefixOwner, now, idle)) return;
        if (!prefixOwner.httpsHedged &&
            idle >= _drainingSiblingDelay.inMicroseconds) {
          final loser = _drainingPrefixRace(prefixOwner);
          if (loser != null) {
            _handoffDrainingSibling(prefixOwner, loser, now, idle);
            return;
          }
        }
        final source = _choose(
          book.persistedPieces,
          excluding: prefixOwner.source.source.id,
          excludeHttps: prefixOwner.httpsHedged,
        );
        if (!_rescueWithHttps(prefixOwner, now, idle) &&
            source != null &&
            !source.recovering &&
            source.samples > 0 &&
            source.bytesPerMicrosecond != null) {
          final queued = _queuedBytes(source);
          final estimate =
              (queued + book.sizeOf(book.persistedPieces)) /
              source.bytesPerMicrosecond!;
          final lease = prefixOwner.request.lease;
          final age = now - lease.startedMicros;
          final rescueIdle =
              hedgeAfter.inMicroseconds +
              _tailRecoveryMicros(prefixOwner, source, estimate);
          final coldTrialSlower =
              _hasRecentGoodput(source, now) &&
              _coldTrialIsSlower(prefixOwner, estimate, age);
          // Partial body progress can protect the original request, but only
          // verified work prices a replacement. Charge its whole queue.
          final times = _prefixTimes(prefixOwner, now);
          final ownerRemaining = times.estimate;
          final vetoRemaining = times.veto;
          final range = _recentRangeRate(source, now);
          final alternativeProven =
              source.source.id != 'https' || range != null;
          final replacementEstimate = range == null
              ? estimate
              : (queued + lease.bytes) / range;
          final ownerWins =
              vetoRemaining != null && vetoRemaining <= replacementEstimate * 2;
          final prefixSince = prefixOwner.prefixSinceMicros!;
          final verifiedAt = prefixOwner.source.latestProof?.at;
          // Later work on this origin normally counts only while the writer
          // is waiting. The server seed can leave one earlier proof across a
          // short handoff, with a verified HTTPS range as the alternative.
          final seedHandoff =
              !_seedHandoffRescued &&
              lease.source == 'server' &&
              source.source.id == 'https' &&
              verifiedAt != null &&
              verifiedAt < prefixSince &&
              verifiedAt >= max(lease.startedMicros, prefixSince - 250000);
          final ownLaterVerified =
              (prefixOwner.source.latestProof?.index ?? -1) >
                  book.persistedPieces &&
              verifiedAt != null &&
              (verifiedAt >= prefixSince || seedHandoff);
          final canRace =
              _separateSelectionDistance &&
              _canAllocate &&
              book.verifiedPendingPieces > 0 &&
              _hasRecentGoodput(source, now) &&
              now + replacementEstimate < lease.deadlineMicros;
          final etaAdvantage =
              canRace &&
              age >= hedgeAfter.inMicroseconds &&
              alternativeProven &&
              ownerRemaining != null &&
              ownerRemaining > replacementEstimate * 2;
          final prefixEtaWins =
              etaAdvantage &&
              ownLaterVerified &&
              now - prefixSince >=
                  max(250000, (replacementEstimate * 2).ceil());
          // A slow HTTPS range can be the only request left on that origin.
          // A different provider finishing later work while writes are
          // blocked is evidence even without a second HTTPS completion.
          final httpsOvertaken =
              etaAdvantage &&
              lease.source == 'https' &&
              prefixOwner.receivedBytes > 0 &&
              idle < hedgeAfter.inMicroseconds &&
              (source.latestProof?.index ?? -1) > lease.index &&
              (source.latestProof?.at ?? -1) > prefixSince &&
              now - prefixSince >= max(250000, replacementEstimate.ceil());
          final underPressure =
              canRace &&
              book.verifiedPendingPieces >=
                  min(book.maxReservations, book.maxBufferedReservations ~/ 2);
          // The early path requires silence longer than two full replacement
          // estimates. A rate measured before that silence no longer predicts
          // the tail. Any new body increment restarts the silence clock.
          final stalledDelay = underPressure
              ? _stalledPeerDelay(
                  prefixOwner,
                  source,
                  now,
                  idle,
                  replacementEstimate,
                )
              : null;
          final seedDelay = canRace && alternativeProven
              ? _overtakenSeedDelay(
                  prefixOwner,
                  source,
                  now,
                  idle,
                  replacementEstimate,
                )
              : null;
          final queuePressure =
              underPressure &&
              !ownerWins &&
              age >= hedgeAfter.inMicroseconds &&
              now - prefixSince >=
                  max(250000, (replacementEstimate * 2).ceil());
          if (queuePressure ||
              prefixEtaWins ||
              httpsOvertaken ||
              stalledDelay != null ||
              seedDelay != null ||
              coldTrialSlower ||
              idle >= rescueIdle &&
                  age >=
                      max(hedgeAfter.inMicroseconds, (estimate * 2).ceil())) {
            if (!_canCoverPrefixRace(prefixOwner, source)) return;
            // A moving trial is handed over only after its physical owner
            // stops. Existing stalled-prefix rescue retains its hedge.
            if (!coldTrialSlower && _canAllocate) {
              if (_start(
                    lease.index,
                    source,
                    hedgeDelay: seedDelay ?? stalledDelay ?? hedgeAfter,
                  ) !=
                  null) {
                _rescuePrefix(prefixOwner, hedged: true);
                _count('prefix_rescues');
                if (seedDelay != null) {
                  _overtakenSeedRescued = true;
                  _count('overtaken_seed_rescues');
                }
                if (stalledDelay != null) {
                  _stalledPeerRescued = true;
                  _count('stalled_peer_rescues');
                }
                if (httpsOvertaken) _count('https_owner_peer_rescues');
                if (queuePressure) _count('queue_pressure_rescues');
                if (prefixEtaWins) {
                  _count('prefix_eta_rescues');
                  if (seedHandoff) _seedHandoffRescued = true;
                }
              }
            } else {
              _rescuePrefix(prefixOwner);
              _count('prefix_rescues');
            }
          }
        }
      }
    }
  }

  Future<bool> run({required bool Function() active}) async {
    try {
      _metrics['peak_reservations'] = book.peakReservations;
      _metrics['peak_reserved_bytes'] = book.peakReservedBytes;
      if (book.prefetchEnabled) {
        _metrics['prefetch_window_pieces'] = book.lookaheadPieces;
        _metrics['max_physical_requests'] = book.maxReservations;
        _metrics['max_buffered_reservations'] = book.maxBufferedReservations;
      }
      writer.onCapacityChanged = _notify;
      writer.resume();
      while (!_closed && active() && !book.closed && !book.complete) {
        poll();
        // The writer owns ready/writing reservations until each actual commit.
        // Keep polling and fill only the remaining bounded lookahead while it
        // drains; awaiting its whole queue here stalls prefetch and expiry.
        // The final idle await below still observes disk errors and ownership.
        if (book.closed || book.complete) break;
        if (book.prefetchEnabled &&
            book.hasUnrecoverablePrefix(
              pendingBodylessAdmissions: _jobs.values
                  .where(
                    (job) =>
                        !job.verified &&
                        job.source.source is P8PHttpPieceSource &&
                        job.request.receivedBytes == 0,
                  )
                  .map((job) => job.request.lease),
            )) {
          // Later live requests cannot repair a permanently missing prefix.
          // Close still cancels and awaits every actual physical owner before
          // the existing HTTPS continuation can resume at persistedBytes.
          _count('unrecoverable_prefix');
          return false;
        }
        if (book.prefetchEnabled) {
          _pollPrefixRescue();
        }
        // The forward pass only allocates at or behind its cursor. The last
        // missing index stays valid until the cursor reaches it. Accumulate
        // transfer work once instead of rescanning the prefix per candidate.
        final wide = _separateSelectionDistance;
        late final edge = _furthestMissingIndex();
        var remainingBytesBefore = 0;
        for (
          var index = book.persistedPieces;
          index <
                  min(
                    book.pieceCount,
                    book.persistedPieces + book.lookaheadPieces,
                  ) &&
              _canPrefetch;
          index++
        ) {
          var phase = book.phase(index);
          if (phase == P8PPiecePhase.missing) {
            final source = _choose(
              index,
              remainingBytesBefore: remainingBytesBefore,
              furthestMissing: wide ? edge : null,
            );
            if (source != null) {
              _start(index, source);
              if (wide) phase = book.phase(index);
            } else if (index == book.persistedPieces) {
              // Reserve the missing prefix before allocating later pieces.
              break;
            }
          }
          if (wide) remainingBytesBefore += _remainingNetworkBytes(index, phase);
        }
        if (book.prefetchEnabled) {
          _prefetchProvenPeerPipeline();
        } else {
          _pollPrefixRescue();
        }
        _metrics['peak_reservations'] = max(
          _metrics['peak_reservations'] ?? 0,
          book.peakReservations,
        );
        _metrics['peak_reserved_bytes'] = max(
          _metrics['peak_reserved_bytes'] ?? 0,
          book.peakReservedBytes,
        );
        _metrics['repeat_reserved_bytes'] = book.repeatReservedBytes;
        if (_jobs.isEmpty &&
            !book.complete &&
            !(writer.positioned && book.readyReservations > 0) &&
            book.phase(book.persistedPieces) == P8PPiecePhase.missing) {
          // Includes exhausted retry/byte budgets and no eligible sources.
          final waiting = _sources.values.any(
            (state) =>
                !state.failed &&
                state.availableAfterMicros > clockMicros() &&
                state.source.canServe(book.persistedPieces),
          );
          if (!waiting) return false;
        }
        _wake = Completer<void>();
        await Future.any([
          _wake!.future,
          Future<void>.delayed(const Duration(milliseconds: 25)),
        ]);
      }
      await writer.idle;
      return book.complete;
    } finally {
      writer.onCapacityChanged = null;
      await close();
    }
  }

  Future<void> close() => _closing ??= _close();
  Future<void> _close() async {
    _closed = true;
    for (final state in _sources.values) {
      if (!state.closingRequested) {
        _observe(
          state,
          book.complete
              ? P8PDiagnosticCode.sourceCompleted
              : P8PDiagnosticCode.sourceStopped,
        );
      }
    }
    book.close();
    _notify();
    for (final job in _jobs.values) {
      if (!job.cancelled && !job.verified) job.source.diagnosticCancelled++;
      job.cancelled = true;
      job.request.cancel();
    }
    try {
      await Future.wait([
        ..._sources.values.map((state) => state.source.close()),
        ..._cleanup,
      ]);
    } finally {
      await writer.close();
    }
  }
}
