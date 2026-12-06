import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/persistence/app_preferences.dart';

/// Stable identifiers allow renaming a preset without resetting selections.
enum LyricVisual {
  emily('emily', 'Emily 专辑封面'),
  tunnel('tunnel', '滚筒'),
  planet('planet', '星球'),
  none('void', '虚空'),
  vinyl('vinyl', '唱片'),
  galaxy('galaxy', '星河'),
  requiem('requiem', '安魂'),
  topography('sonic-topography', '音域回响 · 地形'),
  spectrum('sonic-wallpaper', '音域回响 · 壁纸'),
  eclipse('eclipse', '月蚀圣环'),
  rain('rain', '雨幕霓虹'),
  butterflies('butterflies', '折光蝶群'),
  bloom('bloom', '深海绽放'),
  blueWhale('blue-whale', '蓝白粒子鲸'),
  iridescentPhoenix('iridescent-phoenix', '五彩琉璃神凤');

  const LyricVisual(this.id, this.label);
  final String id, label;

  bool get hasDesktopPreview => this == topography || this == spectrum;

  bool get usesArtwork =>
      this == emily || this == vinyl || this == tunnel || this == planet;
}

/// Default scene frame captured from the bundled desktop renderer.
String desktopLyricPresetFrame(LyricVisual scene) =>
    'assets/lyric_stage/previews/${scene.id}.webp';

final lyricVisualProvider =
    NotifierProvider<LyricVisualController, LyricVisual>(
      LyricVisualController.new,
    );

class LyricVisualController extends Notifier<LyricVisual> {
  static const preferenceKey = 'lyric_visual_fullscreen';
  Future<void> _writes = Future<void>.value();

  @override
  LyricVisual build() {
    final stored = ref.watch(sharedPreferencesProvider).get(preferenceKey);
    return LyricVisual.values.firstWhere(
      (visual) => visual.id == stored,
      orElse: () => LyricVisual.emily,
    );
  }

  Future<void> select(LyricVisual visual) {
    final preferences = ref.read(sharedPreferencesProvider);
    // Serialize each surface's selections. Update the visible preset only after
    // the preference store accepts it, so a failed write can be retried.
    final operation = _writes.then((_) async {
      if (!ref.mounted || visual == state) return;
      if (!await preferences.setString(preferenceKey, visual.id)) {
        throw StateError('歌词特效未保存');
      }
      if (ref.mounted) state = visual;
    });
    _writes = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}
