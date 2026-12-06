import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/platform/windows_desktop.dart';
import 'package:flutter/services.dart';
import '../../shared/models/track.dart';

part 'windows_audio_download_storage.dart';

/// The queue owns metadata; this adapter owns persisted Android directory
/// grants, export and navigation. Downloading never imports local music.
class AudioDownloadStorage {
  const AudioDownloadStorage();
  static final _windows = _WindowsAudioDownloadStorage();
  static const channel = MethodChannel('com.mesting.music/audio_download');
  Future<String?> directory({bool choose = false}) => isWindowsDesktop
      ? _windows.directory(choose: choose)
      : channel.invokeMethod<String>(choose ? 'chooseDirectory' : 'directory');
  Future<String?> ensureDirectory() async =>
      await directory() ?? await directory(choose: true);
  Future<String> publish(
    File file,
    Track track,
    String extension,
    String mime,
  ) async {
    if (isWindowsDesktop) return _windows.publish(file, track, extension);
    final uri = await channel.invokeMethod<String>('publish', {
      'path': file.path,
      'name': '${track.title} - ${track.artist}.$extension',
      'mime': mime,
    });
    if (uri == null || uri.isEmpty) throw const FileSystemException('歌曲未保存');
    return uri;
  }

  Future<bool> readable(String uri) async => isWindowsDesktop
      ? _windows.readable(uri)
      : await channel.invokeMethod<bool>('readable', {'uri': uri}) ?? false;

  Future<({int total, int available})> deviceStorage() async {
    if (isWindowsDesktop) return _windows.deviceStorage();
    final values = await channel.invokeMapMethod<String, int>('deviceStorage');
    return (total: values?['total'] ?? 0, available: values?['available'] ?? 0);
  }

  Future<Map<String, int>> downloadSizes(List<String> uris) async =>
      isWindowsDesktop
      ? _windows.downloadSizes(uris)
      : await channel.invokeMapMethod<String, int>('downloadSizes', {
              'uris': uris,
            }) ??
            const {};

  /// The caller confirms removal before deleting this exact exported URI.
  Future<void> delete(String uri) => isWindowsDesktop
      ? _windows.delete(uri)
      : channel.invokeMethod<void>('delete', {'uri': uri});
  Future<void> openDirectory({String? uri}) async {
    if (isWindowsDesktop) return _windows.openDirectory(uri);
    try {
      await channel.invokeMethod<void>('openDirectory', {'uri': uri});
    } on PlatformException catch (error) {
      // These are device file operations, independent of the music network.
      throw DownloadStorageException(error.message ?? '无法打开保存位置，请检查文件夹授权');
    }
  }

  Future<void> export(String uri, Track track) => isWindowsDesktop
      ? _windows.export(uri, track)
      : channel.invokeMethod<void>('export', {
          'uri': uri,
          'name': '${track.title} - ${track.artist}',
        });
}

class DownloadStorageException implements Exception {
  const DownloadStorageException(this.message);
  final String message;
}
