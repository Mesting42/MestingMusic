import '../../core/network/system_music_io_client.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../core/security/avatar_image_validator.dart';
import '../../core/diagnostics/local_music_diagnostics.dart';
import '../utils/media_uri.dart';
import '../../core/platform/windows_desktop.dart';
import 'public_artwork_fetch.dart';
import '../../core/performance/background_json.dart';

typedef PersistentNetworkImageDirectoryProvider = Future<Directory> Function();

/// Keeps validated remote images in the app-private storage directory.
///
/// [cacheKey] identifies the logical image owner (for example a social user),
/// while the URL path distinguishes avatar replacements. Volatile URL query
/// parameters, such as download signatures, deliberately do not create a
/// second cache entry for the same image.
class PersistentNetworkImageCache {
  PersistentNetworkImageCache({
    http.Client? client,
    PersistentNetworkImageDirectoryProvider? directoryProvider,
    Duration requestTimeout = const Duration(seconds: 18),
    this.maxBytes = 256 * 1024 * 1024,
    this.maxFiles = 4000,
  }) : _client = client ?? SystemMusicIoClient(),
       _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
       _requestTimeout = requestTimeout;

  static const directoryName = 'mesting_network_image_cache';

  final http.Client _client;
  final PersistentNetworkImageDirectoryProvider _directoryProvider;
  final Duration _requestTimeout;
  final int maxBytes, maxFiles;
  Future<void>? _initializing;
  Directory? _root;
  final _validated = <String>{};
  final _disk = <String, ({int bytes, DateTime used})>{};
  int _diskBytes = 0;
  final _contentFiles = <String, String>{};
  final _contentEdges = <String, int>{};
  bool _contentIndexDirty = false;
  Timer? _indexFlushTimer;
  Future<void> _maintenance = Future.value();
  final Map<String, File> _memoryFiles = <String, File>{};
  final Map<String, Future<File?>> _pendingLoads = <String, Future<File?>>{};
  final Map<String, Future<void>> _invalidating = {};
  bool get initialized => _root != null;

  /// Warm the filename index alongside native startup, before cached page
  /// data mounts its covers. Decoding remains sized to each visible widget.
  Future<void> initialize() => _initializing ??= _initialize();
  Future<void> _initialize() async {
    try {
      final base = await _directoryProvider();
      final root = Directory(
        '${base.path}${Platform.pathSeparator}$directoryName',
      );
      await root.create(recursive: true);
      _root = root;
      final index = File('${root.path}/content-index-v1.json');
      try {
        if (await index.exists() && await index.length() <= 1024 * 1024) {
          final saved = await decodeJsonText(await index.readAsString()) as Map;
          for (final item in saved.entries.take(maxFiles)) {
            final value = item.value;
            final file = value is Map ? value['file'] : value;
            if (RegExp(r'^[a-f0-9]{64}$').hasMatch('${item.key}') &&
                RegExp(r'^[a-f0-9]{64}$').hasMatch('$file')) {
              _contentFiles['${item.key}'] = '$file';
              _contentEdges['${item.key}'] = value is Map
                  ? int.tryParse('${value['edge']}') ?? 0
                  : 0;
            }
          }
        }
      } on Object {
        /* A corrupt optional index cannot invalidate images. */
      }
      await for (final entry in root.list(followLinks: false)) {
        if (entry is! File) continue;
        final name = entry.uri.pathSegments.last;
        if (name == 'content-index-v1.json.tmp') {
          await entry.delete();
          continue;
        }
        if (RegExp(r'^[a-f0-9]{64}\.avatar\.[0-9]+\.tmp$').hasMatch(name)) {
          await entry.delete();
          continue;
        }
        if (!RegExp(r'^[a-f0-9]{64}\.avatar$').hasMatch(name)) continue;
        final stat = await entry.stat();
        final key = name.substring(0, 64);
        if (stat.size > 0 &&
            stat.size <= maxAvatarBytes &&
            stat.size <= maxBytes) {
          _memoryFiles[key] = entry;
          _rememberDisk(key, stat.size, stat.modified);
        } else {
          await entry.delete();
        }
      }
      await _prune();
    } on Object {
      _root = null;
    }
  }

  Future<void> _prune() async {
    if (_diskBytes <= maxBytes && _disk.length <= maxFiles) return;
    final keys = _disk.keys.toList()
      ..sort((a, b) => _disk[a]!.used.compareTo(_disk[b]!.used));
    for (final key in keys) {
      if (_diskBytes <= maxBytes && _disk.length <= maxFiles) break;
      _forgetDisk(key);
      _validated.remove(key);
      final file = _memoryFiles.remove(key);
      if (file != null) {
        try {
          await file.delete();
        } on Object {
          /* Disposable image. */
        }
      }
    }
  }

