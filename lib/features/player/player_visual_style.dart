import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/persistence/app_preferences.dart';
import '../../core/platform/distribution_channel.dart';

enum PlayerVisualStyle {
  cover,
  classic,
  aurora,
  cassette,
  lyricStage,
  rhythm,
  milkTea;

  String get id => name;

  String get displayName => switch (this) {
    PlayerVisualStyle.rhythm => '音律声环',
    PlayerVisualStyle.cover => '沉浸封面',
    PlayerVisualStyle.classic => '黑胶唱片',
    PlayerVisualStyle.aurora => '流光唱片',
    PlayerVisualStyle.cassette => '星环脉冲',
    PlayerVisualStyle.lyricStage => '液态频谱',
    PlayerVisualStyle.milkTea => '玩转奶茶',
  };

  String get description => switch (this) {
    PlayerVisualStyle.rhythm => '随歌曲真实声音强弱律动',
    PlayerVisualStyle.cover => '封面取色与大字歌词',
    PlayerVisualStyle.classic => '沉浸唱片与主题背景',
    PlayerVisualStyle.aurora => '环形光轨与悬浮唱片',
    PlayerVisualStyle.cassette => '深空环阵随节拍扩张',
    PlayerVisualStyle.lyricStage => '流体光幕随旋律起伏',
    PlayerVisualStyle.milkTea => '青蓝海报、彩带与奶茶杯贴纸',
  };
}

PlayerVisualStyle playerVisualStyleById(String? id) =>
    PlayerVisualStyle.values.firstWhere(
      (style) => style.id == id,
      orElse: () => DistributionChannel.isBeta
          ? PlayerVisualStyle.cover
          : PlayerVisualStyle.classic,
    );

class PlayerVisualStyleController extends Notifier<PlayerVisualStyle> {
  static const preferenceKey = 'player_visual_style';

  @override
  PlayerVisualStyle build() {
    final saved = ref
        .watch(sharedPreferencesProvider)
        .getString(
          DistributionChannel.isBeta ? '${preferenceKey}_beta5' : preferenceKey,
        );
    return playerVisualStyleById(saved);
  }

  Future<void> select(PlayerVisualStyle style) async {
    state = style;
    await ref
        .read(sharedPreferencesProvider)
        .setString(
          DistributionChannel.isBeta ? '${preferenceKey}_beta5' : preferenceKey,
          style.id,
        );
  }
}

final playerVisualStyleProvider =
    NotifierProvider<PlayerVisualStyleController, PlayerVisualStyle>(
      PlayerVisualStyleController.new,
    );
