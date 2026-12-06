import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/persistence/app_preferences.dart';
import '../../../core/platform/windows_desktop.dart';
import 'lyric_visual_preferences.dart';

enum FxGroup {
  camera('律动与镜头'),
  particles('粒子与光影'),
  palette('舞台与颜色'),
  layout('歌词排版'),
  text('歌词光效与换句'),
  cover('封面粒子'),
  terrain('频谱地形'),
  terrainAudio('地形频段与峰值'),
  terrainFloat('地形浮块'),
  workshop('壁纸频谱');

  const FxGroup(this.label);
  final String label;

  bool appliesTo(LyricVisual scene) => switch (this) {
    cover => scene.usesArtwork,
    terrain || terrainAudio || terrainFloat => scene == LyricVisual.topography,
    workshop => scene == LyricVisual.spectrum,
    camera || particles => scene != LyricVisual.none,
    _ => true,
  };

  bool get local => index >= cover.index;
}

/// The panel and persistence use the same ranges. Renderer consumers use the
/// typed keys instead of interpreting user data or localized display strings.
enum LyricFx {
  intensity(FxGroup.camera, '律动强度', .2, 1.6, 1),
  depth(FxGroup.camera, '画面景深', .2, 1.8, 1),
  cinema(FxGroup.camera, '电影镜头', 0, 1, 1, toggle: true),
  cinemaShake(FxGroup.camera, '镜头起伏', 0, 1.8, .72),
  point(FxGroup.particles, '粒子尺寸', .5, 2.2, 1),
  speed(FxGroup.particles, '粒子速度', .2, 2.5, 1),
  twist(FxGroup.particles, '扭曲', 0, .6, .13),
  saturation(FxGroup.particles, '色彩强度', .5, 2, 1),
  scatter(FxGroup.particles, '散射', 0, .5, 0),
  edge(FxGroup.particles, '粒子描边', 0, 1, 0, toggle: true),
  bloom(FxGroup.particles, '粒子溢光', 0, 1, 1, toggle: true),
  bloomStrength(FxGroup.particles, '溢光强度', 0, 1.6, 1),
  floating(FxGroup.particles, '悬浮粒子', 0, 1, 0, toggle: true),
  starRiver(FxGroup.particles, '背景星河', 0, 1, 0, toggle: true),
  background(FxGroup.palette, '背景颜色', 0, 0xffffff, -1, color: true),
  backgroundOpacity(FxGroup.palette, '背景亮度', 0, 1, 1),
  backgroundFade(FxGroup.palette, '边缘暗角', 0, 1.2, 1),
  albumBackground(FxGroup.palette, '封面背景', 0, 1, 0, toggle: true),
  albumX(FxGroup.palette, '封面背景横向裁切', 0, 100, 50),
  albumY(FxGroup.palette, '封面背景纵向裁切', 0, 100, 50),
  albumZoom(FxGroup.palette, '封面背景缩放', 1, 2.8, 1),
  tint(FxGroup.palette, '粒子主色', 0, 0xffffff, -1, color: true),
  textColor(FxGroup.palette, '歌词颜色', 0, 0xffffff, -1, color: true),
  highlight(FxGroup.palette, '当前句高亮', 0, 0xffffff, -1, color: true),
  glowColor(FxGroup.palette, '歌词光晕颜色', 0, 0xffffff, -1, color: true),
  glowLinked(FxGroup.palette, '光晕跟随当前句颜色', 0, 1, 1, toggle: true),
  scale(FxGroup.layout, '歌词大小', .35, 1.65, 1),
  offsetX(FxGroup.layout, '歌词横向位置', -4, 4, 0),
  offsetY(FxGroup.layout, '歌词纵向位置', -2.4, 2.7, 0),
  offsetZ(FxGroup.layout, '歌词前后位置', -3.2, 3.2, 0),
  tiltX(FxGroup.layout, '歌词俯仰', -84, 84, 0),
  tiltY(FxGroup.layout, '歌词偏航', -84, 84, 0),
  cameraLock(FxGroup.layout, '锁定歌词视角', 0, 1, 0, toggle: true),
  displayMode(
    FxGroup.layout,
    '歌词布局',
    0,
    4,
    3,
    choices: ['单行', '双行', '三行', '电影', '自定行数'],
  ),
  customLines(FxGroup.layout, '自定行数', 1, 10, 5, steps: 9),
  contextOpacity(FxGroup.layout, '上下句不透明度', .25, 1, .66),
  contextSpread(FxGroup.layout, '上下句间距', .6, 2.4, 1),
  letterSpacing(FxGroup.layout, '字距', -.04, .18, 0),
  lineHeight(FxGroup.layout, '行高', .72, 1.8, 1),
  weight(FxGroup.layout, '字重', 500, 900, 900, steps: 8),
  viewportFit(FxGroup.layout, '自动适配画面宽度', 0, 1, 1, toggle: true),
  contextCrisp(FxGroup.layout, '清晰上下句', 0, 1, 1, toggle: true),
  glow(FxGroup.text, '歌词发光', 0, 1, 1, toggle: true),
  glowStrength(FxGroup.text, '歌词光晕强度', 0, .85, .21),
  glowBeat(FxGroup.text, '歌词光晕随音乐律动', 0, 1, 1, toggle: true),
  glowParticles(FxGroup.text, '发光歌词粒子', 0, 1, 0, toggle: true),
  textAdapt(FxGroup.text, '歌词背景对比补偿', 0, 1, .28),
  edgeFade(FxGroup.text, '歌词边缘淡出', 0, 1, .22),
  verticalFloat(FxGroup.text, '歌词轻浮动', 0, 1, 1, toggle: true),
  pauseHold(FxGroup.text, '暂停时保留当前句', 0, 1, 1, toggle: true),
  particleLyrics(FxGroup.text, '换句粒子', 0, 1, 1, toggle: true),
  motionStyle(
    FxGroup.text,
    '换句风格',
    0,
    5,
    2,
    choices: ['玻璃', '平滑', '漂浮', '快速', '闪耀', '故障'],
  ),
  motionSoftness(FxGroup.text, '换句柔和度', .15, 1.2, .62),
  lyricClarity(FxGroup.text, '字形粒子清晰度', .5, 1.5, 1),
  glitchCamera(FxGroup.text, '故障跟随拖动视角', 0, 1, 0, toggle: true),
  glitchIntensity(FxGroup.text, '故障强度', 0, 1.5, .8),
  glitchSlice(FxGroup.text, '故障切片', 0, 1.4, .65),
  glitchChroma(FxGroup.text, '故障色差', 0, 1.6, .6),
  glitchRate(FxGroup.text, '故障频率', .45, 2.2, 1),
  glitchJitter(FxGroup.text, '故障抖动', 0, 1.8, .65),
  coverResolution(FxGroup.cover, '封面粒子清晰度', 48, 192, 140, steps: 144),
  coverAdapt(FxGroup.cover, '封面对比补偿', 0, 1, 1, toggle: true),
  backCover(FxGroup.cover, '侧后方保留封面色彩', 0, 1, 1, toggle: true),
  relief(FxGroup.cover, '封面亮度浮雕', 0, 1, 0),
  groundAmplitude(FxGroup.terrain, '地形起伏', 0, 100, 50),
  groundSpeed(FxGroup.terrain, '地形运动速度', 0, 100, 50),
  groundDensity(FxGroup.terrain, '地形密度', 0, 100, 50),
  groundRange(FxGroup.terrain, '地形覆盖范围', 0, 100, 50),
  groundLower(FxGroup.terrain, '地形纵向位置', 0, 100, 50),
  groundDepth(FxGroup.terrain, '地形纵深', 0, 100, 50),
  groundRotate(FxGroup.terrain, '地形自动旋转', 0, 100, 0),
  groundGlow(FxGroup.terrain, '地形溢光', 0, 100, 50),
  groundBase(FxGroup.terrain, '地形底色', 0, 0xffffff, -1, color: true),
  groundCool(FxGroup.terrain, '地形冷色', 0, 0xffffff, -1, color: true),
  groundWarm(FxGroup.terrain, '地形暖色', 0, 0xffffff, -1, color: true),
  groundAccent(FxGroup.terrain, '地形峰值颜色', 0, 0xffffff, -1, color: true),
  monitor(FxGroup.terrainAudio, '低频峰值侦测', 0, 1, 1, toggle: true),
  autoTrack(FxGroup.terrainAudio, '自动跟踪低频', 0, 1, 1, toggle: true),
  sensitivity(FxGroup.terrainAudio, '检测灵敏度', 0, 100, 50),
  bandStart(FxGroup.terrainAudio, '侦测起始频段', 0, 510, 0, steps: 51),
  bandEnd(FxGroup.terrainAudio, '侦测末尾频段', 2, 512, 128, steps: 51),
  threshold(FxGroup.terrainAudio, '峰值门限', 0, 100, 18),
  pulse(FxGroup.terrainAudio, '脉冲强度', 0, 100, 50),
  subBass(FxGroup.terrainAudio, '次低频', 0, 100, 50),
  bass(FxGroup.terrainAudio, '低频', 0, 100, 50),
  lowMid(FxGroup.terrainAudio, '低中频', 0, 100, 50),
  mid(FxGroup.terrainAudio, '中频', 0, 100, 50),
  highMid(FxGroup.terrainAudio, '高中频', 0, 100, 50),
  presence(FxGroup.terrainAudio, '临场频段', 0, 100, 50),
  brilliance(FxGroup.terrainAudio, '明亮频段', 0, 100, 50),
  air(FxGroup.terrainAudio, '空气感频段', 0, 100, 50),
  groundFloat(FxGroup.terrainFloat, '地形浮块', 0, 1, 1, toggle: true),
  groundFloatIntensity(FxGroup.terrainFloat, '浮块强度', 0, 100, 50),
  groundFloatMin(FxGroup.terrainFloat, '浮块最小尺寸', 0, 100, 12),
  groundFloatMax(FxGroup.terrainFloat, '浮块最大尺寸', 0, 100, 55),
  groundFloatSpeed(FxGroup.terrainFloat, '浮块漂浮速度', 0, 100, 50),
  groundFloatCount(FxGroup.terrainFloat, '浮块数量', 0, 100, 50),
  workshopGain(FxGroup.workshop, '输入增益', 40, 100, 70),
  workshopIntensity(FxGroup.workshop, '音频强度', .3, 2.5, 1),
  workshopRange(FxGroup.workshop, '响应范围', .3, 2, 1),
  workshopPeak(FxGroup.workshop, '峰值与流星强度', 0, 1.4, .9),
  workshopTheme(
    FxGroup.workshop,
    '壁纸配色',
    0,
    11,
    0,
    choices: [
      '场景默认',
      '珊瑚幻境',
      '深海',
      '冰川蓝',
      '极地极光',
      '翡翠森林',
      '赛博森林',
      '极简黑白',
      '霓虹东京',
      '黄金时刻',
      '余烬',
      '紫罗兰梦境',
    ],
  ),
  workshopMain(FxGroup.workshop, '壁纸主色', 0, 0xffffff, -1, color: true),
  workshopBase(FxGroup.workshop, '壁纸底色', 0, 0xffffff, -1, color: true),
  workshopWarm(FxGroup.workshop, '壁纸暖色', 0, 0xffffff, -1, color: true),
  workshopCool(FxGroup.workshop, '壁纸冷色', 0, 0xffffff, -1, color: true),
  workshopRipple(FxGroup.workshop, '涟漪颜色', 0, 0xffffff, -1, color: true),
  workshopStreak(FxGroup.workshop, '峰值颜色', 0, 0xffffff, -1, color: true),
  translationMode(
    FxGroup.layout,
    '双语翻译',
    0,
    3,
    3,
    choices: ['关闭', '当前句', '当前与下一句', '全部可见行'],
  ),
  translationGap(FxGroup.layout, '译文间距', .28, 2.2, .92),
  translationScale(FxGroup.layout, '译文字号', .35, 1, .65),
  translationOpacity(FxGroup.layout, '译文不透明度', 0, 1, .86),
  backdropAdapt(FxGroup.text, '歌词亮底避光', 0, 1, 1, toggle: true),
  textureQuality(FxGroup.text, '歌词纹理倍率', 1, 4, 1, steps: 3),
  depthRelief(FxGroup.cover, '封面深度', 0, 1, 0, toggle: true),
  manualGroundColors(FxGroup.terrain, '自定义地形调色板', 0, 1, 0, toggle: true);

