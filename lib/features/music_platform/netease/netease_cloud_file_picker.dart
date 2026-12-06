import 'dart:io';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as path;

import '../../../core/platform/windows_desktop.dart';
import '../data/music_platform_api.dart';

const neteaseCloudFileLimit = 512 * 1024 * 1024;
const _extensions = ['mp3', 'flac', 'm4a', 'aac', 'wav', 'ogg', 'opus'];

Future<Map<Object?, Object?>?> pickNeteaseCloudFile() async {
  if (!isWindowsDesktop) {
    return const MethodChannel(
      'com.mesting.music/netease_cloud_file',
    ).invokeMapMethod<Object?, Object?>('pick');
  }
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: '音频文件', extensions: _extensions),
    ],
  );
  if (file == null) return null;
  return compute(prepareNeteaseCloudFile, file.path);
}

/// Hash and read tags from an owned copy so the bytes confirmed by the user
/// are the ones sent, even if another program changes the original later.
Future<Map<Object?, Object?>> prepareNeteaseCloudFile(String source) async {
  final name = path.basename(source);
  final extension = path.extension(name).toLowerCase();
  final input = File(source);
  final length = await input.length();
  if (extension.isEmpty ||
      !_extensions.contains(extension.substring(1)) ||
      length <= 0 ||
      length > neteaseCloudFileLimit) {
    throw const MusicPlatformException('文件格式不支持、内容为空或超过 512 MB');
  }
  final workspace = await Directory.systemTemp.createTemp('mesting-cloud-');
  final copy = File(path.join(workspace.path, 'upload$extension'));
  final selection = <Object?, Object?>{
    'path': copy.path,
    'name': name,
    'length': length,
    'workspace': workspace.path,
  };
  try {
    await input.openRead(0, length + 1).pipe(copy.openWrite());
    if (await copy.length() != length) {
      throw const MusicPlatformException('上传文件已变化，请重新选择');
    }
    selection['md5'] = (await md5.bind(copy.openRead()).first).toString();
    selection['title'] = path.basenameWithoutExtension(name);
    // Raw AAC and files without tags can still upload with the default labels.
    try {
      final tags = readMetadata(copy, getImage: false);
      if (tags.title?.trim().isNotEmpty == true) {
        selection['title'] = tags.title;
      }
      if (tags.artist?.trim().isNotEmpty == true) {
        selection['artist'] = tags.artist;
      }
      if (tags.album?.trim().isNotEmpty == true) {
        selection['album'] = tags.album;
      }
      if ((tags.bitrate ?? 0) > 0) selection['bitrate'] = tags.bitrate;
    } on Exception {
      // Metadata is optional. File length and digest have already been checked.
    }
    return selection;
  } catch (_) {
    await discardNeteaseCloudFile(selection);
    rethrow;
  }
}

/// Both pickers return a private temporary copy. Windows also owns its empty
/// per-upload directory, which is removed without recursive deletion.
Future<void> discardNeteaseCloudFile(Map<Object?, Object?> selection) async {
  final location = selection['path'];
  if (location is! String || location.isEmpty) return;
  final file = File(location);
  try {
    if (await file.exists()) await file.delete();
    final workspace = selection['workspace'];
    if (workspace is String && file.parent.path == workspace) {
      await Directory(workspace).delete();
    }
  } on FileSystemException {
    // Cleanup errors must not mask an acknowledged cloud write.
  }
}
