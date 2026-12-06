import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../shared/models/track.dart';
import '../../shared/widgets/audio_resolving_wave.dart';
import '../../shared/widgets/track_artwork.dart';
import '../app_update/presentation/apple_download_progress.dart';
import 'audio_downloads.dart';

class DesktopDownloadSegments extends StatelessWidget {
  const DesktopDownloadSegments({
    required this.downloaded,
    required this.onChanged,
    super.key,
  });

  final bool downloaded;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return CupertinoSlidingSegmentedControl<bool>(
      groupValue: downloaded,
      backgroundColor: colors.surfaceContainerHighest,
      thumbColor: colors.surface,
      onValueChanged: (value) {
        if (value != null) onChanged(value);
      },
      children: const {
        true: Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Text('已下载'),
        ),
        false: Padding(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Text('下载任务'),
        ),
      },
    );
  }
}

/// Use the same column widths in the heading and every lazy list row.
class DesktopDownloadColumns extends StatelessWidget {
  const DesktopDownloadColumns({
    required this.downloaded,
    required this.song,
    required this.details,
    required this.actions,
    required this.quality,
    required this.size,
    this.narrowDetails,
    this.header = false,
    super.key,
  });

  final bool downloaded, header;
  final Widget song, details, actions;
  final Widget quality, size;
  final Widget? narrowDetails;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
      final wide = bounds.maxWidth >= (downloaded ? 560 : 460) * textScale;
      return Row(
        children: [
          Expanded(
            flex: 5,
            child: !wide && narrowDetails != null
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [song, const SizedBox(height: 6), narrowDetails!],
                  )
                : song,
          ),
          if (wide) ...[
            const SizedBox(width: 14),
            Expanded(flex: downloaded ? 3 : 5, child: details),
            if (downloaded) ...[
              const SizedBox(width: 12),
              Expanded(flex: 2, child: quality),
              const SizedBox(width: 12),
              Expanded(flex: 2, child: size),
            ],
          ],
          const SizedBox(width: 8),
          SizedBox(
            width: 100,
            child: Align(
              alignment: header ? Alignment.center : Alignment.centerRight,
              child: actions,
            ),
          ),
        ],
      );
    },
  );
}

class DesktopDownloadRow extends StatelessWidget {
  const DesktopDownloadRow({
    required this.task,
    required this.downloaded,
    required this.stateLabel,
    required this.actions,
    required this.onPlay,
    super.key,
  });

  final AudioDownloadTask task;
  final bool downloaded;
  final String stateLabel;
  final Widget? actions;
  final VoidCallback? onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final track = task.track;
    final done = task.phase == AudioDownloadPhase.completed;
    final corrupted = task.phase == AudioDownloadPhase.corrupted;
    final quality = task.requestedQuality;
    final qualityLabel = quality == null
        ? '—'
        : track.source == TrackSource.netease
        ? quality.neteaseLabel
        : quality.label;
    final sizeLabel = done && task.received > 0
        ? formatDownloadBytes(task.received)
        : '—';
    final status = _DesktopDownloadStatus(task: task, title: stateLabel);
    final song = Row(
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: TrackArtwork(track: track, width: 38, height: 38),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (track.artist.isNotEmpty)
                _DesktopDownloadDetail(text: track.artist),
              if (corrupted)
                _DesktopDownloadDetail(text: stateLabel, color: colors.error),
            ],
          ),
        ),
      ],
    );
    return Column(
      children: [
        Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPlay,
            borderRadius: BorderRadius.circular(8),
            hoverColor: colors.onSurface.withValues(alpha: .055),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 60),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: DesktopDownloadColumns(
                  downloaded: downloaded,
                  song: song,
                  details: downloaded
                      ? _DesktopDownloadDetail(
                          text: track.album.isEmpty ? '—' : track.album,
                        )
                      : status,
                  quality: _DesktopDownloadDetail(text: qualityLabel),
                  size: _DesktopDownloadDetail(text: sizeLabel),
                  narrowDetails: downloaded
                      ? _DesktopDownloadDetail(
                          text: [track.album, qualityLabel, sizeLabel]
                              .where(
                                (value) => value.isNotEmpty && value != '—',
                              )
                              .join(' · '),
                          indent: 50,
                        )
                      : Padding(
                          padding: const EdgeInsets.only(left: 50),
                          child: status,
                        ),
                  actions: actions ?? const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
        const Divider(height: 1),
      ],
    );
  }
}

class _DesktopDownloadDetail extends StatelessWidget {
  const _DesktopDownloadDetail({
    required this.text,
    this.color,
    this.indent = 0,
  });

  final String text;
  final Color? color;
  final double indent;

  @override
  Widget build(BuildContext context) => text.isEmpty
      ? const SizedBox.shrink()
      : Padding(
          padding: EdgeInsets.only(left: indent),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        );
}

class _DesktopDownloadStatus extends StatelessWidget {
  const _DesktopDownloadStatus({required this.task, required this.title});

  final AudioDownloadTask task;
  final String title;

  @override
  Widget build(BuildContext context) {
    final phase = task.phase;
    final colors = Theme.of(context).colorScheme;
    final failed = phase == AudioDownloadPhase.failed;
    final showsProgress = switch (phase) {
      AudioDownloadPhase.downloading ||
      AudioDownloadPhase.saving ||
      AudioDownloadPhase.paused => true,
      _ => false,
    };
    final fraction = task.total > 0
        ? (task.received / task.total).clamp(0.0, 1.0)
        : null;
    final paused = phase == AudioDownloadPhase.paused;
    final progress = !showsProgress || fraction == null
        ? ''
        : ' · ${(fraction * 100).round()}%';
    final bytes = task.total > 0
        ? '${formatDownloadBytes(task.received)} / ${formatDownloadBytes(task.total)}'
        : formatDownloadBytes(task.received);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          failed ? '下载失败' : '$title$progress',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: failed ? colors.error : colors.onSurface,
            fontWeight: FontWeight.w600,
          ),
        ),
        if (failed) _DesktopDownloadDetail(text: title),
        if (phase == AudioDownloadPhase.resolving) const AudioResolvingWave(),
        if (showsProgress) ...[
          const SizedBox(height: 5),
          LinearProgressIndicator(
            value: fraction ?? (paused ? 0 : null),
            color: paused ? colors.onSurfaceVariant : const Color(0xFFD21312),
            backgroundColor: colors.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(6),
            minHeight: 4,
            semanticsLabel: '音频下载进度',
          ),
          const SizedBox(height: 4),
          _DesktopDownloadDetail(text: bytes),
        ],
      ],
    );
  }
}