  const LyricFx(
    this.group,
    this.label,
    this.min,
    this.max,
    this.initial, {
    this.toggle = false,
    this.color = false,
    this.steps,
    this.choices = const [],
  });

  final FxGroup group;
  final String label;
  final double min, max, initial;
  final bool toggle, color;
  final int? steps;
  final List<String> choices;

  bool get desktopOnly => index >= translationMode.index;

  double get desktopStep => switch (this) {
    coverResolution => 1,
    letterSpacing => .005,
    bandStart || bandEnd => 2,
    textureQuality || tiltX || tiltY => 1,
    weight => 50,
    _ when min == 0 && max == 100 => 1,
    _ when steps != null => (max - min) / steps!,
    _ => .01,
  };

  num normalize(Object? raw) {
    if (raw is! num || !raw.isFinite) return initial;
    if (color && raw == -1) return -1;
    final bounded = raw.clamp(min, max);
    if (color || toggle || steps != null || choices.isNotEmpty) {
      return bounded.round();
    }
    return bounded;
  }

  bool appliesTo(LyricVisual scene) =>
      group.appliesTo(scene) ||
      (scene == LyricVisual.none && (this == point || this == scatter));

  bool visibleFor(
    LyricVisual scene,
    LyricFxValues v, {
    bool hasCustomBackdrop = false,
  }) {
    if (desktopOnly && !isWindowsDesktop) return false;
    if (isWindowsDesktop && this == lyricClarity) return false;
    if (scene == LyricVisual.none) {
      if (this == point || this == scatter) return true;
      if (this == glowBeat ||
          this == verticalFloat ||
          this == textAdapt ||
          this == glitchCamera) {
        return false;
      }
    }
    if (scene == LyricVisual.blueWhale ||
        scene == LyricVisual.iridescentPhoenix) {
      // Native point clouds expose only parameters used by their renderer.
      if (group == FxGroup.camera && this != intensity) return false;
      if (this == tint) return false;
      if (group == FxGroup.particles &&
          this != point &&
          this != speed &&
          this != bloom &&
          this != bloomStrength) {
        return false;
      }
      if (group == FxGroup.palette &&
          (this == background ||
              this == backgroundOpacity ||
              this == backgroundFade)) {
        return false;
      }
    }
    if (!group.appliesTo(scene)) return false;
    if (scene == LyricVisual.none &&
        (group == FxGroup.layout || group == FxGroup.palette)) {
      return false;
    }
    if (index >= glitchCamera.index && index <= glitchJitter.index) {
      return v[motionStyle] == 5;
    }
    return switch (this) {
      customLines => v[displayMode] == 4,
      albumX ||
      albumY ||
      albumZoom => hasCustomBackdrop || v.on(albumBackground),
      bandStart || bandEnd => !v.on(autoTrack),
      translationGap ||
      translationScale ||
      translationOpacity => v[translationMode] > 0,
      groundBase ||
      groundCool ||
      groundWarm ||
      groundAccent => !isWindowsDesktop || v.on(manualGroundColors),
      textAdapt => !isWindowsDesktop || v.on(backdropAdapt),
      _ => true,
    };
  }
}

