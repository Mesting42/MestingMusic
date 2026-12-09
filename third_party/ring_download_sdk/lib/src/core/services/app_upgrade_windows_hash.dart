import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Internal Windows accelerator. Every call hashes the actual bytes; no digest
/// is cached. Unsupported systems retain the Dart SHA-256 implementation.
class AppUpgradeWindowsHash {
  // One normal download piece per CNG update. Larger inputs stay bounded.
  static const _blockBytes = 1024 * 1024;

  static String? tryBytes(Uint8List bytes) {
    if (!Platform.isWindows) return null;
    final hash = _CngHash.tryOpen(bytes.length.clamp(1, _blockBytes));
    if (hash == null) return null;
    try {
      return hash.digestBytes(bytes);
    } finally {
      hash.close();
    }
  }

  /// Runs inside the file hash isolate. Reader and native allocations are
  /// released before returning either a digest or an error to its owner.
  static Future<String?> tryFile(String path) async {
    if (!Platform.isWindows) return null;
    final hash = _CngHash.tryOpen(_blockBytes);
    if (hash == null) return null;
    RandomAccessFile? reader;
    try {
      reader = await File(path).open();
      final expected = reader.lengthSync();
      var total = 0;
      // Only the worker isolate blocks. readIntoSync fills CNG's own buffer
      // directly, avoiding a dispatched read and a second copy per chunk.
      while (true) {
        final count = reader.readIntoSync(hash.view);
        if (count == 0) break;
        total += count;
        if (total > expected) {
          throw const FileSystemException('file_hash_failed');
        }
        hash.add(count);
      }
      if (total != expected || reader.lengthSync() != expected) {
        throw const FileSystemException('file_hash_failed');
      }
      return hash.finish();
    } finally {
      try {
        await reader?.close();
      } finally {
        hash.close();
      }
    }
  }
}

/// Owned by an open download writer. CNG resets a reusable SHA-256 handle
/// after each successful finish; an update or finish error retires the handle.
class AppUpgradeWindowsPieceHash {
  _CngHash? _hash = _CngHash.tryOpen(
    AppUpgradeWindowsHash._blockBytes,
    reusable: true,
  );

  String? tryDigest(Uint8List bytes) {
    final hash = _hash;
    if (hash == null) return null;
    try {
      return hash.digestBytes(bytes);
    } on FileSystemException {
      close();
      return null;
    }
  }

  void close() {
    final hash = _hash;
    _hash = null;
    hash?.close();
  }
}

typedef _OpenNative =
    Int32 Function(
      Pointer<Pointer<Void>>,
      Pointer<Utf16>,
      Pointer<Utf16>,
      Uint32,
    );
typedef _OpenDart =
    int Function(Pointer<Pointer<Void>>, Pointer<Utf16>, Pointer<Utf16>, int);
typedef _CreateNative =
    Int32 Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Pointer<Uint8>,
      Uint32,
      Pointer<Uint8>,
      Uint32,
      Uint32,
    );
typedef _CreateDart =
    int Function(
      Pointer<Void>,
      Pointer<Pointer<Void>>,
      Pointer<Uint8>,
      int,
      Pointer<Uint8>,
      int,
      int,
    );
typedef _DataNative =
    Int32 Function(Pointer<Void>, Pointer<Uint8>, Uint32, Uint32);
typedef _DataDart = int Function(Pointer<Void>, Pointer<Uint8>, int, int);
typedef _DestroyNative = Int32 Function(Pointer<Void>);
typedef _DestroyDart = int Function(Pointer<Void>);
typedef _CloseNative = Int32 Function(Pointer<Void>, Uint32);
typedef _CloseDart = int Function(Pointer<Void>, int);

class _CngApi {
  _CngApi(DynamicLibrary library)
    : open = library.lookupFunction<_OpenNative, _OpenDart>(
        'BCryptOpenAlgorithmProvider',
      ),
      create = library.lookupFunction<_CreateNative, _CreateDart>(
        'BCryptCreateHash',
      ),
      data = library.lookupFunction<_DataNative, _DataDart>('BCryptHashData'),
      finish = library.lookupFunction<_DataNative, _DataDart>(
        'BCryptFinishHash',
      ),
      destroy = library.lookupFunction<_DestroyNative, _DestroyDart>(
        'BCryptDestroyHash',
      ),
      close = library.lookupFunction<_CloseNative, _CloseDart>(
        'BCryptCloseAlgorithmProvider',
      );

  final _OpenDart open;
  final _CreateDart create;
  final _DataDart data;
  final _DataDart finish;
  final _DestroyDart destroy;
  final _CloseDart close;

  static final _CngApi? instance = _load();
  static _CngApi? _load() {
    if (!Platform.isWindows) return null;
    try {
      return _CngApi(DynamicLibrary.open('bcrypt.dll'));
    } on ArgumentError {
      return null;
    }
  }
}

class _CngHash {
  _CngHash(this.api, this.arena);
  final _CngApi api;
  final Arena arena;
  Pointer<Void> algorithm = nullptr;
  Pointer<Void> handle = nullptr;
  late final Pointer<Uint8> buffer;
  late final Uint8List view;
  late final Pointer<Uint8> digest;
  var closed = false;

  static _CngHash? tryOpen(int bufferSize, {bool reusable = false}) {
    final api = _CngApi.instance;
    if (api == null) return null;
    final hash = _CngHash(api, Arena());
    try {
      final algorithm = hash.arena<Pointer<Void>>();
      final name = 'SHA256'.toNativeUtf16(allocator: hash.arena);
      const bcryptHashReusableFlag = 0x20;
      final flags = reusable ? bcryptHashReusableFlag : 0;
      final opened = api.open(algorithm, name, nullptr, flags);
      if (opened < 0) {
        hash.close();
        return null;
      }
      hash.algorithm = algorithm.value;
      final handle = hash.arena<Pointer<Void>>();
      // Windows 7+ owns and frees the hash object together with its handle.
      final created = api.create(
        hash.algorithm,
        handle,
        nullptr,
        0,
        nullptr,
        0,
        flags,
      );
      if (created < 0) {
        hash.close();
        return null;
      }
      hash.handle = handle.value;
      // Only the freshly written prefix is passed to BCryptHashData. Keep
      // handle out-parameters zero-initialized, but skip zeroing the scratch.
      hash.buffer = hash.arena.using(malloc<Uint8>(bufferSize), malloc.free);
      hash.view = hash.buffer.asTypedList(bufferSize);
      hash.digest = hash.arena<Uint8>(32);
      return hash;
    } catch (_) {
      hash.close();
      rethrow;
    }
  }

  void add(int count) => _check(api.data(handle, buffer, count, 0));

  String digestBytes(Uint8List bytes) {
    for (var start = 0; start < bytes.length; start += view.length) {
      final count = (bytes.length - start).clamp(0, view.length);
      view.setRange(0, count, bytes, start);
      add(count);
    }
    return finish();
  }

  String finish() {
    _check(api.finish(handle, digest, 32, 0));
    return digest
        .asTypedList(32)
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  void close() {
    if (closed) return;
    closed = true;
    try {
      try {
        if (handle != nullptr) _check(api.destroy(handle));
      } finally {
        if (algorithm != nullptr) _check(api.close(algorithm, 0));
      }
    } finally {
      arena.releaseAll();
    }
  }

  static void _check(int status) {
    if (status < 0) throw const FileSystemException('file_hash_failed');
  }
}
