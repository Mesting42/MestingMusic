import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'app_upgrade_android_piece_hash.dart';
import 'app_upgrade_file_io.dart';
import 'app_upgrade_p2p_protocol.dart';
import 'app_upgrade_positioned_file.dart';
import 'app_upgrade_windows_hash.dart';

/// HTTPS sees only a contiguous prefix. A mixed transfer can temporarily own
/// a private file with gaps. Only whole SHA-verified pieces are shared.
class AppUpgradeP2PPieceStore {
  AppUpgradeP2PPieceStore(
    this.file,
    this.manifest, {
    this.bufferedWrites = false,
  });
  final File file;
  final AppUpgradeP2PManifest manifest;
  // The receive task exclusively owns this writer. Readers/sharing stores keep
  // the original short-lived handles; no wire-protocol or window change.
  final bool bufferedWrites;
  final Set<int> verifiedPieces = {};
  RandomAccessFile? _writer;
  AppUpgradePositionedFile? _positioned;
  int _readers = 0;
  Completer<void>? _readersDone, _moving;
  int _cursor = 0;
  int _unflushedBytes = 0;
  final Stopwatch _sinceFlush = Stopwatch();
  final _metrics = <String, int>{};
  late final _androidPieceHash = AppUpgradeAndroidPieceHash();
  AppUpgradeWindowsPieceHash? _windowsPieceHash;
  // Only this store issues receipts for exclusively owned, sealed buffers.
  // Weak keys allow their payloads to be reclaimed after the write.
  final _verifiedPayloads = Expando<_VerifiedPayload>();
  Map<String, int> get metrics => Map.unmodifiable(_metrics);

  void _add(String key, int value) =>
      _metrics.update(key, (old) => old + value, ifAbsent: () => value);

  bool _reuseVerifiedPayload(int index, Uint8List bytes) {
    final size = manifest.pieceSize(index);
    final receipt = _verifiedPayloads[bytes];
    if (size > 0 &&
        receipt != null &&
        receipt.index == index &&
        receipt.length == size &&
        receipt.sha256 == manifest.pieceHashes[index]) {
      _add('piece_verify_reused', 1);
      return true;
    }
    return false;
  }

  bool validPiece(int index, Uint8List bytes) {
    if (_reuseVerifiedPayload(index, bytes)) return true;
    final size = manifest.pieceSize(index);
    final watch = Stopwatch()..start();
    final valid =
        size > 0 &&
        bytes.length == size &&
        _pieceSha256(bytes) == manifest.pieceHashes[index];
    _add('piece_verify_us', watch.elapsedMicroseconds);
    _add('piece_verify_calls', 1);
    return valid;
  }

  String _pieceSha256(Uint8List bytes) {
    if (Platform.isAndroid) {
      final digest = _androidPieceHash.tryDigest(bytes);
      _add(
        digest == null
            ? 'piece_android_sha_fallbacks'
            : 'piece_android_sha_calls',
        1,
      );
      if (digest != null) return digest;
    } else if (Platform.isWindows) {
      // Only an open buffered writer owns native resources between calls.
      // Readers and callbacks arriving after close still hash independently.
      if (_writer != null) {
        final hash = _windowsPieceHash ??= AppUpgradeWindowsPieceHash();
        final digest = hash.tryDigest(bytes);
        if (digest != null) {
          _add('piece_windows_reusable_sha_calls', 1);
          return digest;
        }
      }
      final digest = AppUpgradeWindowsHash.tryBytes(bytes);
      if (digest != null) return digest;
    }
    return sha256.convert(bytes).toString();
  }

  /// Keep the SDK's frozen range or snapshot a caller's potentially aliased
  /// bytes. Both paths require this store's manifest check.
  Uint8List verifyOwnedPiece(int index, Uint8List bytes) {
    if (_reuseVerifiedPayload(index, bytes)) return bytes;
    final size = manifest.pieceSize(index);
    if (size <= 0 || bytes.length != size) {
      throw const AppUpgradeP2PFailure('piece_checksum_mismatch');
    }
    if (ReceivedPieceBuffer._httpRanges[bytes] == true) {
      final verified = _verifyFrozen(index, bytes);
      _add('https_copy_avoided_bytes', size);
      return verified;
    }
    return _verifyFrozen(index, Uint8List.fromList(bytes).asUnmodifiableView());
  }

  Uint8List _verifyFrozen(int index, Uint8List frozen) {
    if (!validPiece(index, frozen)) {
      throw const AppUpgradeP2PFailure('piece_checksum_mismatch');
    }
    _verifiedPayloads[frozen] = _VerifiedPayload(
      index,
      manifest.pieceHashes[index],
      frozen.length,
    );
    return frozen;
  }

