import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../themes/glass_rendering_mode.dart';
import 'player_content_transition.dart';

/// The transport is outside this stage. One artwork moves between its
/// measured cover slot and the header shared by lyrics and the queue.
class PlayerStageTransition extends StatefulWidget {
  const PlayerStageTransition({
    required this.surface,
    required this.coverActions,
    required this.coverMetadata,
    required this.detailMetadata,
    required this.artwork,
    this.smallArtwork,
    this.detail,
    super.key,
  });

  final PlayerSurface surface;
  final Widget coverActions, coverMetadata, detailMetadata, artwork;
  final Widget? smallArtwork, detail;

  @override
  State<PlayerStageTransition> createState() => _PlayerStageTransitionState();
}

class _PlayerStageTransitionState extends State<PlayerStageTransition>
    with SingleTickerProviderStateMixin {
  bool get _cover => widget.surface == PlayerSurface.cover;
  late final _motion = AnimationController(vsync: this, value: _cover ? 0 : 1)
    ..addStatusListener(_settled);
  late final _coverFade = _motion.drive(
    Tween<double>(begin: 1, end: 0).chain(
      CurveTween(curve: const Interval(0, .52, curve: Curves.easeOutCubic)),
    ),
  );
  late final _detailFade = _motion.drive(
    CurveTween(curve: const Interval(.30, 1, curve: Curves.easeOutCubic)),
  );
  late final _smallArtFade = _motion.drive(
    CurveTween(curve: const Interval(.55, .93)),
  );
  Widget? _lastDetail;
  PlayerSurface? _lastDetailSurface;

  void _settled(AnimationStatus status) {
    if (status != AnimationStatus.completed &&
        status != AnimationStatus.dismissed) {
      return;
    }
    if (mounted) {
      setState(() {
        if (status == AnimationStatus.dismissed && _cover) {
          _lastDetail = null;
          _lastDetailSurface = null;
        }
      });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (PlayerMotionPolicy.disabledOf(context)) _motion.value = _cover ? 0 : 1;
  }

  @override
  void didUpdateWidget(covariant PlayerStageTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasCover = oldWidget.surface == PlayerSurface.cover;
    if (_cover == wasCover) return;
    if (PlayerMotionPolicy.disabledOf(context)) {
      _motion.value = _cover ? 0 : 1;
      return;
    }
    final duration = PlayerMotionPolicy.durationOf(
      context,
      const Duration(milliseconds: 430),
    );
    // A reversal starts at the rectangle currently painted, including when
    // either button is pressed again before the first transition lands.
    if (_cover) {
      _motion.animateBack(
        0,
        duration: duration * _motion.value,
        curve: Curves.easeInOutCubic,
      );
    } else {
      _motion.animateTo(
        1,
        duration: duration * (1 - _motion.value),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  Widget _layer(
    Widget child,
    Animation<double> opacity, {
    required bool active,
  }) => IgnorePointer(
    ignoring: !active,
    child: ExcludeSemantics(
      excluding: !active,
      child: TickerMode(
        enabled: active,
        child: FadeTransition(opacity: opacity, child: child),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    if (!_cover) {
      _lastDetail = widget.detail;
      _lastDetailSurface = widget.surface;
    }
    final showCover = _cover || _motion.value < 1;
    final showDetail = !_cover || _motion.value > 0;
    final compactArt = widget.smallArtwork;
    final artwork = compactArt == null
        ? widget.artwork
        : Stack(
            fit: StackFit.expand,
            children: [
              if (showCover)
                FadeTransition(
                  opacity: ReverseAnimation(_smallArtFade),
                  child: widget.artwork,
                ),
              if (showDetail)
                FadeTransition(opacity: _smallArtFade, child: compactArt),
            ],
          );
    return ClipRect(
      child: CustomMultiChildLayout(
        delegate: _StageLayout(_motion),
        children: [
          if (_lastDetail != null && showDetail)
            LayoutId(
              id: _Slot.panel,
              child: _layer(
                PlayerContentTransition(
                  axis: Axis.vertical,
                  surface: _lastDetailSurface,
                  child: _lastDetail!,
                ),
                _detailFade,
                active: !_cover,
              ),
            ),
          if (showCover) ...[
            LayoutId(
              id: _Slot.actions,
              child: _layer(widget.coverActions, _coverFade, active: _cover),
            ),
            LayoutId(
              id: _Slot.coverMetadata,
              child: _layer(widget.coverMetadata, _coverFade, active: _cover),
            ),
          ],
          LayoutId(
            key: const ValueKey('player-shared-artwork'),
            id: _Slot.artwork,
            child: artwork,
          ),
          if (showDetail)
            LayoutId(
              id: _Slot.detailMetadata,
              child: _layer(
                widget.detailMetadata,
                _detailFade,
                active: !_cover,
              ),
            ),
        ],
      ),
    );
  }
}

enum _Slot { actions, coverMetadata, artwork, detailMetadata, panel }

class _StageLayout extends MultiChildLayoutDelegate {
  _StageLayout(this.motion) : super(relayout: motion);

  final Animation<double> motion;
  static const _left = 26.0, _smallCover = 48.0;

  @override
  void performLayout(Size size) {
    final t = motion.value;
    final fullWidth = BoxConstraints.tightFor(width: size.width);
    final top = hasChild(_Slot.actions)
        ? layoutChild(_Slot.actions, fullWidth).height
        : 0.0;
    final bottom = hasChild(_Slot.coverMetadata)
        ? layoutChild(_Slot.coverMetadata, fullWidth).height
        : 0.0;
    if (hasChild(_Slot.actions)) positionChild(_Slot.actions, Offset.zero);
    if (hasChild(_Slot.coverMetadata)) {
      positionChild(_Slot.coverMetadata, Offset(0, size.height - bottom));
    }

    final headingLeft = _left + _smallCover + 12;
    final heading = hasChild(_Slot.detailMetadata)
        ? layoutChild(
            _Slot.detailMetadata,
            BoxConstraints.tightFor(
              width: math.max(0.0, size.width - headingLeft - 18),
            ),
          ).height
        : 0.0;
    final headingHeight = math.max(_smallCover, heading);
    const headingTop = 8.0;
    if (hasChild(_Slot.detailMetadata)) {
      positionChild(
        _Slot.detailMetadata,
        Offset(headingLeft, headingTop + (headingHeight - heading) / 2),
      );
    }

    final coverSpace = math.max(0.0, size.height - top - bottom - 12);
    final coverSize = math.max(0.0, math.min(size.width - 44, coverSpace));
    final frame = Rect.lerp(
      Rect.fromLTWH(
        (size.width - coverSize) / 2,
        top + 4 + (coverSpace - coverSize) / 2,
        coverSize,
        coverSize,
      ),
      Rect.fromLTWH(
        _left,
        headingTop + (headingHeight - _smallCover) / 2,
        _smallCover,
        _smallCover,
      ),
      t,
    )!;
    layoutChild(_Slot.artwork, BoxConstraints.tight(frame.size));
    positionChild(_Slot.artwork, frame.topLeft);

    if (hasChild(_Slot.panel)) {
      final panelTop = headingTop + headingHeight + 10;
      layoutChild(
        _Slot.panel,
        BoxConstraints.tightFor(
          width: size.width,
          height: math.max(0.0, size.height - panelTop),
        ),
      );
      positionChild(_Slot.panel, Offset(0, panelTop + (1 - t) * 36));
    }
  }

  @override
  bool shouldRelayout(covariant _StageLayout oldDelegate) =>
      oldDelegate.motion != motion;
}
