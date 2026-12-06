import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../../shared/widgets/liquid_glass_sheet.dart';
import '../../../shared/widgets/music_glass_segments.dart';
import '../lyric_timing.dart';

/// Uses the existing player menu; lyrics never allocate a second more button.
Future<void> showLyricTimingSheet(BuildContext context) =>
    showLiquidGlassBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      showDragHandle: true,
      desktopCloseButton: false,
      essentialPlayerTransition: true,
      builder: (_) => const LyricTimingPanel(),
    );

class LyricTimingPanel extends ConsumerStatefulWidget {
  const LyricTimingPanel({super.key});
  @override
  ConsumerState<LyricTimingPanel> createState() => _LyricTimingPanelState();
}

class _LyricTimingPanelState extends ConsumerState<LyricTimingPanel> {
  bool _saving = false;
  bool _global = true;

  Future<void> _adjust(String song, int? delta) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final controller = _global
          ? ref.read(globalLyricTimingProvider.notifier)
          : ref.read(lyricTimingProvider(song).notifier);
      if (delta == null) {
        await controller.reset();
      } else {
        await controller.adjust(delta);
      }
    } on Object catch (error) {
      if (mounted) showPlatformFailure(context, error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final song = lyricTimingKey(ref.watch(currentTrackProvider));
    final perSong = ref.watch(lyricTimingProvider(song));
    final global = ref.watch(globalLyricTimingProvider);
    final offset = _global ? global : perSong;
    final synced =
        ref.watch(currentTimedLyricsProvider).value?.isSynced == true;
    final milliseconds = offset.value ?? 0;
    final label =
        '${milliseconds > 0 ? '+' : ''}${(milliseconds / 1000).toStringAsFixed(1)} 秒';
    final ready = !_saving && offset.hasValue && (_global || synced);
    final combined = (global.value ?? 0) + (perSong.value ?? 0);
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text('歌词时间调整', style: TextStyle(fontSize: 20)),
                ),
                IconButton(
                  tooltip: '关闭歌词时间调整',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 12),
            MusicGlassSegments<bool>(
              groupValue: _global,
              children: const {true: Text('全局调整'), false: Text('单首微调')},
              onValueChanged: (value) {
                if (!_saving && value != null) setState(() => _global = value);
              },
            ),
            const SizedBox(height: 16),
            Text(label, style: const TextStyle(fontSize: 24)),
            const SizedBox(height: 8),
            Text(_global ? '应用于所有歌曲，切歌和重启后继续生效' : '只微调当前歌曲，与全局调整叠加'),
            const SizedBox(height: 6),
            Text(
              '当前歌曲合计：${combined > 0 ? '+' : ''}${(combined / 1000).toStringAsFixed(1)} 秒',
            ),
            const SizedBox(height: 6),
            const Text('负值提前，正值延后；设置保存在本机'),
            const SizedBox(height: 16),
            if (!synced && !_global) const Text('当前歌曲没有可调整时间的同步歌词'),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                TextButton(
                  onPressed: ready ? () => _adjust(song, -500) : null,
                  child: const Text('−0.5 秒'),
                ),
                TextButton(
                  onPressed: ready && milliseconds != 0
                      ? () => _adjust(song, null)
                      : null,
                  child: const Text('还原'),
                ),
                TextButton(
                  onPressed: ready ? () => _adjust(song, 500) : null,
                  child: const Text('＋0.5 秒'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