  /// Receiving may repair a prefix; sharing must inspect without altering it.
  Future<int> verifyPrefix({bool repairInvalid = true}) async {
    await close();
    verifiedPieces.clear();
    if (!file.existsSync()) return 0;
    var length = await file.length();
    if (length > manifest.fileSize) {
      if (repairInvalid) await _truncate(0);
      return 0;
    }
    for (var index = 0; index < manifest.pieceHashes.length; index++) {
      final start = index * AppUpgradeP2PManifest.chunkSize;
      final end = start + manifest.pieceSize(index);
      if (end > length) break; // Keep partial HTTPS tail, but never share it.
      final digest = await sha256.bind(file.openRead(start, end)).first;
      if (digest.toString() != manifest.pieceHashes[index]) {
        if (repairInvalid) await _truncate(start);
        length = start;
        break;
      }
      verifiedPieces.add(index);
    }
    return length;
  }

  Future<void> append(int offset, int index, Uint8List bytes) async {
    if (_positioned != null) throw StateError('Positioned writer owns file');
    if (_verifiedPayloads[bytes] == null) {
      bytes = verifyOwnedPiece(index, bytes);
    }
    if (!validPiece(index, bytes)) {
      throw const AppUpgradeP2PFailure('piece_checksum_mismatch');
    }
    final length = file.existsSync() ? await file.length() : 0;
    if (length != offset || offset != index * AppUpgradeP2PManifest.chunkSize) {
      throw const AppUpgradeP2PFailure('prefix_changed');
    }
    await _write(file, index, bytes);
  }

  Future<void> _write(
    File target,
    int index,
    Uint8List bytes, {
    int? offset,
  }) async {
    final handle = _writer ?? await target.open(mode: FileMode.append);
    if (_writer == null) {
      _add('piece_open_count', 1);
      if (bufferedWrites) {
        _writer = handle;
        _sinceFlush
          ..reset()
          ..start();
      }
    }
    try {
      final watch = Stopwatch()..start();
      if (offset != null && _cursor != offset) {
        await handle.setPosition(offset);
        _add('piece_seek_calls', 1);
      }
      await handle.writeFrom(bytes);
      if (offset != null) {
        _cursor = offset + bytes.length;
        _add('positioned_written_bytes', bytes.length);
      } else {
        _add('persisted_bytes', bytes.length);
      }
      _add('piece_write_us', watch.elapsedMicroseconds);
      _add('piece_write_calls', 1);
      _unflushedBytes += bytes.length;
      // Checkpoints bound explicit flush work to 4 MiB or the first piece
      // boundary after one second. Cancellation/fallback/final SHA always close.
      if (!bufferedWrites ||
          _unflushedBytes >= 4 * 1024 * 1024 ||
          _sinceFlush.elapsedMilliseconds >= 1000) {
        await _flush(handle);
      }
      verifiedPieces.add(index);
    } finally {
      if (!bufferedWrites) await handle.close();
    }
  }

  Future<void> _flush(RandomAccessFile handle) async {
    if (_unflushedBytes == 0) return;
    final watch = Stopwatch()..start();
    await handle.flush();
    _add('piece_flush_us', watch.elapsedMicroseconds);
    _add('piece_flush_calls', 1);
    _unflushedBytes = 0;
    _sinceFlush
      ..reset()
      ..start();
  }

  /// Await before returning file ownership to HTTPS, renaming, or hashing.
  /// Recovery still rehashes the actual prefix after an abrupt process death.
  Future<void> close() async {
    final handle = _writer;
    final hash = _windowsPieceHash;
    _writer = null;
    _windowsPieceHash = null;
    if (handle == null) return;
    try {
      try {
        hash?.close();
      } finally {
        await _flush(handle);
      }
    } finally {
      _sinceFlush.stop();
      await handle.close();
    }
  }

  Future<Uint8List> readVerified(int index) async {
    // On Windows a live reader can prevent a rename. Only the two path
    // transitions wait for readers. Normal reads still overlap writes.
    while (_moving != null) {
      await _moving!.future;
    }
    if (!verifiedPieces.contains(index)) {
      throw const AppUpgradeP2PFailure('piece_unavailable');
    }
    _readers++;
    try {
      return await _readPiece(index);
    } finally {
      if (--_readers == 0) _readersDone?.complete();
    }
  }

  Future<void> _moveWhenIdle(Future<void> Function() action) async {
    final moving = _moving = Completer<void>();
    try {
      if (_readers != 0) {
        _readersDone = Completer<void>();
        await _readersDone!.future;
      }
      await action();
    } finally {
      _readersDone = _moving = null;
      moving.complete();
    }
  }

  Future<Uint8List> _readPiece(int index) async {
    final start = index * AppUpgradeP2PManifest.chunkSize;
    final buffer = BytesBuilder(copy: false);
    await for (final frame in (_positioned?.current ?? file).openRead(
      start,
      start + manifest.pieceSize(index),
    )) {
      buffer.add(frame);
    }
    final bytes = buffer.takeBytes();
    if (!validPiece(index, bytes)) {
      verifiedPieces.remove(index);
      throw const AppUpgradeP2PFailure('piece_checksum_mismatch');
    }
    return bytes;
  }

  Future<bool> completeAndVerified() async {
    await close();
    if (!file.existsSync() || await file.length() != manifest.fileSize) {
      return false;
    }
    final watch = Stopwatch()..start();
    final digest = await appUpgradeFileSha256(file.path);
    _add('full_sha_us', watch.elapsedMicroseconds);
    _add('full_sha_scans', 1);
    return digest == manifest.sha256;
  }

