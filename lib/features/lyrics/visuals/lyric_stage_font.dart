import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/persistence/app_preferences.dart';

/// Mineradio's font stacks with explicit bundled faces wherever available.
enum LyricStageFont {
  sans('sans', '默认粗体', 'StageInter', 'Inter · Noto Sans SC'),
  hei('hei', '黑体', 'StageSansSC', 'Noto Sans SC'),
  song('song', '宋体', 'StageSerif', 'Noto Serif SC'),
  boldSong(
    'bold-song',
    '粗宋',
    'Source Han Serif SC Heavy',
    '思源宋体 / Noto Serif SC',
    usesSerif: true,
  ),
  stoneSong(
    'stone-song',
    '石印宋',
    'FZYaSongS-B-GB',
    '方正雅宋 / Noto Serif SC Black',
    usesSerif: true,
  ),
  kaiSong('kai-song', '楷宋', 'Kaiti SC', '楷体 / 霞鹜文楷', usesSerif: true),
  serif(
    'serif-en',
    'Serif',
    'Georgia',
    'Georgia / Libre Baskerville',
    usesSerif: true,
  ),
  gothic(
    'gothic',
    'Gothic',
    'StageBlackletter',
    'UnifrakturCook · Noto Serif SC',
    usesSerif: true,
  ),
  editorial(
    'editorial',
    'Editorial',
    'Didot',
    'Didot / Bodoni Moda',
    usesSerif: true,
  ),
  humanist('humanist', 'Humanist', 'Avenir Next', 'Avenir Next / Inter'),
  round('round', '圆体', 'HarmonyOS Sans SC', 'HarmonyOS Sans SC / Nunito'),
  mono('mono', '等宽', 'StageMono', 'JetBrains Mono · Noto Sans SC'),
  display('display', '标题', 'Alibaba PuHuiTi', '阿里巴巴普惠体 / Noto Sans SC');

  const LyricStageFont(
    this.id,
    this.label,
    this.family,
    this.summary, {
    this.usesSerif = false,
  });
  final String id, label, family, summary;
  final bool usesSerif;

  TextStyle style(
    double size, {
    Color? color,
    double weight = 900,
    double letterSpacing = 0,
    double lineHeight = 1,
  }) {
    final w = this == stoneSong ? 900.0 : weight;
    return TextStyle(
      fontFamily: family,
      fontFamilyFallback: [
        ...switch (this) {
          boldSong => const ['Source Han Serif SC'],
          stoneSong => const ['FZCuSong-B09S', 'Source Han Serif SC Heavy'],
          kaiSong => const ['STKaiti', 'KaiTi', 'StageKai'],
          serif => const ['Times New Roman', 'StageBaskerville'],
          editorial => const [
            'Bodoni 72',
            'StageBodoni',
            'StageBaskerville',
            'Georgia',
          ],
          humanist => const ['Segoe UI', 'StageInter'],
          round => const ['Microsoft YaHei UI', 'PingFang SC', 'StageRound'],
          _ => const <String>[],
        },
        if (usesSerif) 'StageSerif',
        'StageSansSC',
        'Noto Sans CJK SC',
        'sans-serif',
      ],
      fontWeight: FontWeight.values[((w - 100) / 100).round().clamp(0, 8)],
      fontVariations: [FontVariation('wght', w)],
      fontSize: size,
      color: color,
      letterSpacing: letterSpacing * size,
      height: lineHeight,
    );
  }
}

final lyricStageFontProvider =
    NotifierProvider<LyricStageFontController, LyricStageFont>(
      LyricStageFontController.new,
    );

class LyricStageFontController extends Notifier<LyricStageFont> {
  static const preferenceKey = 'lyric_stage_font';
  Future<void> _writes = Future<void>.value();

  @override
  LyricStageFont build() {
    final id = ref.watch(sharedPreferencesProvider).get(preferenceKey);
    return LyricStageFont.values.firstWhere(
      (font) => font.id == id,
      orElse: () => LyricStageFont.sans,
    );
  }

  Future<void> select(LyricStageFont font) {
    final settings = ref.read(sharedPreferencesProvider);
    // Write before updating the preview. This keeps the selected state accurate
    // on storage failure and preserves the order of quick consecutive changes.
    final operation = _writes.then((_) async {
      if (!ref.mounted || state == font) return;
      if (!await settings.setString(preferenceKey, font.id)) {
        throw StateError('全屏歌词字体未保存');
      }
      if (ref.mounted) state = font;
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}