  void _rememberDisk(String key, int bytes, DateTime used) {
    _diskBytes += bytes - (_disk[key]?.bytes ?? 0);
    _disk[key] = (bytes: bytes, used: used);
  }

  void _forgetDisk(String key) => _diskBytes -= _disk.remove(key)?.bytes ?? 0;

  /// Returns an already-resolved file without waiting for disk I/O.
  File? peek({required String cacheKey, required String url}) {
    final key = _cacheFileKey(cacheKey: cacheKey, url: url);
    if (key == null) return null;
    final file = _memoryFiles[key];
    if (file == null) return null;
    if (file.existsSync()) {
      _noteContent(cacheKey, url, key);
      final metadata = _disk[key];
      if (metadata != null) {
        _disk[key] = (bytes: metadata.bytes, used: DateTime.now());
      }
      return file;
    }
    _memoryFiles.remove(key);
    return null;
  }

  /// Scrolling rows use the startup index without stat calls, URL migrations,
  /// or maintenance writes on the layout thread. Missing/corrupt bytes are
  /// recovered through the same FileImage error path as other callers.
  ({File? file, bool exact}) peekForViewport({
    required String cacheKey,
    required String url,
  }) {
    final key = _cacheFileKey(cacheKey: cacheKey, url: url);
    final exact = _memoryFiles[key];
    if (exact != null) return (file: exact, exact: true);
    final content = _contentKey(cacheKey, url);
    return (file: _memoryFiles[_contentFiles[content]], exact: false);
  }

  /// Restore a previously viewed thumbnail when the caller knows only the
  /// original cover URL. The index contains hashes only, never URL/token data.
  File? peekContent({required String cacheKey, required String url}) {
    final exact = peek(cacheKey: cacheKey, url: url);
    if (exact != null) return exact;
    final content = _contentKey(cacheKey, url);
    final key = _contentFiles[content];
    final indexed = _memoryFiles[key];
    if (indexed != null && indexed.existsSync()) return indexed;
    // Migration for 1.0.26/27: old filenames do not retain their source URL.
    // Resolve established square thumbnail sizes from the in-memory index.
    for (final size in [
      192,
      216,
      240,
      288,
      324,
      360,
      384,
      480,
      540,
      600,
      720,
      768,
      960,
      1024,
    ]) {
      final found = peek(
        cacheKey: cacheKey,
        url: sizedArtworkUri(url, width: size, height: size),
      );
      if (found != null) return found;
    }
    return null;
  }

  void _noteContent(String owner, String url, String fileKey) {
    final key = _contentKey(owner, url);
    final edge = _thumbnailEdge(url);
    final existing = _memoryFiles[_contentFiles[key]];
    if (existing != null &&
        existing.existsSync() &&
        (_contentEdges[key] ?? 0) > edge) {
      return;
    }
    if (_contentFiles[key] == fileKey && _contentEdges[key] == edge) return;
    _contentFiles.remove(key);
    _contentFiles[key] = fileKey;
    _contentEdges[key] = edge;
    while (_contentFiles.length > maxFiles) {
      final oldest = _contentFiles.keys.first;
      _contentFiles.remove(oldest);
      _contentEdges.remove(oldest);
    }
    _contentIndexDirty = true;
  }

  String _contentKey(String owner, String url) => sha256
      .convert(utf8.encode('$owner\n${artworkContentIdentity(url)}'))
      .toString();

  /// Display-time peek stays synchronous and never starts filesystem writes.
  /// Foreground resolves can flush immediately. Scrolling batches share a
  /// delayed index write after their validated image files are available.
  Future<void> flush() {
    _indexFlushTimer?.cancel();
    _indexFlushTimer = null;
    if (!_contentIndexDirty) return _maintenance;
    _contentIndexDirty = false;
    final write = _maintenance.then((_) async {
      final root = _root;
      if (root == null) return;
      final snapshot = {
        for (final entry in _contentFiles.entries)
          entry.key: {
            'file': entry.value,
            'edge': _contentEdges[entry.key] ?? 0,
          },
      };
      final encoded = await encodeJsonValue(snapshot);
      final target = File('${root.path}/content-index-v1.json');
      final temp = File('${target.path}.tmp');
      try {
        await temp.writeAsString(encoded, flush: true);
        await temp.rename(target.path);
      } on Object {
        _contentIndexDirty = true;
        /* An optional acceleration index can be rebuilt. */
      }
    });
    _maintenance = write.then<void>((_) {}, onError: (Object _) {});
    return _maintenance;
  }