  Future<void> _truncate(int length) async {
    await close();
    final handle = await file.open(mode: FileMode.append);
    try {
      await handle.truncate(length);
      await handle.flush();
    } finally {
      await handle.close();
    }
  }
}

/// The receiver fills this private allocation directly from frame views. The
/// only mutable alias is consumed before verification. Arbitrary caller-owned
/// Uint8Lists still go through the defensive copy in verifyOwnedPiece.
final class ReceivedPieceBuffer {
  ReceivedPieceBuffer(int length) : _bytes = Uint8List(length);

  Uint8List? _bytes;
  int _filled = 0;
  int get length => _bytes?.length ?? 0;
  int get received => _filled;

  // Range callbacks carry Uint8Lists. This weak identity mark proves only
  // ownership, never integrity. A caller-created view may have mutable aliases.
  static final _httpRanges = Expando<bool>();

  void add(Uint8List frame) {
    final bytes = _bytes;
    if (bytes == null || frame.length > bytes.length - _filled) {
      throw StateError('Invalid received piece buffer');
    }
    bytes.setRange(_filled, _filled + frame.length, frame);
    _filled += frame.length;
  }

  Uint8List _takeFrozen() {
    final bytes = _bytes;
    _bytes = null;
    if (bytes == null || _filled != bytes.length) {
      throw StateError('Incomplete received piece buffer');
    }
    return bytes.asUnmodifiableView();
  }

  static Uint8List _markHttpRange(Uint8List frozen) {
    _httpRanges[frozen] = true;
    return frozen;
  }

  Uint8List finishHttpRange() => _markHttpRange(_takeFrozen());

  /// Read one range of the stopped HTTP bootstrap. A separate handle owns its
  /// seek position, so concurrent cache hits cannot move another read's cursor.
  static Future<Uint8List?> readFileRange(
    String path,
    int start,
    int length,
  ) async {
    if (start < 0 || length <= 0 || length > AppUpgradeP2PManifest.chunkSize) {
      return null;
    }
    final nativeFile = IOOverrides.current == null;
    final RandomAccessFile handle;
    try {
      handle = await File(path).open();
    } on PathNotFoundException {
      return null;
    }
    try {
      if (start != 0) await handle.setPosition(start);
      final first = await handle.read(length);
      if (first.length == length) {
        // Native read() returns fresh bytes. A custom file implementation may
        // retain its result, so snapshot it before issuing an ownership mark.
        final owned = nativeFile ? first : Uint8List.fromList(first);
        return _markHttpRange(owned.asUnmodifiableView());
      }
      if (first.isEmpty) return null;
      final buffer = ReceivedPieceBuffer(length)..add(first);
      while (buffer.received < length) {
        final next = await handle.read(length - buffer.received);
        if (next.isEmpty) return null;
        buffer.add(next);
      }
      return buffer.finishHttpRange();
    } finally {
      await handle.close();
    }
  }

  Uint8List seal(AppUpgradeP2PPieceStore store, int index) {
    final frozen = store._verifyFrozen(index, _takeFrozen());
    store._add('rtc_copy_avoided_bytes', frozen.length);
    return frozen;
  }
}

/// Internal to the single mixed-download writer. Never expose the high water
/// mark of this file as an HTTP Range offset, even after a failed close.
extension PositionedPieceWrites on AppUpgradeP2PPieceStore {
  Future<void> writeAt(int prefixBytes, int index, Uint8List bytes) async {
    if (!bufferedWrites ||
        verifiedPieces.contains(index) ||
        index * AppUpgradeP2PManifest.chunkSize < prefixBytes) {
      throw const AppUpgradeP2PFailure('prefix_changed');
    }
    final owned = verifyOwnedPiece(index, bytes);
    var target = _positioned;
    if (target == null) {
      // Most startup/cache imports are already contiguous. Pay the rename
      // and recovery-record cost only on the first actual gap.
      if (index * AppUpgradeP2PManifest.chunkSize == prefixBytes) {
        await append(prefixBytes, index, owned);
        return;
      }
      await close();
      final next = AppUpgradePositionedFile(file, manifest);
      await _moveWhenIdle(() async {
        await next.begin(prefixBytes);
        _positioned = next;
      });
      target = next;
      _cursor = prefixBytes;
    }
    await _write(
      target.current,
      index,
      owned,
      offset: index * AppUpgradeP2PManifest.chunkSize,
    );
  }

  void creditContiguous(int bytes) {
    if (_positioned != null) _add('persisted_bytes', bytes);
  }

  Future<void> finishPositioned(int prefixPieces, int prefixBytes) async {
    final target = _positioned;
    if (target == null) return close();
    verifiedPieces.removeWhere((index) => index >= prefixPieces);
    await close();
    await _moveWhenIdle(() async {
      await target.finish(prefixBytes);
      _positioned = null;
    });
  }
}

class _VerifiedPayload {
  const _VerifiedPayload(this.index, this.sha256, this.length);
  final int index, length;
  final String sha256;
}
