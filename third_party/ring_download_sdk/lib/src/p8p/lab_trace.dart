import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'leases.dart';

enum P8PLabRequestMode { eager, single, paced }

class P8PLabOptions {
  const P8PLabOptions._(this.peerBodyOnly, this.requestMode, this.trace);

  final bool peerBodyOnly;
  final P8PLabRequestMode requestMode;
  final void Function(Map<String, Object?> sample) trace;
}

final _labOptions = Expando<P8PLabOptions>();

/// The private lab binds its options before starting a download with this client.
void attachP8PLabOptions(
  Object client, {
  required bool peerBodyOnly,
  P8PLabRequestMode requestMode = P8PLabRequestMode.eager,
  required void Function(Map<String, Object?> sample) trace,
}) {
  _labOptions[client] = P8PLabOptions._(
    peerBodyOnly,
    peerBodyOnly ? requestMode : P8PLabRequestMode.eager,
    trace,
  );
}

P8PLabOptions? p8pLabOptions(Object client) => _labOptions[client];

class _SourceCounters {
  _SourceCounters(this.kind, this.readBodyBytes);

  final String kind;
  final int Function()? readBodyBytes;
  int verifiedBytes = 0, persistedBytes = 0;
}

/// Private lab observations. No network identifiers or payloads are emitted.
class P8PLabTrace {
  P8PLabTrace(this._sink, {required this.task, required this.elapsedMs});

  final void Function(Map<String, Object?> sample) _sink;
  final int task;
  final int Function() elapsedMs;
  String? _sessionTag;
  Timer? _sampleTimer;
  Map<String, Object?> Function()? _body;
  final _sources = <String, _SourceCounters>{};
  final _aliases = <String, String>{};
  int _httpRangeBytes = 0;

  void bindSession(String sessionId) {
    final input = utf8.encode('p8p-transfer-trace-v1:$sessionId');
    _sessionTag = sha256.convert(input).toString().substring(0, 16);
  }

  void record(String event, [Map<String, Object?> fields = const {}]) {
    try {
      _sink({
        'schema': 1,
        'task': task,
        'elapsed_ms': elapsedMs(),
        'event': event,
        if (_sessionTag != null) 'session_tag': _sessionTag,
        ...fields,
      });
    } catch (_) {
      // Local logging must not change the file or transport outcome.
    }
  }

  void observeSource(
    String alias,
    String kind,
    int Function()? readBodyBytes, {
    bool replaceUnverified = false,
  }) {
    final previous = _sources[alias];
    if (replaceUnverified &&
        previous != null &&
        previous.kind == kind &&
        previous.verifiedBytes == 0 &&
        previous.persistedBytes == 0 &&
        (previous.readBodyBytes?.call() ?? 0) == 0) {
      // An ICE-only generation delivered no body. Observe its actual successor
      // rather than retaining the closed generation's zero-byte getter.
      _sources[alias] = _SourceCounters(kind, readBodyBytes);
      return;
    }
    _sources.putIfAbsent(alias, () => _SourceCounters(kind, readBodyBytes));
  }

  void admitSource(String id, String alias) => _aliases[id] = alias;

  void httpBodyReceived(int delta) => _httpRangeBytes += delta;

  void pieceVerified(P8PLease lease) => _piece('piece_verified', lease);

  // Keep legacy piece_persisted timings comparable. A physical write beyond
  // a gap releases RAM but earns no resumable bytes until that gap closes.
  void pieceWritten(P8PLease lease, P8PLeaseBook book) {
    record('piece_written', {
      'attempt': _sourceAlias(lease),
      'piece_index': lease.index,
      'bytes': lease.bytes,
      'written_bytes': book.writtenBytes,
      'persisted_bytes': book.persistedBytes,
      'written_ahead_pieces': book.writtenAheadPieces,
    });
  }

  void piecePersisted(P8PLease lease) => _piece('piece_persisted', lease);

  void _piece(String event, P8PLease lease) {
    final alias = _sourceAlias(lease);
    final counters = _sources[alias];
    if (counters != null) {
      if (event == 'piece_verified') {
        counters.verifiedBytes += lease.bytes;
      } else {
        counters.persistedBytes += lease.bytes;
      }
    }
    record(event, {
      'attempt': alias,
      if (counters != null) 'source': counters.kind,
      'piece_index': lease.index,
      'bytes': lease.bytes,
    });
  }

  String _sourceAlias(P8PLease lease) =>
      lease.source == 'https' ? 'https' : _aliases[lease.source] ?? 'unknown';

  void startBody(
    P8PLeaseBook book, {
    required int Function() bootstrapBytes,
    int Function()? activeRequestOwners,
  }) {
    observeSource('https', 'https', () => bootstrapBytes() + _httpRangeBytes);
    _body = () => {
      'persisted_bytes': book.persistedBytes,
      'written_bytes': book.writtenBytes,
      'written_ahead_pieces': book.writtenAheadPieces,
      'reserved_slots': book.reservations,
      'repeat_reserved_bytes': book.repeatReservedBytes,
      if (book.prefetchEnabled) ...{
        'physical_requests':
            activeRequestOwners?.call() ?? book.activeReservations,
        'max_physical_requests': book.maxReservations,
        'ready_pieces': book.readyReservations,
        'lookahead_pieces': book.lookaheadPieces,
        'max_buffered_pieces': book.maxBufferedReservations,
      },
      'sources': [
        for (final entry in _sources.entries)
          {
            'attempt': entry.key,
            'source': entry.value.kind,
            if (entry.value.readBodyBytes != null)
              'received_bytes': entry.value.readBodyBytes!(),
            'verified_bytes': entry.value.verifiedBytes,
            'persisted_bytes': entry.value.persistedBytes,
          },
      ],
      'slots': [
        for (final reservation in book.diagnosticReservations)
          {
            'source': _sourceAlias(reservation.lease),
            'phase': reservation.phase.name,
            'piece_index': reservation.lease.index,
          },
      ],
    };
    _sample();
    _sampleTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => _sample(),
    );
  }

  void stopBody() {
    _sampleTimer?.cancel();
    _sampleTimer = null;
    _sample();
    _body = null;
  }

  void _sample() {
    final body = _body;
    if (body == null) return;
    try {
      record('body_sample', body());
    } catch (_) {
      // A failed observation does not own any transport resources.
    }
  }
}
