import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import 'music_glass_inputs.dart';

/// The video controller keeps playback ownership. During a drag only the
/// preview moves; one seek commits on release and restores the prior state.
class MusicVideoSlider extends StatefulWidget {
  const MusicVideoSlider(this.controller, {this.onArtwork = false, super.key});
  final VideoPlayerController controller;
  final bool onArtwork;

  @override
  State<MusicVideoSlider> createState() => _MusicVideoSliderState();
}

class _MusicVideoSliderState extends State<MusicVideoSlider> {
  double? _preview;
  bool _committing = false;

  @override
  void didUpdateWidget(covariant MusicVideoSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller == widget.controller) return;
    _preview = null;
    _committing = false;
  }

  Future<void> _seek(double milliseconds) async {
    final controller = widget.controller;
    setState(() {
      _preview = milliseconds;
      _committing = true;
    });
    try {
      // Keep the existing playing/paused state. A seek does not start media.
      await controller.seekTo(Duration(milliseconds: milliseconds.round()));
    } on Object {
      // The video page owns transport errors. Closing the route may dispose
      // its controller before a pending scrub completes.
    } finally {
      if (mounted && controller == widget.controller) {
        setState(() {
          _preview = null;
          _committing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.controller,
    builder: (context, video, _) {
      final scheme = Theme.of(context).colorScheme;
      final ink = widget.onArtwork ? Colors.white : scheme.primary;
      final length = video.duration.inMilliseconds;
      final maximum = length > 0 ? length.toDouble() : 1.0;
      final canSeek =
          video.isInitialized && !video.hasError && length > 0 && !_committing;
      final value = (_preview ?? video.position.inMilliseconds.toDouble())
          .clamp(0.0, maximum);
      final buffered = video.buffered.isEmpty
          ? 0.0
          : (video.buffered.last.end.inMilliseconds / maximum).clamp(0.0, 1.0);
      return SizedBox(
        height: 36,
        child: Stack(
          alignment: Alignment.center,
          children: [
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: LinearProgressIndicator(
                  value: buffered,
                  minHeight: 4,
                  color: ink.withValues(alpha: .27),
                  backgroundColor: Colors.transparent,
                ),
              ),
            ),
            Semantics(
              label: '视频进度',
              child: MusicSlider(
                absoluteScrub: true,
                value: value,
                max: maximum,
                padding: EdgeInsets.zero,
                activeColor: ink,
                inactiveColor: ink.withValues(alpha: .20),
                onChanged: canSeek
                    ? (value) => setState(() => _preview = value)
                    : null,
                onChangeEnd: canSeek ? _seek : null,
                semanticFormatterCallback: (value) =>
                    '已播放 ${(value / 1000).round()} 秒',
              ),
            ),
          ],
        ),
      );
    },
  );
}
