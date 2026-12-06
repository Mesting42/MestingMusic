import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/local_music.dart';
import 'local_music_repository.dart';

const _audioExtensions = [
  'mp3',
  'flac',
  'm4a',
  'aac',
  'wav',
  'ogg',
  'opus',
  'wma',
  'aif',
  'aiff',
];
const _fileType = XTypeGroup(label: '音频文件', extensions: _audioExtensions);
const _libraryLimit = 10000;

String _fileId(String filePath) =>
    'local_${sha256.convert(utf8.encode(path.normalize(filePath).toLowerCase()))}';

/// The desktop index stores only paths explicitly imported or found in Music.
/// Tag parsing and directory traversal run outside the Flutter UI isolate.
class WindowsLocalMusicRepository implements LocalMusicRepository {
  WindowsLocalMusicRepository(this._preferences);

  static const _preferenceKey = 'windows_local_music_sources_v1';
  final SharedPreferences _preferences;
  LocalMusicLibrary _snapshot = const LocalMusicLibrary();
  final _coverRequests = <String, Future<String>>{};

  _LibrarySources _readSources() {
    final value = _preferences.getString(_preferenceKey);
    if (value == null) return _LibrarySources();
    try {
      final json = jsonDecode(value);
      if (json is Map<String, dynamic>) {
        return _LibrarySources(
          files: _strings(json['files']),
          directories: _strings(json['directories']),
          excluded: _strings(json['excluded']),
        );
      }
    } on FormatException {
      // A damaged index can be rebuilt by importing the same directories.
    }
    return _LibrarySources();
  }

  List<String> _strings(Object? raw) =>
      raw is List ? raw.whereType<String>().toList() : [];

  Future<LocalMusicLibrary> _readLibrary(
    _LibrarySources sources, {
    bool save = false,
  }) async {
    // Leave the preference plugin and repository on the UI isolate.
    final library = await Isolate.run(() => _scanLibrary(sources));
    if (save &&
        !await _preferences.setString(
          _preferenceKey,
          jsonEncode({
            'files': sources.files,
            'directories': sources.directories,
            'excluded': sources.excluded,
          }),
        )) {
      throw const LocalMusicException('无法保存本地音乐索引，请重试');
    }
    return _snapshot = library;
  }

  @override
  Future<LocalMusicLibrary> load() => _readLibrary(_readSources());

  @override
  Future<LocalMusicLibrary> scan() async {
    final profile = Platform.environment['USERPROFILE'];
    if (profile == null || profile.isEmpty) return importDirectory();
    final music = Directory(path.join(profile, 'Music'));
    if (!await music.exists()) return importDirectory();
    return _addDirectory(music.path);
  }

  @override
  Future<LocalMusicLibrary> importDirectory() async {
    final directory = await getDirectoryPath(confirmButtonText: '导入文件夹');
    return directory == null ? _snapshot : _addDirectory(directory);
  }

  Future<LocalMusicLibrary> _addDirectory(String directory) {
    final current = _readSources();
    if (!current.directories.any((value) => path.equals(value, directory))) {
      current.directories.add(directory);
    }
    return _readLibrary(current, save: true);
  }

  @override
  Future<LocalMusicLibrary> importFiles() async {
    final selected = await openFiles(
      acceptedTypeGroups: const [_fileType],
      confirmButtonText: '导入',
    );
    if (selected.isEmpty) return _snapshot;
    final current = _readSources();
    for (final file in selected) {
      final location = File(file.path).absolute.path;
      if (!current.files.any((value) => path.equals(value, location))) {
        current.files.add(location);
      }
      current.excluded.remove(_fileId(location));
    }
    return _readLibrary(current, save: true);
  }

  @override
  Future<LocalMusicLibrary> refresh() => load();

  @override
  Future<LocalMusicLibrary> remove(String id) {
    final current = _readSources();
    current.files.removeWhere((value) => _fileId(value) == id);
    if (!current.excluded.contains(id)) current.excluded.add(id);
    return _readLibrary(current, save: true);
  }

  @override
  Future<LocalMusicEntry> prepare(LocalMusicEntry entry) async {
    final uri = Uri.parse(entry.uri);
    if (uri.scheme != 'file' || !await File.fromUri(uri).exists()) {
      throw const LocalMusicException('这个文件已不可用，请重新导入', code: 'unavailable');
    }
    // Artwork is optional and must not keep the playback spinner open.
    final cover = await artwork(entry.id).timeout(
      const Duration(milliseconds: 600),
      onTimeout: () => entry.artwork,
    );
    return entry.withAvailability(true, artworkUri: cover);
  }

  @override
  Future<String> artwork(String id) => _coverRequests.putIfAbsent(
    id,
    () => _loadArtwork(id).whenComplete(() => _coverRequests.remove(id)),
  );

