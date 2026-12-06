import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/persistence/app_preferences.dart';
import 'domain/lrc_parser.dart';
import 'domain/lyrics_document.dart';
import 'visuals/lyric_visual_preferences.dart';

const _fontKey = 'windows.lyric_stage.font';

/// The stage serves the selected file through its own local origin. Keep the
/// file in place, so importing a long video never duplicates it on disk.
class DesktopLyricBackdrop {
  const DesktopLyricBackdrop._(this.path, this.contentType);

  static const _types = {
    'bmp': 'image/bmp',
    'gif': 'image/gif',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'webp': 'image/webp',
    'mp4': 'video/mp4',
    'webm': 'video/webm',
  };

  final String path, contentType;
  bool get isVideo => contentType.startsWith('video/');

  static DesktopLyricBackdrop? fromPath(String? filename) {
    if (filename == null || !p.isAbsolute(filename)) return null;
    final type =
        _types[p.extension(filename).toLowerCase().replaceFirst('.', '')];
    return type == null ? null : DesktopLyricBackdrop._(filename, type);
  }
}

final desktopLyricBackdropProvider =
    NotifierProvider.family<
      DesktopLyricBackdropController,
      DesktopLyricBackdrop?,
      LyricVisual
    >(DesktopLyricBackdropController.new);

class DesktopLyricBackdropController extends Notifier<DesktopLyricBackdrop?> {
  DesktopLyricBackdropController(this.scene);
  final LyricVisual scene;
  String get _key => 'windows.lyric_stage.backdrop.${scene.id}';

  @override
  DesktopLyricBackdrop? build() => DesktopLyricBackdrop.fromPath(
    ref.watch(sharedPreferencesProvider).getString(_key),
  );

  Future<void> chooseFile() async {
    final file = await openFile(
      acceptedTypeGroups: [
        XTypeGroup(
          label: '舞台图片或视频',
          extensions: DesktopLyricBackdrop._types.keys.toList(),
        ),
      ],
    );
    if (file == null || !ref.mounted) return;
    final backdrop = DesktopLyricBackdrop.fromPath(file.path);
    if (backdrop == null || await file.length() == 0) {
      throw const FormatException('请选择有效的图片或视频');
    }
    if (!ref.mounted) return;
    if (!await ref
        .read(sharedPreferencesProvider)
        .setString(_key, backdrop.path)) {
      throw StateError('舞台背景未能保存');
    }
    if (ref.mounted) state = backdrop;
  }

  Future<void> useDefault() async {
    if (!await ref.read(sharedPreferencesProvider).remove(_key)) {
      throw StateError('舞台背景未能保存');
    }
    if (ref.mounted) state = null;
  }
}

/// The original document still belongs to the existing lyrics repository.
/// This preference only selects an optional local replacement for one track.
final desktopCustomLyricsProvider =
    NotifierProvider.family<DesktopCustomLyrics, LyricsDocument?, String>(
      DesktopCustomLyrics.new,
    );

class DesktopCustomLyrics extends Notifier<LyricsDocument?> {
  DesktopCustomLyrics(this.track);
  final String track;
  String get _key => 'windows.lyric_stage.custom.$track';

  @override
  LyricsDocument? build() {
    final source = ref.watch(sharedPreferencesProvider).getString(_key);
    return source == null ? null : const LrcParser().parse(source);
  }

  Future<void> chooseFile() async {
    final selected = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '歌词文件', extensions: ['lrc', 'txt', 'yrc']),
      ],
    );
    if (selected == null || !ref.mounted) return;
    if (await selected.length() > 512 * 1024) {
      throw const FormatException('歌词文件超过 512 KB');
    }
    final source = utf8
        .decode(await selected.readAsBytes())
        .replaceFirst('\ufeff', '');
    final document = const LrcParser().parse(source);
    if (document.lines.isEmpty) throw const FormatException('文件没有可读取的歌词');
    if (!ref.mounted) return;
    if (!await ref.read(sharedPreferencesProvider).setString(_key, source)) {
      throw StateError('自定义歌词未能保存');
    }
    if (ref.mounted) state = document;
  }

  Future<void> useOriginal() async {
    if (!await ref.read(sharedPreferencesProvider).remove(_key)) {
      throw StateError('歌词来源未能保存');
    }
    if (ref.mounted) state = null;
  }
}

final desktopStageFontProvider =
    AsyncNotifierProvider<DesktopStageFont, String?>(DesktopStageFont.new);

class DesktopStageFont extends AsyncNotifier<String?> {
  static int _fontSequence = 0;

  @override
  Future<String?> build() async {
    final filename = ref.watch(sharedPreferencesProvider).getString(_fontKey);
    if (filename == null || p.basename(filename) != filename) return null;
    final folder = await getApplicationSupportDirectory();
    final file = File(p.join(folder.path, filename));
    if (!await file.exists()) return null;
    try {
      return await _register(await file.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  Future<String> _register(Uint8List bytes) async {
    final name = 'MestingDesktopLyrics${++_fontSequence}';
    await (FontLoader(
      name,
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    return name;
  }

  Future<void> chooseFile() async {
    final selected = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: '字体文件', extensions: ['ttf', 'otf']),
      ],
    );
    if (selected == null || !ref.mounted) return;
    if (await selected.length() > 32 * 1024 * 1024) {
      throw const FormatException('字体文件超过 32 MB');
    }
    final bytes = await selected.readAsBytes();
    final font = await _register(bytes);
    final support = await getApplicationSupportDirectory();
    final filename =
        'desktop-lyrics-${DateTime.now().microsecondsSinceEpoch}.font';
    if (!ref.mounted) return;
    final prefs = ref.read(sharedPreferencesProvider);
    final previous = prefs.getString(_fontKey);
    final file = File(p.join(support.path, filename));
    await file.writeAsBytes(bytes, flush: true);
    if (!await prefs.setString(_fontKey, filename)) {
      await file.delete();
      throw StateError('歌词字体未能保存');
    }
    if (ref.mounted) state = AsyncData(font);
    await _removeImportedFont(support, previous);
  }

  Future<void> useDefault() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final previous = prefs.getString(_fontKey);
    if (!await prefs.remove(_fontKey)) throw StateError('歌词字体未能保存');
    if (ref.mounted) state = const AsyncData(null);
    await _removeImportedFont(await getApplicationSupportDirectory(), previous);
  }

  Future<void> _removeImportedFont(Directory support, String? filename) async {
    if (filename == null ||
        !RegExp(r'^desktop-lyrics-\d+\.font$').hasMatch(filename)) {
      return;
    }
    try {
      await File(p.join(support.path, filename)).delete();
    } on FileSystemException {
      // Windows can still be releasing an old face. The new font is committed.
    }
  }
}
