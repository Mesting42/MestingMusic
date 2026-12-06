import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

/// A lyric belongs to the exact downloaded audio document. The app-owned
/// companion file survives cache cleaning and works without a network request.
class DownloadedLyricsStore {
  const DownloadedLyricsStore();
  static const scheme = 'mesting-downloaded-lyrics';
  static const directoryName = 'mesting_downloaded_lyrics_v1';
  static const _limit = 512 * 1024;

  static String locator(String audio, String fallback) => Uri(
    scheme: scheme,
    host: 'document',
    queryParameters: {'audio': audio, 'fallback': fallback},
  ).toString();

  Future<File> _file(String audio) async {
    final root = await getApplicationSupportDirectory();
    final key = sha256.convert(utf8.encode(audio));
    return File('${root.path}/$directoryName/$key.lrc');
  }

  Future<String?> read(String audio) async {
    try {
      final file = await _file(audio);
      if (!await file.exists() || await file.length() > _limit) return null;
      final text = await file.readAsString();
      return text.trim().isEmpty ? null : text;
    } on Object {
      return null;
    }
  }

  Future<void> write(String audio, String text, bool Function() current) async {
    final bytes = utf8.encode(text);
    if (text.trim().isEmpty || bytes.length > _limit || !current()) return;
    final target = await _file(audio);
    await target.parent.create(recursive: true);
    final staging = File(
      '${target.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    try {
      await staging.writeAsBytes(bytes, flush: true);
      if (current()) {
        await staging.rename(target.path);
        if (!current()) await remove(audio);
      }
    } finally {
      if (await staging.exists()) await staging.delete();
    }
  }

  Future<void> remove(String audio) async {
    if (audio.isEmpty) return;
    try {
      final file = await _file(audio);
      if (await file.exists()) await file.delete();
    } on Object {
      // Removal of playable audio does not depend on its optional lyrics.
    }
  }
}