@immutable
class LyricFxValues {
  const LyricFxValues([this.shared = const {}, this.local = const {}]);
  final Map<LyricFx, num> shared, local;
  static const coverUnitsPerMultiplier = 118;
  static const minDesktopCoverScale = .75;
  static const maxDesktopCoverScale = 1.55;

  double operator [](LyricFx parameter) =>
      ((parameter.group.local ? local : shared)[parameter] ?? parameter.initial)
          .toDouble();
  bool on(LyricFx parameter) => this[parameter] >= .5;

  double get coverParticleScale {
    final multiplier = this[LyricFx.coverResolution] / coverUnitsPerMultiplier;
    return isWindowsDesktop
        ? multiplier.clamp(minDesktopCoverScale, maxDesktopCoverScale)
        : multiplier;
  }

  double get coverRelief =>
      isWindowsDesktop && on(LyricFx.depthRelief) ? 1 : this[LyricFx.relief];
  Color? color(LyricFx parameter) {
    final rgb = this[parameter].toInt();
    return rgb < 0 ? null : Color(0xff000000 | rgb);
  }
}

@immutable
class LyricFxSettings {
  const LyricFxSettings({this.scenes = const {}});
  final Map<LyricVisual, Map<LyricFx, num>> scenes;

  // Mineradio v2.2.0 defaults for the Windows stage. Stored edits retain
  // their existing Dart preference keys and override these initial values.
  static const _desktopDefaults = {
    LyricFx.intensity: .85,
    LyricFx.depth: .2,
    LyricFx.cinemaShake: .5,
    LyricFx.coverResolution: 183,
    LyricFx.twist: 0,
    LyricFx.saturation: 1.1,
    LyricFx.backgroundFade: .20,
    LyricFx.bloom: 0,
    LyricFx.bloomStrength: .62,
    LyricFx.glowStrength: .28,
    LyricFx.textAdapt: .72,
    LyricFx.starRiver: 1,
    LyricFx.backCover: 0,
    LyricFx.contextOpacity: .54,
    LyricFx.contextSpread: 1.96,
    LyricFx.customLines: 10,
    LyricFx.edgeFade: .32,
    LyricFx.motionSoftness: .72,
    LyricFx.weight: 750,
    LyricFx.glitchCamera: 1,
    LyricFx.glitchIntensity: 1,
    LyricFx.glitchSlice: .72,
    LyricFx.glitchChroma: .86,
    LyricFx.glitchJitter: .72,
  };
  static const _desktopTerrain = {
    LyricFx.groundGlow: 20,
    LyricFx.groundFloatIntensity: 36,
    LyricFx.groundFloatMax: 12,
    LyricFx.groundFloatSpeed: 59,
    LyricFx.sensitivity: 100,
    LyricFx.bandStart: 1,
    LyricFx.bandEnd: 4,
    LyricFx.threshold: 32,
    LyricFx.pulse: 62,
  };
  static const _desktopWorkshop = {
    LyricFx.workshopGain: 82,
    LyricFx.workshopIntensity: 1.15,
    LyricFx.workshopRange: 1.30,
    LyricFx.workshopPeak: .62,
    LyricFx.workshopTheme: 7,
    LyricFx.workshopCool: 0xffffff,
  };

