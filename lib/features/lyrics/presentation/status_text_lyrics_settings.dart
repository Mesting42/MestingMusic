import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../../core/platform/lyrics_overlay_bridge.dart';
import '../../../shared/widgets/music_glass_inputs.dart';
import '../../../shared/widgets/music_notice.dart';
import '../status_text_lyrics.dart';

class StatusTextLyricsSettings extends ConsumerWidget {
  const StatusTextLyricsSettings({super.key});

  static const _colors = [
    0xffffffff,
    0xffffa08b,
    0xffffb66b,
    0xffc3d772,
    0xff76d88d,
    0xff52d6c5,
    0xff79bef4,
    0xffa899fa,
    0xffef98c4,
    0xfffd819a,
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(statusTextStyleProvider);
    final overlay = ref.watch(lyricsOverlayProvider);
    final controller = ref.read(statusTextStyleProvider.notifier);
    final colors = Theme.of(context).colorScheme;
    Future<void> save() async {
      try {
        await controller.save();
      } on Object {
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: Icons.error_outline,
            title: '歌词样式未保存',
            message: '请重试',
          );
        }
      }
    }

    Future<void> chooseColor(int argb) async {
      controller.preview(color: argb);
      await save();
    }

    Widget adjustment(
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double> onChanged,
    ) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Expanded(child: Text(label)),
          Expanded(
            flex: 2,
            child: Semantics(
              label: label,
              // Match the compact track and thumb in 我的风格 → 歌词.
              child: GlassSlider(
                min: min,
                max: max,
                value: value,
                quality: GlassQuality.standard,
                useOwnLayer: true,
                activeColor: colors.primary,
                inactiveColor: colors.outlineVariant,
                thumbRadius: 11,
                onChanged: onChanged,
                onChangeEnd: (_) => save(),
              ),
            ),
          ),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        if (!overlay.permissionGranted)
          TextButton.icon(
            onPressed: ref.read(lyricsOverlayBridgeProvider).requestPermission,
            icon: const Icon(CupertinoIcons.rectangle_on_rectangle),
            label: const Text('授予悬浮窗权限'),
          ),
        adjustment('左右调节', settings.x, 0, .45, (x) => controller.preview(x: x)),
        adjustment('上下调节', settings.y, 0, 1, (y) => controller.preview(y: y)),
        adjustment(
          '宽度调节',
          settings.width,
          .1,
          .49,
          (width) => controller.preview(width: width),
        ),
        const SizedBox(height: 8),
        const Text('歌词颜色'),
        const SizedBox(height: 4),
        Wrap(
          children: [
            for (final (index, color) in _colors.indexed)
              IconButton(
                tooltip: '颜色 ${index + 1}',
                onPressed: () => chooseColor(color),
                icon: Icon(
                  settings.color == color
                      ? CupertinoIcons.checkmark_circle_fill
                      : CupertinoIcons.circle_fill,
                  color: Color(color),
                ),
              ),
            IconButton(
              tooltip: '自定颜色',
              onPressed: () async {
                final result = await showCupertinoDialog<int>(
                  context: context,
                  builder: (_) =>
                      _CustomColorDialog(color: Color(settings.color)),
                );
                if (result != null && context.mounted) {
                  await chooseColor(result);
                }
              },
              icon: const Icon(CupertinoIcons.paintbrush),
            ),
          ],
        ),
        const SizedBox(height: 6),
        const Text('播放歌曲时显示。位置会避开摄像头，显示区域受系统状态栏布局限制。'),
      ],
    );
  }
}

class _CustomColorDialog extends StatefulWidget {
  const _CustomColorDialog({required this.color});
  final Color color;

  @override
  State<_CustomColorDialog> createState() => _CustomColorDialogState();
}

class _CustomColorDialogState extends State<_CustomColorDialog> {
  late Color _color = widget.color;

  @override
  Widget build(BuildContext context) => CupertinoAlertDialog(
    title: const Text('自定歌词颜色'),
    content: Column(
      children: [
        const SizedBox(height: 10),
        Icon(CupertinoIcons.circle_fill, color: _color, size: 24),
        for (final (name, value, update)
            in <(String, double, Color Function(double))>[
              ('红', _color.r, (r) => _color.withValues(red: r)),
              ('绿', _color.g, (g) => _color.withValues(green: g)),
              ('蓝', _color.b, (b) => _color.withValues(blue: b)),
            ])
          Row(
            children: [
              Text(name),
              Expanded(
                child: Material(
                  type: MaterialType.transparency,
                  child: MusicSlider(
                    value: value,
                    activeColor: _color,
                    onChanged: (next) => setState(() => _color = update(next)),
                  ),
                ),
              ),
            ],
          ),
      ],
    ),
    actions: [
      CupertinoDialogAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      CupertinoDialogAction(
        isDefaultAction: true,
        onPressed: () => Navigator.pop(context, _color.toARGB32()),
        child: const Text('完成'),
      ),
    ],
  );
}
