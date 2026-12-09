import 'dart:async';
import 'dart:typed_data';

import '../core/services/app_upgrade_p2p_piece_store.dart';
import '../core/services/app_upgrade_p2p_protocol.dart';
import 'leases.dart';

/// Single disk owner. Positioned mode releases payloads in completion order
/// while preserving ordered receipts for resume and source attribution.
class P8POrderedWriter {
  P8POrderedWriter._(this.book, this.store, this._positioned);

  /// Requires exclusive file ownership, after stopping any HTTPS writer.
  static Future<P8POrderedWriter> open(
    P8PLeaseBook book,
    AppUpgradeP2PPieceStore store, {
    bool paused = false,
    bool positioned = false,
    Future<void> Function(P8PLease)? beforeWrite,
    void Function(P8PLease)? onVerified,
    void Function(P8PLease)? onWritten,
    void Function(P8PLease)? onPersisted,
  }) async {
    if (book.fileBytes != store.manifest.fileSize ||
        book.fileSha256 != store.manifest.sha256 ||
        book.pieceBytes != AppUpgradeP2PManifest.chunkSize ||
        book.pieceCount != store.manifest.pieceHashes.length) {
      throw ArgumentError('P8P writer content dimensions differ');
    }
    if (positioned && (!book.prefetchEnabled || !store.bufferedWrites)) {
      throw ArgumentError(
        'Positioned writes require bounded prefetch and a buffered store',
      );
    }
    final prefix = await store.verifyPrefix();
    if (book.closed || prefix != book.persistedBytes) {
      throw const AppUpgradeP2PFailure('prefix_changed');
    }
    return P8POrderedWriter._(book, store, positioned)
      .._paused = paused
      .._beforeWrite = beforeWrite
      .._onVerified = onVerified
      .._onWritten = onWritten
      .._onPersisted = onPersisted;
  }

  final P8PLeaseBook book;
  final AppUpgradeP2PPieceStore store;
  final _sinceWrite = Stopwatch();
  int _maxWriteGapUs = 0, _gapIoUs = 0, _gapPiece = 0, _gapPrefix = 0;
  Map<String, int> get writeGapMetrics => _maxWriteGapUs == 0
      ? const {}
      : {
          'write_gap_us': _maxWriteGapUs,
          'write_gap_io_us': _gapIoUs,
          'write_gap_piece': _gapPiece,
          'write_gap_prefix': _gapPrefix,
        };
  bool _positioned;
  bool get positioned => _positioned;

  /// The stopped HTTPS bootstrap is imported in prefix order first. Once it
  /// has drained, future network pieces may use the private positioned file.
  void enablePositionedWrites() {
    if (!book.prefetchEnabled || !store.bufferedWrites) {
      throw StateError(
        'Positioned writes require bounded prefetch and a buffered store',
      );
    }
    _positioned = true;
    _kick();
  }

  void Function()? onCapacityChanged;
  final _buffers = <int, Uint8List>{};
  Future<void> _idle = Future<void>.value();
  bool _draining = false;
  Future<void>? _closing;
  Object? _failure;
  StackTrace? _failureStack;
  bool _paused = false;
  Future<void> Function(P8PLease)? _beforeWrite;
  void Function(P8PLease)? _onVerified;
  void Function(P8PLease)? _onWritten;
  void Function(P8PLease)? _onPersisted;

  int get bufferedPieces => _buffers.length;

  /// Reject stale ownership before hashing. External buffers are copied.
  /// A sealed receipt from this store can be reused directly.
  bool submit(P8PLease lease, Uint8List bytes) {
    if (_closing != null || !book.accepts(lease)) return false;
    final owned = store.verifyOwnedPiece(lease.index, bytes);
    if (!book.verified(lease)) return false;
    _buffers[lease.index] = owned;
    // The accepted SHA is distinct from the later contiguous write receipt.
    _onVerified?.call(lease);
    _kick();
    return true;
  }

  void resume() {
    _paused = false;
    _kick();
  }

  void _kick() {
    if (!_paused && !_draining && _closing == null && !book.closed) {
      _draining = true;
      _idle = _drain();
      // An asynchronous disk error must remain observable without becoming an
      // unhandled error if the transport is still waiting for another piece.
      unawaited(_idle.then<void>((_) {}, onError: (Object _) {}));
    }
  }

  Future<void> get idle async {
    await _idle;
    if (_failure != null) {
      Error.throwWithStackTrace(_failure!, _failureStack!);
    }
  }

  Future<void> _drain() async {
    P8PWrite? activeWrite;
    try {
      while (_closing == null) {
        final write = book.beginWrite(positioned: positioned);
        if (write == null) {
          if (book.closed) {
            _buffers.clear();
            if (!positioned) await store.close();
          }
          break;
        }
        activeWrite = write;
        final bytes = _buffers[write.index];
        if (bytes == null) throw StateError('P8P verified buffer missing');
        await _beforeWrite?.call(write.lease);
        final useOffset = positioned;
        if (useOffset) {
          final beforeIo = _sinceWrite.elapsedMicroseconds;
          await store.writeAt(book.persistedBytes, write.index, bytes);
          final gap = _sinceWrite.elapsedMicroseconds;
          // Sample completed writes, including those beyond the first hole.
          // Exclude startup and save just the worst gap and its write duration.
          if (_sinceWrite.isRunning && gap >= 500000 && gap > _maxWriteGapUs) {
            _maxWriteGapUs = gap;
            _gapIoUs = gap - beforeIo;
            _gapPiece = write.index;
            _gapPrefix = book.persistedPieces;
          }
          _sinceWrite
            ..reset()
            ..start();
        } else {
          await store.append(
            write.index * AppUpgradeP2PManifest.chunkSize,
            write.index,
            bytes,
          );
        }
        final contiguous = book.persisted(write);
        activeWrite = null;
        _buffers.remove(write.index);
        onCapacityChanged?.call();
        _onWritten?.call(write.lease);
        for (final lease in contiguous) {
          if (useOffset) store.creditContiguous(lease.bytes);
          _onPersisted?.call(lease);
        }
      }
    } catch (error, stack) {
      _failure = error;
      _failureStack = stack;
      if (activeWrite != null) book.writeFailed(activeWrite);
      book.close();
      _buffers.clear();
      onCapacityChanged?.call();
      rethrow;
    } finally {
      _draining = false;
    }
  }

  /// Does not acknowledge network cancellations: adapters must quiesce their
  /// own requests. Await this before handing the same file to another writer.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    book.close();
    try {
      await idle;
    } finally {
      _buffers.clear();
      if (positioned) {
        try {
          await store.finishPositioned(
            book.persistedPieces,
            book.persistedBytes,
          );
        } finally {
          book.discardWrittenTail();
        }
      } else {
        await store.close();
      }
    }
  }
}