  LyricFxValues forScene(LyricVisual scene) {
    final parameters = <LyricFx, num>{
      if (scene == LyricVisual.galaxy || scene == LyricVisual.topography)
        LyricFx.starRiver: 1,
      if (scene == LyricVisual.topography) ...const {
        LyricFx.groundDensity: 46,
        LyricFx.groundRange: 82,
        LyricFx.groundLower: 68,
        LyricFx.groundDepth: 62,
        LyricFx.groundRotate: 50,
        LyricFx.groundGlow: 68,
        LyricFx.subBass: 90,
        LyricFx.bass: 92,
        LyricFx.presence: 25,
        LyricFx.air: 48,
        LyricFx.groundFloatIntensity: 55,
        LyricFx.groundFloatMin: 9,
        LyricFx.groundFloatMax: 26,
        LyricFx.groundFloatSpeed: 77,
        LyricFx.groundFloatCount: 80,
      },
      if (isWindowsDesktop) ...{
        ..._desktopDefaults,
        if (scene == LyricVisual.topography) ..._desktopTerrain,
        if (scene == LyricVisual.spectrum) ..._desktopWorkshop,
        // A previously saved custom terrain palette remains selected.
        if ((scenes[scene]?.keys ?? const <LyricFx>[]).any(
          (key) =>
              key == LyricFx.groundBase ||
              key == LyricFx.groundCool ||
              key == LyricFx.groundWarm ||
              key == LyricFx.groundAccent,
        ))
          LyricFx.manualGroundColors: 1,
      },
      ...?scenes[scene],
    };
    return LyricFxValues(parameters, parameters);
  }

