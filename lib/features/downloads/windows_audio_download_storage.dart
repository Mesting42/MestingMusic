part of 'audio_download_storage.dart';

typedef _DiskSpaceNative =
    Int32 Function(
      Pointer<Utf16>,
      Pointer<Uint64>,
      Pointer<Uint64>,
      Pointer<Uint64>,
    );
typedef _DiskSpaceDart =
    int Function(
      Pointer<Utf16>,
      Pointer<Uint64>,
      Pointer<Uint64>,
      Pointer<Uint64>,
    );

/// Persists the directory chosen in the Windows picker and tracks exactly
/// which files were published by this app. Removal never follows other URIs.
class _WindowsAudioDownloadStorage {
  static const _directoryKey = 'windows_music_download_directory_v1';
  static const _ownedKey = 'windows_music_download_files_v1';
  Future<void> _pending = Future.value();

  Future<T> _serialize<T>(Future<T> Function() command) {
    final task = _pending.then((_) => command());
    _pending = task.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return task;
  }

  Future<String?> directory({required bool choose}) async {
    final preferences = await SharedPreferences.getInstance();
    if (choose) {
      final selected = await getDirectoryPath(confirmButtonText: '保存到此文件夹');
      if (selected == null) return null;
      if (!await preferences.setString(_directoryKey, selected)) {
        throw const DownloadStorageException('无法保存下载文件夹设置');
      }
    }
    final saved = preferences.getString(_directoryKey);
    return saved != null && await Directory(saved).exists() ? saved : null;
  }

  Future<String> publish(File source, Track track, String extension) =>
      _serialize(() async {
        final folder = await directory(choose: false);
        if (folder == null) {
          throw const DownloadStorageException('保存位置已不可用，请重新选择文件夹');
        }
        final title = _safeName('${track.title} - ${track.artist}');
        final suffix = extension.toLowerCase();
        if (!RegExp(r'^[a-z0-9]{1,8}$').hasMatch(suffix)) {
          throw const DownloadStorageException('歌曲文件类型无效');
        }
        final destination = await _reserveName(folder, title, suffix);
        final preferences = await SharedPreferences.getInstance();
        final uri = destination.uri.toString();
        try {
          await source.copy(destination.path);
          final owned = preferences.getStringList(_ownedKey) ?? [];
          if (!await preferences.setStringList(_ownedKey, [...owned, uri])) {
            throw const DownloadStorageException('无法更新下载记录');
          }
          return uri;
        } on Object {
          // Only this call owns the reservation, even if the filename existed
          // before this operation under a different collision suffix.
          if (await destination.exists()) await destination.delete();
          rethrow;
        }
      });

  Future<File> _reserveName(
    String folder,
    String title,
    String extension,
  ) async {
    for (var index = 0; index < 10000; index++) {
      final suffix = index == 0 ? '' : ' (${index + 1})';
      final destination = File(path.join(folder, '$title$suffix.$extension'));
      try {
        return await destination.create(exclusive: true);
      } on PathExistsException {
        continue;
      }
    }
    throw const DownloadStorageException('下载文件夹中同名文件过多');
  }

  File? _file(String uri) {
    final parsed = Uri.tryParse(uri);
    if (parsed?.scheme != 'file') return null;
    try {
      return File.fromUri(parsed!);
    } on ArgumentError {
      return null;
    }
  }

  Future<bool> readable(String uri) async =>
      await _file(uri)?.exists() ?? false;

  Future<Map<String, int>> downloadSizes(List<String> uris) async {
    final sizes = <String, int>{};
    for (final uri in uris) {
      try {
        final length = await _file(uri)?.length();
        if (length != null) sizes[uri] = length;
      } on FileSystemException {
        // A drive may be disconnected while the task list is being read.
      }
    }
    return sizes;
  }

  Future<void> delete(String uri) => _serialize(() async {
    final preferences = await SharedPreferences.getInstance();
    final owned = preferences.getStringList(_ownedKey) ?? [];
    if (!owned.remove(uri)) {
      throw const DownloadStorageException('无法删除未由本应用保存的文件');
    }
    final file = _file(uri);
    if (file != null && await file.exists()) await file.delete();
    if (!await preferences.setStringList(_ownedKey, owned)) {
      throw const DownloadStorageException('无法更新下载记录');
    }
  });

  Future<void> openDirectory(String? uri) async {
    final file = uri == null ? null : _file(uri);
    if (file != null && await file.exists()) {
      await Process.start('explorer.exe', ['/select,${file.path}']);
      return;
    }
    final folder = await directory(choose: false);
    if (folder == null) {
      throw const DownloadStorageException('当前下载位置不可用');
    }
    await Process.start('explorer.exe', [folder]);
  }

  Future<void> export(String uri, Track track) async {
    final source = _file(uri);
    if (source == null || !await source.exists()) {
      throw const DownloadStorageException('下载文件已不存在');
    }
    final extension = path.extension(source.path);
    final target = await getSaveLocation(
      suggestedName:
          '${_safeName('${track.title} - ${track.artist}')}$extension',
    );
    if (target != null && !path.equals(source.path, target.path)) {
      await source.copy(target.path);
    }
  }

  Future<({int total, int available})> deviceStorage() async {
    final location =
        await directory(choose: false) ??
        (await getApplicationSupportDirectory()).path;
    final getFreeSpace = DynamicLibrary.open(
      'kernel32.dll',
    ).lookupFunction<_DiskSpaceNative, _DiskSpaceDart>('GetDiskFreeSpaceExW');
    final drive = location.toNativeUtf16();
    final available = calloc<Uint64>();
    final total = calloc<Uint64>();
    try {
      final succeeded = getFreeSpace(drive, available, total, nullptr) != 0;
      return succeeded
          ? (total: total.value, available: available.value)
          : (total: 0, available: 0);
    } finally {
      calloc.free(drive);
      calloc.free(available);
      calloc.free(total);
    }
  }
}

String _safeName(String text) {
  final cleaned = text
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
      .trim()
      .replaceFirst(RegExp(r'[. ]+$'), '');
  final limited = String.fromCharCodes(cleaned.runes.take(100));
  if (limited.isEmpty) return 'Mesting Music';
  final base = limited.split('.').first.toUpperCase();
  if (RegExp(r'^(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])$').hasMatch(base)) {
    return '_$limited';
  }
  return limited;
}
