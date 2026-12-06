import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/music_skeleton.dart';
import '../presentation/platform_feedback.dart';
import 'qishui_browse_providers.dart';
import 'qishui_track_widgets.dart';

/// Low-contrast desktop surfaces reuse the active application's color scheme.
class QishuiDesktopCard extends StatelessWidget {
  const QishuiDesktopCard({required this.child, this.padding, super.key});

  final Widget child;
  final EdgeInsets? padding;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surfaceContainerLow,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.outlineVariant.withValues(alpha: .48)),
      ),
      child: padding == null ? child : Padding(padding: padding!, child: child),
    );
  }
}

class QishuiDesktopHeading extends StatelessWidget {
  const QishuiDesktopHeading(this.title, {this.action, super.key});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Semantics(
          header: true,
          child: Text(title, style: Theme.of(context).textTheme.titleLarge),
        ),
      ),
      ?action,
    ],
  );
}

/// Paired surfaces stack in a snapped window and keep a common reading order.
class QishuiDesktopPair extends StatelessWidget {
  const QishuiDesktopPair({
    required this.first,
    required this.second,
    this.firstFlex = 3,
    this.secondFlex = 2,
    this.minWidth = 710,
    super.key,
  });

  final Widget first, second;
  final int firstFlex, secondFlex;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) => bounds.maxWidth >= minWidth
        ? Row(
            spacing: 16,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: firstFlex, child: first),
              Expanded(flex: secondFlex, child: second),
            ],
          )
        : Column(
            spacing: 16,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, second],
          ),
  );
}

class QishuiDesktopRecent extends ConsumerWidget {
  const QishuiDesktopRecent({
    required this.onOpen,
    this.tiles = false,
    super.key,
  });

  final VoidCallback onOpen;
  final bool tiles;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = qishuiBrowseProvider('history');
    final recent = ref.watch(provider);
    final rows = recent.isReloading ? null : recent.value as List<Track>?;
    final preview = rows?.take(3).toList() ?? const <Track>[];
    final body = rows == null && recent.isLoading
        ? const MusicSkeletonRows(count: 3, rowHeight: 65)
        : rows == null
        ? TextButton(
            onPressed: () => ref.invalidate(provider),
            child: const Text('播放记录暂时无法读取，点击重试'),
          )
        : rows.isEmpty
        ? const Padding(
            padding: EdgeInsets.symmetric(vertical: 14),
            child: Text('还没有播放记录'),
          )
        : LayoutBuilder(
            builder: (context, bounds) {
              final children = [
                for (final track in preview)
                  QishuiTrackTile(track: track, compact: true),
              ];
              if (tiles && bounds.maxWidth >= 720) {
                return Row(
                  spacing: 12,
                  children: [
                    for (final item in children)
                      Expanded(child: QishuiDesktopCard(child: item)),
                  ],
                );
              }
              return Column(children: children);
            },
          );
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QishuiDesktopHeading(
          '最近播放',
          action: TextButton(onPressed: onOpen, child: const Text('查看全部')),
        ),
        body,
      ],
    );
    return tiles
        ? content
        : QishuiDesktopCard(padding: const EdgeInsets.all(16), child: content);
  }
}

/// This preview stays attached to the existing queue. Selecting a row skips
/// within the queue rather than replacing it with a new recommendation session.
class QishuiDesktopUpcoming extends ConsumerWidget {
  const QishuiDesktopUpcoming({super.key});

  Track? _qishuiTrack(Track? track) =>
      track?.source == TrackSource.qishui ? track : null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final handler = ref.read(audioHandlerProvider);
    final upcoming = ref.watch(upcomingQueueProvider).value ?? const [];
    final tracks = [
      for (final item in upcoming) ?_qishuiTrack(handler.trackForId(item.id)),
    ];
    return QishuiDesktopCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const QishuiDesktopHeading('接下来播放'),
          if (tracks.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text('从推荐歌曲或听歌模式开始播放'),
            ),
          for (final track in tracks.take(3))
            QishuiTrackTile(
              track: track,
              compact: true,
              onOpen: () async {
                final queue = handler.queue.value;
                final index = queue.indexWhere((item) => item.id == track.id);
                if (index < 0) return;
                try {
                  await handler.skipToQueueItem(index);
                } on Object catch (error) {
                  if (context.mounted) showPlatformFailure(context, error);
                }
              },
            ),
        ],
      ),
    );
  }
}