  /// Reads a cached image first, downloading and validating it only on a miss.
  Future<File?> resolve({
    required String cacheKey,
    required String url,
    bool deferIndexWrite = false,
  }) {
    final key = _cacheFileKey(cacheKey: cacheKey, url: url);
    if (key == null) return Future<File?>.value();
    final invalidation = _invalidating[key];
    if (invalidation != null) {
      return invalidation.then(
        (_) => resolve(
          cacheKey: cacheKey,
          url: url,
          deferIndexWrite: deferIndexWrite,
        ),
      );
    }
    final memoryFile = peek(cacheKey: cacheKey, url: url);
    if (memoryFile != null && _validated.contains(key)) {
      return deferIndexWrite
          ? Future.value(memoryFile)
          : flush().then((_) => memoryFile);
    }
    // Only a known public thumbnail CDN has a reliable size/content contract.
    // A larger cached thumbnail can serve a smaller widget, while a requested
    // HD upgrade still gets its own deduplicated transfer. Private signed URLs
    // and semantic image versions retain their existing exact-key behavior.
    final edge = _thumbnailEdge(url);
    if (edge > 0) {
      final content = _contentKey(cacheKey, url);
      final file = _memoryFiles[_contentFiles[content]];
      if ((_contentEdges[content] ?? 0) >= edge &&
          file != null &&
          file.existsSync()) {
        final fileKey = _contentFiles[content]!;
        return _validated.contains(fileKey)
            ? Future.value(file)
            : _validateReusable(file, fileKey, content, cacheKey, url);
      }
    }

    final pending = _pendingLoads[key];
    if (pending != null) {
      return deferIndexWrite
          ? pending
          : pending.then((file) async {
              await flush();
              return file;
            });
    }

    final load = _load(cacheKey: key, url: url).then((file) async {
      if (file != null) {
        _noteContent(cacheKey, url, key);
        if (deferIndexWrite) {
          // A short group of visible thumbnails shares one optional index
          // snapshot and fsync. Pixels only depend on the durable image file.
          _indexFlushTimer ??= Timer(const Duration(milliseconds: 500), () {
            unawaited(flush());
          });
        } else {
          await flush();
        }
      }
      return file;
    });
    _pendingLoads[key] = load;
    unawaited(load.whenComplete(() => _pendingLoads.remove(key)));
    return load;
  }

  Future<File?> _validateReusable(
    File file,
    String fileKey,
    String content,
    String owner,
    String url,
  ) async {
    try {
      await validateAvatarImage(file.path);
      _validated.add(fileKey);
      return file;
    } on Object {
      // An indexed HD alias is acceleration only. Corrupt bytes must be
      // removed under their real file key, not under a smaller caller's URL.
      _validated.remove(fileKey);
      _memoryFiles.remove(fileKey);
      _forgetDisk(fileKey);
      if (_contentFiles[content] == fileKey) {
        _contentFiles.remove(content);
        _contentEdges.remove(content);
        _contentIndexDirty = true;
      }
      try {
        if (await file.exists()) await file.delete();
      } on Object {
        /* Retry normally. */
      }
      await flush();
      return resolve(cacheKey: owner, url: url);
    }
  }

