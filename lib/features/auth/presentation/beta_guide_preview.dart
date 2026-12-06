import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../themes/glass_rendering_mode.dart';
import '../../themes/music_typography.dart';

/// Local mock controls demonstrate real entry points without starting playback
/// or reading/writing a platform account.
class BetaGuidePreview extends StatefulWidget {
  const BetaGuidePreview({required this.index, super.key});

  final int index;

  @override
  State<BetaGuidePreview> createState() => _BetaGuidePreviewState();
}

class _BetaGuidePreviewState extends State<BetaGuidePreview> {
  bool _alternate = false;

  void _toggle() => setState(() => _alternate = !_alternate);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final content = switch (widget.index) {
      0 => Column(
        children: [
          _PreviewAction(
            icon: CupertinoIcons.search,
            label: _alternate ? '返回首页示意' : '搜索歌曲、歌单和歌词',
            onTap: _toggle,
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: _duration(context),
            child: _alternate
                ? const _GuideRows(
                    key: ValueKey('discovery-search-demo'),
                    rows: [
                      (CupertinoIcons.music_note, '歌曲', '按歌名、歌手查找'),
                      (CupertinoIcons.music_note_list, '歌单', '浏览不同主题'),
                    ],
                  )
                : const Row(
                    key: ValueKey('discovery-home-demo'),
                    children: [
                      Expanded(
                        child: _FeatureTile(
                          CupertinoIcons.calendar,
                          '每日推荐',
                          Color(0xFF2454A0),
                        ),
                      ),
                      SizedBox(width: 10),
                      Expanded(
                        child: _FeatureTile(
                          CupertinoIcons.antenna_radiowaves_left_right,
                          '私人 FM',
                          Color(0xFF4E3C86),
                        ),
                      ),
                    ],
                  ),
          ),
        ],
      ),
      1 => Column(
        children: [
          _PreviewAction(
            icon: CupertinoIcons.music_note,
            label: _alternate ? '返回封面' : '轻点封面预览歌词',
            artwork: const _PreviewCover(),
            onTap: _toggle,
          ),
          const SizedBox(height: 10),
          AnimatedSwitcher(
            duration: _duration(context),
            child: _alternate
                ? const _GuideRows(
                    key: ValueKey('player-lyrics-demo'),
                    rows: [
                      (CupertinoIcons.text_alignleft, '同步歌词', '点击上方封面返回'),
                      (CupertinoIcons.headphones, '音频输出', '选择已连接设备'),
                    ],
                  )
                : const _GuideRows(
                    key: ValueKey('player-art-demo'),
                    rows: [
                      (CupertinoIcons.music_albums, '点击封面', '歌词跟随歌曲进度'),
                      (CupertinoIcons.ellipsis, '歌曲菜单', '评论、音质和播放器风格'),
                    ],
                  ),
          ),
        ],
      ),
      2 => Column(
        children: [
          _PreviewAction(
            icon: CupertinoIcons.arrow_up_arrow_down,
            label: '拖动排序示意',
            onTap: _toggle,
          ),
          const SizedBox(height: 10),
          _GuideRows(
            rows: [
              (
                CupertinoIcons.line_horizontal_3,
                _alternate ? '示例歌曲 B' : '示例歌曲 A',
                '下一首',
              ),
              (
                CupertinoIcons.arrow_down_circle,
                _alternate ? '示例歌曲 A' : '示例歌曲 B',
                '在下载中查看已完成的文件',
              ),
            ],
          ),
        ],
      ),
      3 => const _GuideRows(
        rows: [
          (CupertinoIcons.music_note, '酷狗音乐', '手机号验证码或扫码'),
          (CupertinoIcons.waveform, '网易云音乐', '扫码、手机或邮箱登录'),
          (CupertinoIcons.qrcode, '汽水音乐', '使用汽水音乐扫码'),
        ],
      ),
      4 => const _GuideRows(
        rows: [
          (CupertinoIcons.person_2, '一起听', '邀请朋友，一起同步播放'),
          (CupertinoIcons.chat_bubble_2, '酷狗消息', '私信和房间邀请'),
          (CupertinoIcons.heart, '关注', '在歌手或用户的主页操作'),
        ],
      ),
      _ => _GuideRows(
        rows: [
          (
            CupertinoIcons.speedometer,
            GlassRenderingMode.performance.label,
            GlassRenderingMode.performance.description,
          ),
          (
            CupertinoIcons.sparkles,
            GlassRenderingMode.fullGlass.label,
            GlassRenderingMode.fullGlass.description,
          ),
          (
            CupertinoIcons.bolt,
            GlassRenderingMode.adaptive.label,
            GlassRenderingMode.adaptive.description,
          ),
        ],
      ),
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(28),
        color: Color.alphaBlend(
          colors.primary.withValues(alpha: .07),
          colors.surfaceContainerLow,
        ),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .48)),
      ),
      child: Padding(padding: const EdgeInsets.all(12), child: content),
    );
  }

  Duration _duration(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 180);
}

class _PreviewAction extends StatelessWidget {
  const _PreviewAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.artwork,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Widget? artwork;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          child: Row(
            children: [
              artwork ?? Icon(icon, size: 18, color: colors.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: MusicTypography.subheadlineSize,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
              Icon(
                CupertinoIcons.chevron_right,
                size: 15,
                color: colors.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PreviewCover extends StatelessWidget {
  const _PreviewCover();

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(8),
    child: Image.asset(
      'assets/images/theme_playlists/shinchan/cover-01.jpg',
      width: 38,
      height: 38,
      cacheWidth: 96,
      cacheHeight: 96,
      fit: BoxFit.cover,
      excludeFromSemantics: true,
    ),
  );
}

class _FeatureTile extends StatelessWidget {
  const _FeatureTile(this.icon, this.label, this.color);

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(20),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [color, Color.alphaBlend(const Color(0x44202032), color)],
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(13, 18, 13, 13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 27, color: Colors.white),
          const SizedBox(height: 23),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: MusicTypography.calloutSize,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _GuideRows extends StatelessWidget {
  const _GuideRows({required this.rows, super.key});

  final List<(IconData, String, String)> rows;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 53,
                color: colors.outlineVariant.withValues(alpha: .45),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  SizedBox.square(
                    dimension: 30,
                    child: Icon(rows[i].$1, size: 21, color: colors.primary),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rows[i].$2,
                          style: TextStyle(
                            color: colors.onSurface,
                            fontSize: MusicTypography.subheadlineSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          rows[i].$3,
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: MusicTypography.captionSize,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
