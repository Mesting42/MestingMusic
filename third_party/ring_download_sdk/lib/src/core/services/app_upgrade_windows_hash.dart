import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

/// Internal Windows accelerator. Every call hashes the actual bytes; no digest
/// is cached. Unsupported systems retain the Dart SHA-256 implementation.
class AppUpgradeWindowsHash {
  static String? tryBytes(Uint8List bytes) {
    if (!Platform.isWindows) return null;
    final hash = _CngHash.tryOpen();
    if (hash == null) return null;
    try {
      for (var start = 0; start < bytes.length; start += _CngHash.bufferSize) {
        final count = (bytes.length - start).clamp(0, _CngHash.bufferSize);
        hash.buffer.asTypedList(count).setRange(0, count, bytes, start);
        hash.add(count);
      }
      return hash.finish();
    } finally {
      hash.close();
    }
  }

  /// Runs inside the file hash isolate. Reader and native allocations are
  /// released before returning either a digest or an error to its owner.
  static Future<String?> tryFile(String path) async {
    if (!Platform.isWindows) return null;
    final hash = _CngHash.tryOpen();
    if (hash == null) return null;
    RandomAccessFile? reader;
    try {
      reader = await File(path).open();
      final expected = await reader.length();
      var total = 0;
      final view = hash.buffer.asTypedList(_CngHash.bufferSize);
      while (true) {
        final count = await reader.readInto(view);
        if (count == 0) break;
        total += count;
        if (total > expected) {
          throw const FileSystemException('file_hash_failed');
        }
        hash.add(count);
      }
      if (total != expected || await reader.length() != expected) {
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
  static const bufferSize = 64 * 1024;
  final _CngApi api;
  final Arena arena;
  Pointer<Void> algorithm = nullptr;
  Pointer<Void> handle = nullptr;
  late final Pointer<Uint8> buffer;
  late final Pointer<Uint8> digest;
  var closed = false;

  static _CngHash? tryOpen() {
    final api = _CngApi.instance;
    if (api == null) return null;
    final hash = _CngHash(api, Arena());
    try {
      final algorithm = hash.arena<Pointer<Void>>();
      final name = 'SHA256'.toNativeUtf16(allocator: hash.arena);
      final opened = api.open(algorithm, name, nullptr, 0);
      hash.algorithm = algorithm.value;
      if (opened < 0) {
        hash.close();
        return null;
      }
      final handle = hash.arena<Pointer<Void>>();
      // Windows 7+ owns and frees the hash object together with its handle.
      final created = api.create(
        hash.algorithm,
        handle,
        nullptr,
        0,
        nullptr,
        0,
        0,
      );
      hash.handle = handle.value;
      if (created < 0) {
        hash.close();
        return null;
      }
      hash.buffer = hash.arena<Uint8>(bufferSize);
      hash.digest = hash.arena<Uint8>(32);
      return hash;
    } catch (_) {
      hash.close();
      rethrow;
    }
  }

  void add(int count) => _check(api.data(handle, buffer, count, 0));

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
