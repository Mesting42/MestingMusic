import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;

// Only the private token that the outer HTTPS owner creates for its P2P
// receiver may borrow that ownership. Unrelated clients acquire their own.
final mixedDownloadOwners = Expando<AppUpgradeFileOwner>();

Future<T> withP8PFileOwner<T>(
  File part,
  Object? token,
  Future<T> Function() action,
) async {
  final outer = token == null ? null : mixedDownloadOwners[token];
  if (outer != null && outer.owns(part)) return action();
  final owner = await AppUpgradeFileOwner.acquire(part);
  try {
    return await action();
  } finally {
    await owner.release();
  }
}

/// The lock file has a stable inode across callers and process restarts. The
/// operating system drops the lock when its owning handle or process exits.
final class AppUpgradeFileOwner {
  AppUpgradeFileOwner._(this._key, this._close);
  final String _key;
  Future<void> Function()? _close;
  static final _releasePart = RegExp(
    r'-[0-9a-f]{12}\.(apk|exe)\.part$',
    caseSensitive: false,
  );

  static File keyForPart(File part) {
    final normalized = path.normalize(part.absolute.path);
    final name = path
        .basename(normalized)
        .replaceFirstMapped(_releasePart, (m) => '.${m[1]}.part');
    return File(path.join(path.dirname(normalized), name));
  }

  static String _keyFor(File part) {
    final key = keyForPart(part).path;
    return Platform.isWindows ? key.toLowerCase() : key;
  }

  bool owns(File part) => _close != null && _key == _keyFor(part);

  static Future<AppUpgradeFileOwner> acquire(File part) async {
    final key = _keyFor(part);
    final parent = part.absolute.parent;
    await parent.create(recursive: true);
    final realParent = await parent.resolveSymbolicLinks();
    final canonical = _keyFor(
      File(path.join(realParent, path.basename(part.path))),
    );
    final lockRoot = path.basename(realParent).toLowerCase() == 'app-upgrades'
        ? path.dirname(realParent)
        : realParent;
    final locks = await Directory(
      path.join(lockRoot, '.ring-download-locks'),
    ).create(recursive: true);
    final digest = sha256.convert(utf8.encode(canonical));
    final guard = File(path.join(locks.path, '$digest.lock'));
    if (!Platform.isWindows) {
      final close = _UnixFileLock.instance.acquire(guard);
      return AppUpgradeFileOwner._(key, () async => close());
    }
    final handle = await guard.open(mode: FileMode.append);
    try {
      await handle.lock(FileLock.exclusive, 0, 1);
    } on FileSystemException catch (error) {
      await handle.close();
      if (error.osError?.errorCode == 33) {
        throw StateError('download_already_active');
      }
      rethrow;
    } catch (_) {
      await handle.close();
      rethrow;
    }
    return AppUpgradeFileOwner._(key, handle.close);
  }

  Future<void> release() async {
    final close = _close;
    _close = null;
    await close?.call();
  }
}

// flock is attached to an open file description. Two isolates in the same
// process with independent descriptors must contend just like two processes.
final class _UnixFileLock {
  _UnixFileLock(DynamicLibrary libc)
    : _open = libc
          .lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>),
            Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>)
          >('fopen'),
      _fd = libc
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('fileno'),
      _flock = libc
          .lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>(
            'flock',
            isLeaf: true,
          ),
      _close = libc
          .lookupFunction<
            Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)
          >('fclose'),
      _errno = libc
          .lookupFunction<Pointer<Int32> Function(), Pointer<Int32> Function()>(
            Platform.isAndroid
                ? '__errno'
                : Platform.isLinux
                ? '__errno_location'
                : '__error',
            isLeaf: true,
          );
  static final instance = _UnixFileLock(
    Platform.isAndroid
        ? DynamicLibrary.open('libc.so')
        : DynamicLibrary.process(),
  );
  final Pointer<Void> Function(Pointer<Utf8>, Pointer<Utf8>) _open;
  final int Function(Pointer<Void>) _fd, _close;
  final int Function(int, int) _flock;
  final Pointer<Int32> Function() _errno;

  void Function() acquire(File lock) => using((arena) {
    final filename = lock.path.toNativeUtf8(allocator: arena);
    final mode = 'a'.toNativeUtf8(allocator: arena);
    final errno = _errno();
    final stream = _open(filename, mode);
    if (stream == nullptr) {
      throw FileSystemException(
        'Cannot open download lock',
        lock.path,
        OSError('fopen', errno.value),
      );
    }
    try {
      final fd = _fd(stream);
      if (fd < 0) {
        throw FileSystemException(
          'Cannot open download lock descriptor',
          lock.path,
        );
      }
      while (_flock(fd, 2 | 4) != 0) {
        // LOCK_EX | LOCK_NB
        final code = errno.value;
        if (code == 4) continue; // EINTR
        if (code == (Platform.isAndroid || Platform.isLinux ? 11 : 35)) {
          throw StateError('download_already_active');
        }
        throw FileSystemException(
          'Cannot lock download',
          lock.path,
          OSError('flock', code),
        );
      }
      return () {
        _close(stream);
      };
    } catch (_) {
      _close(stream);
      rethrow;
    }
  });
}
