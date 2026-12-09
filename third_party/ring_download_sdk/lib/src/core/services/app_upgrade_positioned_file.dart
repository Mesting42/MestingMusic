import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import 'app_upgrade_p2p_protocol.dart';

/// Keeps a file with gaps invisible to consumers that resume from .part length.
/// As with the ordinary writer, the caller owns this task's files exclusively.
/// Only [recover] reads the hash list back, after an interrupted transfer.
class AppUpgradePositionedFile {
  AppUpgradePositionedFile(this._part, this._manifest);

  final File _part;
  final AppUpgradeP2PManifest _manifest;
  File? _active;
  File get current => _active ?? _part;

  static const _chunk = AppUpgradeP2PManifest.chunkSize;
  static final _digest = RegExp(r'^[a-f0-9]{64}$');
  static File _work(File part) => File('${part.path}.p8p-work');
  static File _record(File part) => File('${part.path}.p8p-pieces');

  static void _checkPrefix(int prefix, int size) {
    if (prefix < 0 ||
        prefix > size ||
        (prefix != size && prefix % _chunk != 0)) {
      throw const AppUpgradeP2PFailure('prefix_changed');
    }
  }

  /// Write the immutable task identity before moving the contiguous prefix.
  /// A crash before the move leaves .part authoritative, even for a torn record.
  Future<File> begin(int prefixBytes) async {
    if (_active != null) throw StateError('Positioned writer already open');
    final size = _manifest.fileSize;
    _checkPrefix(prefixBytes, size);
    final exists = await _regularFile(_part);
    if ((exists ? await _part.length() : 0) != prefixBytes) {
      throw const AppUpgradeP2PFailure('prefix_changed');
    }
    final hashes = _manifest.pieceHashes;
    if (size <= 0 ||
        !_digest.hasMatch(_manifest.sha256) ||
        hashes.length != (size + _chunk - 1) ~/ _chunk ||
        !hashes.every(_digest.hasMatch)) {
      throw const AppUpgradeP2PFailure('manifest_piece_hashes_invalid');
    }
    final work = _work(_part);
    final record = _record(_part);
    if (await _regularFile(work)) {
      throw FileSystemException('Unrecovered positioned download', work.path);
    }
    final body = '${_header(size, _manifest.sha256)}${hashes.join('\n')}\n';
    await record.create(exclusive: true);
    var reserved = false;
    try {
      await record.writeAsString(
        '$body${crypto.sha256.convert(ascii.encode(body))}',
        flush: true,
      );
      // Reserve both names exclusively. File.rename can replace its target.
      await work.create(exclusive: true);
      reserved = true;
      if (exists) await _part.rename(work.path);
      _active = work;
      return work;
    } catch (_) {
      if (reserved) await work.delete();
      await record.delete();
      rethrow;
    }
  }

  /// The writer has already closed its handle. Only a contiguous, committed
  /// prefix may reappear under the ordinary HTTP resume filename.
  Future<void> finish(int prefixBytes) async {
    final work = _active;
    if (work == null) return;
    _checkPrefix(prefixBytes, _manifest.fileSize);
    await _restore(_part, work, prefixBytes);
    _active = null;
    await _record(_part).delete();
  }

  static Future<void> _restore(File part, File work, int prefix) async {
    if (!await _regularFile(work)) {
      throw const AppUpgradeP2PFailure('prefix_changed');
    }
    final handle = await work.open(mode: FileMode.append);
    try {
      final length = await handle.length();
      if (length < prefix) throw const AppUpgradeP2PFailure('prefix_changed');
      if (length != prefix) await handle.truncate(prefix);
      await handle.flush();
    } finally {
      await handle.close();
    }
    // A crash between reservation and rename can leave an empty .part, never
    // a hole at an offset that a later HTTPS request might trust.
    await part.create(exclusive: true);
    try {
      await work.rename(part.path);
    } catch (_) {
      await part.delete();
      rethrow;
    }
  }

  static String _header(int size, String digest) => 'p8p-1\n$size\n$digest\n';

  /// No paths or offsets come from the record. Bound the read by the expected
  /// release dimensions and check the record itself before trusting any hash.
  static Future<List<String>?> _readHashes(
    File record,
    int size,
    String digest,
  ) async {
    if (size <= 0 || !_digest.hasMatch(digest)) return null;
    final count = (size + _chunk - 1) ~/ _chunk;
    final header = _header(size, digest);
    final expected = header.length + count * 65 + 64;
    if (await record.length() != expected) return null;
    final bytes = await record.readAsBytes();
    if (bytes.length != expected || bytes.any((byte) => byte > 127)) {
      return null;
    }
    final text = ascii.decode(bytes);
    if (!text.startsWith(header)) return null;
    final body = text.substring(0, expected - 64);
    if (!body.endsWith('\n') ||
        crypto.sha256.convert(ascii.encode(body)).toString() !=
            text.substring(expected - 64)) {
      return null;
    }
    final hashes = body.substring(header.length, body.length - 1).split('\n');
    return hashes.length == count && hashes.every(_digest.hasMatch)
        ? hashes
        : null;
  }

  /// Run before bootstrap copies .part or any HTTPS consumer reads its length.
  /// Validate complete pieces up to the first mismatch, including a short final
  /// piece only when all its bytes are present. Final package SHA is still due.
  static Future<void> recover(File part, int fileSize, String sha256) async {
    final work = _work(part);
    final record = _record(part);
    if (!await _regularFile(work)) {
      await _deleteIfPresent(record);
      return;
    }
    if (await _regularFile(part) || !await _regularFile(record)) {
      await discard(part);
      return;
    }
    final hashes = await _readHashes(record, fileSize, sha256.toLowerCase());
    if (hashes == null) {
      await discard(part);
      return;
    }
    var prefix = 0;
    final handle = await work.open();
    try {
      for (final hash in hashes) {
        final length = (fileSize - prefix).clamp(0, _chunk);
        final bytes = await handle.read(length);
        if (bytes.length != length ||
            crypto.sha256.convert(bytes).toString() != hash) {
          break;
        }
        prefix += length;
      }
    } finally {
      await handle.close();
    }
    await _restore(part, work, prefix);
    await record.delete();
  }

  static Future<void> discard(File part) async {
    await _deleteIfPresent(_work(part));
    await _deleteIfPresent(_record(part));
  }

  static Future<void> _deleteIfPresent(File file) async {
    if (await _regularFile(file)) await file.delete();
  }

  static Future<bool> _regularFile(File file) async {
    final type = await FileSystemEntity.type(file.path, followLinks: false);
    if (type == FileSystemEntityType.notFound) return false;
    if (type != FileSystemEntityType.file) {
      throw FileSystemException('Expected a regular download file', file.path);
    }
    return true;
  }
}
