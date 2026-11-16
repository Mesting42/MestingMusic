import 'dart:async';

import 'package:flutter/material.dart';

import 'artwork_loading_motion.dart';

/// Only an enclosed surface's shared painter animates this slot. Outside an
/// artwork scope it is a static placeholder, useful on settings and reports.
class MusicSkeletonBlock extends StatelessWidget {
  const MusicSkeletonBlock({
    this.width,
    this.height,
    this.radius = 8,
    this.animated = true,
    super.key,
  });

  final double? width, height;
  final double radius;
  final bool animated;

  @override
  Widget build(BuildContext context) => ArtworkLoadingSlot(
    width: width,
    height: height,
    radius: radius,
    skeleton: true,
    allowSweep: animated,
  );
}

class MusicSkeletonRows extends StatelessWidget {
  const MusicSkeletonRows({
    required this.count,
    this.artwork = true,
    this.animated = true,
    this.rowHeight = 74,
    super.key,
  });
  final int count;
  final bool artwork, animated;
  final double rowHeight;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < count; i++)
        SizedBox(
          height: rowHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(
              children: [
                if (artwork) ...[
                  MusicSkeletonBlock(
                    width: 52,
                    height: 52,
                    radius: 10,
                    animated: animated,
                  ),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FractionallySizedBox(
                          widthFactor: i.isEven ? .66 : .53,
                          child: MusicSkeletonBlock(
                            height: 14,
                            animated: animated,
                          ),
                        ),
                        const SizedBox(height: 8),
                        FractionallySizedBox(
                          widthFactor: .36,
                          child: MusicSkeletonBlock(
                            height: 10,
                            animated: animated,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    ],
  );
}

class MusicSkeletonCovers extends StatelessWidget {
  const MusicSkeletonCovers({this.width = 170, this.height = 248, super.key});
  final double width, height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: 3,
      separatorBuilder: (_, _) => const SizedBox(width: 14),
      itemBuilder: (_, _) => SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MusicSkeletonBlock(width: width, height: width, radius: 22),
            const SizedBox(height: 10),
            const MusicSkeletonBlock(width: 124, height: 16),
            const SizedBox(height: 7),
            const MusicSkeletonBlock(width: 96, height: 13),
          ],
        ),
      ),
    ),
  );
}

/// A slow request gets an explicit retry. If the original request resolves
/// later, the caller's normal data branch replaces either presentation.
class MusicSkeletonLoading extends StatefulWidget {
  const MusicSkeletonLoading({
    required this.child,
    required this.label,
    required this.onRetry,
    super.key,
  });
  final Widget child;
  final String label;
  final VoidCallback onRetry;

  @override
  State<MusicSkeletonLoading> createState() => _MusicSkeletonLoadingState();
}

class _MusicSkeletonLoadingState extends State<MusicSkeletonLoading> {
  Timer? _timeout;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();
    _startTimeout();
  }

  void _startTimeout() {
    _timeout?.cancel();
    _timeout = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _timedOut = true);
    });
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _timedOut
      ? Center(
          child: TextButton(
            onPressed: () {
              setState(() => _timedOut = false);
              _startTimeout();
              widget.onRetry();
            },
            child: Text('${widget.label}加载超时，点击重试'),
          ),
        )
      : Semantics(
          label: '正在加载${widget.label}',
          child: ExcludeSemantics(child: widget.child),
        );
}