  Future<String> _loadArtwork(String id) async {
    final entry = _snapshot.entries
        .where((entry) => entry.id == id)
        .firstOrNull;
    if (entry == null || !entry.available) return '';
    final audioPath = Uri.parse(entry.uri).toFilePath();
    try {
      final modified = await File(audioPath).lastModified();
      final temp = await getTemporaryDirectory();
      final cache = Directory(path.join(temp.path, 'mest-local-covers'));
      final stamp = modified.millisecondsSinceEpoch;
      final cached = File(path.join(cache.path, '$id-$stamp.image'));
      if (await cached.exists()) return cached.uri.toString();

      final bytes = await Isolate.run(() => _readEmbeddedCover(audioPath));
      if (bytes == null) return _sidecarArtwork(audioPath);
      await cache.create(recursive: true);
      // Publish only a complete image to avoid a decoder reading partial bytes.
      final staging = await cache.createTemp('cover-');
      final stagedFile = File(path.join(staging.path, 'image'));
      try {
        await stagedFile.writeAsBytes(bytes);
        await stagedFile.rename(cached.path);
      } finally {
        if (await stagedFile.exists()) await stagedFile.delete();
        await staging.delete();
      }
      return cached.uri.toString();
    } on Exception {
      // A cover is optional even when the song itself is playable.
      return '';
    }
  }

  Future<String> _sidecarArtwork(String audioPath) async {
    // Prefer a track-specific sidecar, then the standard album cover names.
    final folder = path.dirname(audioPath);
    for (final basename in [
      path.basenameWithoutExtension(audioPath),
      'cover',
      'folder',
    ]) {
      for (final extension in ['jpg', 'jpeg', 'png', 'webp']) {
        final file = File(path.join(folder, '$basename.$extension'));
        final stat = await file.stat();
        if (stat.type == FileSystemEntityType.file &&
            stat.size > 0 &&
            stat.size <= 8 * 1024 * 1024) {
          return file.uri.toString();
        }
      }
    }
    return '';
  }

  @override
  Future<void> openSettings() async {
    await Process.start('explorer.exe', ['ms-settings:privacy-musiclibrary']);
  }
}

class _LibrarySources {
  _LibrarySources({
    List<String>? files,
    List<String>? directories,
    List<String>? excluded,
  }) : files = files ?? [],
       directories = directories ?? [],
       excluded = excluded ?? [];

  final List<String> files;
  final List<String> directories;
  final List<String> excluded;
}

Uint8List? _readEmbeddedCover(String source) {
  try {
    final pictures = readMetadata(File(source), getImage: true).pictures;
    final cover =
        pictures
            .where((item) => item.pictureType == PictureType.coverFront)
            .firstOrNull ??
        pictures.firstOrNull;
    if (cover == null ||
        cover.bytes.isEmpty ||
        cover.bytes.length > 8 * 1024 * 1024) {
      return null;
    }
    return cover.bytes;
  } on Object {
    return null;
  }
}

LocalMusicLibrary _scanLibrary(_LibrarySources sources) {
  final exclusions = sources.excluded.toSet();
  final rows = <String, Map<String, Object?>>{};
  void read(File file) {
    if (rows.length >= _libraryLimit) return;
    final location = path.normalize(file.absolute.path);
    final extension = path.extension(location).toLowerCase();
    if (extension.length < 2 ||
        !_audioExtensions.contains(extension.substring(1))) {
      return;
    }

    final id = _fileId(location);
    if (rows.containsKey(id) || exclusions.contains(id)) return;
    final folder = path.dirname(location);
    final available = file.existsSync();
    AudioMetadata? metadata;
    if (available) {
      try {
        metadata = readMetadata(file, getImage: false);
      } on Object {
        // Untagged or unsupported files still appear with their filename.
      }
    }
    rows[id] = {
      'id': id,
      'uri': file.absolute.uri.toString(),
      'title': metadata?.title ?? path.basenameWithoutExtension(location),
      'artist': metadata?.artist ?? '',
      'album': metadata?.album ?? '',
      'durationMs': metadata?.duration?.inMilliseconds ?? 0,
      'folderId': folder.toLowerCase(),
      'folderName': path.basename(folder),
      'folderPath': folder,
      'available': available,
      'origin': 'file',
    };
  }

  for (final file in sources.files.take(_libraryLimit)) {
    read(File(file));
  }

  // Do not traverse links or junctions. An unreadable subdirectory cannot
  // discard songs already indexed elsewhere.
  final pending = sources.directories.map(Directory.new).toList();
  while (pending.isNotEmpty && rows.length < _libraryLimit) {
    try {
      for (final entity in pending.removeLast().listSync(followLinks: false)) {
        if (entity is Directory) pending.add(entity);
        if (entity is File) read(entity);
        if (rows.length >= _libraryLimit) break;
      }
    } on FileSystemException {
      continue;
    }
  }

  return LocalMusicLibrary.fromMap({
    'entries': rows.values.toList(growable: false),
    'permissionGranted': true,
  });
}