  int _thumbnailEdge(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.host.endsWith('.music.126.net')) return 0;
    final parts = (uri.queryParameters['param'] ?? '').split('y');
    if (parts.length != 2) return 0;
    final width = int.tryParse(parts[0]) ?? 0;
    final height = int.tryParse(parts[1]) ?? 0;
    return width < height ? width : height;
  }

  /// Removes a broken cache entry so a later retry can fetch a clean image.
  Future<void> invalidate({
    required String cacheKey,
    required String url,
    File? displayedFile,
  }) async {
    final name = displayedFile?.uri.pathSegments.lastOrNull;
    // A smaller request may be displaying an indexed larger thumbnail. Drop
    // the actual file key so the same broken alias cannot win the next peek.
    final key =
        name != null &&
            RegExp(r'^[a-f0-9]{64}\.avatar$').hasMatch(name) &&
            displayedFile!.parent.path == _root?.path
        ? name.substring(0, 64)
        : _cacheFileKey(cacheKey: cacheKey, url: url);
    if (key == null) return;
    final inFlight = _invalidating[key];
    if (inFlight != null) return inFlight;
    _memoryFiles.remove(key);
    _validated.remove(key);
    _forgetDisk(key);
    final content = _contentKey(cacheKey, url);
    if (_contentFiles[content] == key) {
      _contentFiles.remove(content);
      _contentEdges.remove(content);
      _contentIndexDirty = true;
    }
    final removal = _removeFile(key);
    _invalidating[key] = removal;
    await removal.whenComplete(() => _invalidating.remove(key));
  }

  Future<void> _removeFile(String key) async {
    try {
      final file = await _cacheFile(key);
      if (await file.exists()) await file.delete();
    } on Object {
      // A cache cleanup failure must never prevent an avatar retry.
    }
  }

  Future<void> clear() async {
    await initialize();
    final removals = <Future<void>>[];
    for (final key in _memoryFiles.keys.toList()) {
      if (_pendingLoads.containsKey(key) || _invalidating.containsKey(key)) {
        continue;
      }
      _memoryFiles.remove(key);
      _validated.remove(key);
      _forgetDisk(key);
      final removal = _removeFile(key);
      _invalidating[key] = removal;
      removals.add(removal.whenComplete(() => _invalidating.remove(key)));
    }
    _contentFiles.removeWhere((owner, key) {
      if (_memoryFiles.containsKey(key)) return false;
      _contentEdges.remove(owner);
      return true;
    });
    _contentIndexDirty = true;
    await Future.wait(removals);
    await flush();
  }

  Future<File?> _load({required String cacheKey, required String url}) async {
    File? temporary;
    try {
      final target = await _cacheFile(cacheKey);
      if (await target.exists()) {
        if (await target.length() > 0) {
          try {
            await validateAvatarImage(target.path);
            _memoryFiles[cacheKey] = target;
            _validated.add(cacheKey);
            LocalMusicDiagnostics.record(
              'artwork.disk_hit',
              LocalMusicDiagnostics.artwork(url),
            );
            return target;
          } on AvatarValidationException {
            // Older caches only checked nonzero length. A cached HTML/error
            // response must be replaced, rather than passed back forever.
          }
        }
        await target.delete();
        _forgetDisk(cacheKey);
        _validated.remove(cacheKey);
        _memoryFiles.remove(cacheKey);
      }

      final uri = Uri.tryParse(url.trim());
      if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
        return null;
      }
      final response = await fetchPublicArtwork(
        _client,
        uri,
        headers: artworkRequestHeaders(url),
        timeout: _requestTimeout,
        neteaseFallback: isWindowsDesktop,
      );
      LocalMusicDiagnostics.record('artwork.http', {
        ...LocalMusicDiagnostics.artwork(url),
        'status': response.statusCode,
        'bytes': response.bodyBytes.length,
      });
      if (response.statusCode < 200 ||
          response.statusCode >= 300 ||
          response.bodyBytes.isEmpty ||
          response.bodyBytes.length > maxAvatarBytes ||
          response.bodyBytes.length > maxBytes) {
        return null;
      }

      temporary = File(
        '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
      );
      await temporary.writeAsBytes(response.bodyBytes, flush: true);
      await validateAvatarImage(temporary.path);
      await temporary.rename(target.path);
      temporary = null;
      _memoryFiles[cacheKey] = target;
      _validated.add(cacheKey);
      _rememberDisk(cacheKey, response.bodyBytes.length, DateTime.now());
      if (_diskBytes > maxBytes || _disk.length > maxFiles) {
        final maintenance = _maintenance.then((_) => _prune());
        _maintenance = maintenance.then<void>((_) {}, onError: (Object _) {});
        await maintenance;
      }
      return target;
    } on Object catch (error) {
      LocalMusicDiagnostics.record('artwork.cache_failed', {
        ...LocalMusicDiagnostics.artwork(url),
        'type': error.runtimeType.toString(),
      });
      return null;
    } finally {
      if (temporary != null) {
        try {
          if (await temporary.exists()) await temporary.delete();
        } on Object {
          // A failed temporary-cache cleanup is harmless and remains private.
        }
      }
    }
  }

  Future<File> _cacheFile(String key) async {
    await initialize();
    final root = _root;
    if (root == null) {
      throw const FileSystemException('Image cache unavailable');
    }
    return File('${root.path}${Platform.pathSeparator}$key.avatar');
  }

  String? _cacheFileKey({required String cacheKey, required String url}) {
    final owner = cacheKey.trim();
    final stableUrl = _stableUrl(url);
    if (owner.isEmpty || stableUrl == null) return null;
    return sha256.convert(utf8.encode('$owner\n$stableUrl')).toString();
  }

  String? _stableUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    // Preserve semantic identity and thumbnail size. Only known expiring
    // signatures are disposable; ?id=... and ?version=... remain distinct.
    final parameters = <String, String>{
      for (final entry in uri.queryParameters.entries)
        if (!{
              'token',
              'sign',
              'signature',
              'expires',
              'expire',
              'auth_key',
            }.contains(entry.key.toLowerCase()) &&
            !entry.key.toLowerCase().startsWith('x-amz-'))
          entry.key: entry.value,
    };
    final keys = parameters.keys.toList()..sort();
    return uri
        .replace(
          query: keys.isEmpty
              ? ''
              : Uri(
                  queryParameters: {
                    for (final key in keys) key: parameters[key]!,
                  },
                ).query,
          fragment: '',
        )
        .toString();
  }
}

final persistentNetworkImageCache = PersistentNetworkImageCache();