  static Map<LyricFx, num> _read(Object? value, LyricVisual scene) => {
    if (value is Map)
      for (final parameter in LyricFx.values)
        if (parameter.appliesTo(scene) && value.containsKey(parameter.name))
          parameter: parameter.normalize(value[parameter.name]),
  };

  factory LyricFxSettings.decode(String? data, {LyricVisual? migrateTo}) {
    try {
      final payload = jsonDecode(data ?? '{}');
      if (payload is! Map) return const LyricFxSettings();
      final sceneData = payload['scenes'];
      final legacy = payload['schema'] != 2;
      return LyricFxSettings(
        scenes: Map<LyricVisual, Map<LyricFx, num>>.unmodifiable({
          for (final scene in LyricVisual.values)
            if ((sceneData is Map && sceneData.containsKey(scene.id)) ||
                (scene == migrateTo && legacy))
              scene: Map<LyricFx, num>.unmodifiable({
                if (scene == migrateTo && legacy)
                  ..._read(payload['shared'], scene),
                if (sceneData is Map) ..._read(sceneData[scene.id], scene),
              }),
        }),
      );
    } on FormatException {
      return const LyricFxSettings();
    }
  }

  String encode() => jsonEncode({
    'schema': 2,
    'scenes': scenes.map(
      (key, value) => MapEntry(
        key.id,
        value.map((key, value) => MapEntry(key.name, value)),
      ),
    ),
  });
}

final lyricFxSettingsProvider =
    NotifierProvider<LyricFxController, LyricFxSettings>(LyricFxController.new);

class LyricFxController extends Notifier<LyricFxSettings> {
  static const key = 'fullscreen_lyric_fx_v1';
  Future<void> _writes = Future<void>.value();

  @override
  LyricFxSettings build() {
    final data = ref.watch(sharedPreferencesProvider).getString(key);
    final scene = ref.read(lyricVisualProvider);
    final loaded = LyricFxSettings.decode(data, migrateTo: scene);
    if (data != null) {
      // Persist once even if no slider is touched. Future selections never
      // change where the old shared values were migrated.
      try {
        final payload = jsonDecode(data);
        if (payload is Map &&
            payload['shared'] is Map &&
            payload['schema'] != 2) {
          scheduleMicrotask(() {
            if (ref.mounted) unawaited(commit().catchError((Object _) {}));
          });
        }
      } on FormatException {
        // A damaged preference resolves to defaults until the next edit.
      }
    }
    return loaded;
  }

  /// Sliders update immediately. Commit once when the drag finishes.
  void preview(LyricVisual scene, LyricFx parameter, num next) {
    if (!parameter.appliesTo(scene)) return;
    final value = parameter.normalize(next);
    if (value == state.forScene(scene)[parameter]) return;
    _updateScene(scene, {...?state.scenes[scene], parameter: value});
  }

  void reset(LyricVisual scene, {required bool local}) {
    _updateScene(scene, {
      for (final entry
          in (state.scenes[scene] ?? const <LyricFx, num>{}).entries)
        if (entry.key.group.local != local) entry.key: entry.value,
    });
  }

  void _updateScene(LyricVisual scene, Map<LyricFx, num> values) {
    state = LyricFxSettings(
      scenes: Map<LyricVisual, Map<LyricFx, num>>.unmodifiable({
        ...state.scenes,
        scene: Map<LyricFx, num>.unmodifiable(values),
      }),
    );
  }

  Future<void> commit() {
    final value = state.encode();
    final preferences = ref.read(sharedPreferencesProvider);
    final write = _writes.then((_) async {
      if (!await preferences.setString(key, value)) {
        throw StateError('歌词特效参数未保存');
      }
    });
    _writes = write.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return write;
  }
}
