import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/semantics.dart';
import '../../core/haptics/app_haptics.dart';

/// A single trailing action follows the finger, then settles with its release
/// velocity. Revealing an action never deletes data; the owner confirms it.
class AppleSwipeDelete extends StatefulWidget {
  const AppleSwipeDelete({
    required this.child,
    required this.onDelete,
    super.key,
  });
  final Widget child;
  final Future<void> Function() onDelete;
  @override
  State<AppleSwipeDelete> createState() => _AppleSwipeDeleteState();
}

class _AppleSwipeDeleteState extends State<AppleSwipeDelete>
    with SingleTickerProviderStateMixin {
  static const _extent = 88.0;
  late final _position = AnimationController.unbounded(vsync: this);
  bool _busy = false;
  bool _announced = false;
  double _drag = 0;

  void _settle(double target, double velocity) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _position.value = target;
      return;
    }
    unawaited(
      _position
          .animateWith(
            SpringSimulation(
              const SpringDescription(mass: 1, stiffness: 430, damping: 42),
              _position.value,
              target,
              velocity,
            ),
          )
          .orCancel
          .catchError((Object _) {}),
    );
  }

  Future<void> _delete() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.onDelete();
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _settle(0, 0);
      }
    }
  }

  @override
  void dispose() {
    _position.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Semantics(
    customSemanticsActions: {const CustomSemanticsAction(label: '删除'): _delete},
    child: GestureDetector(
      onHorizontalDragStart: _busy
          ? null
          : (_) {
              _position.stop();
              _drag = _position.value;
              _announced = _drag >= _extent / 2;
            },
      onHorizontalDragUpdate: _busy
          ? null
          : (details) {
              _drag = (_drag - details.delta.dx).clamp(0, _extent + 160);
              final extra = (_drag - _extent).clamp(0, 160.0);
              _position.value = _drag <= _extent
                  ? _drag
                  : _extent + extra * 32 / (extra + 64);
              if (!_announced && _drag >= _extent / 2) {
                _announced = true;
                appHaptic(context, AppHapticEvent.selection);
              }
            },
      onHorizontalDragEnd: _busy
          ? null
          : (details) {
              final velocity = -(details.primaryVelocity ?? 0);
              final projected = _position.value + velocity * .12;
              _settle(projected >= _extent / 2 ? _extent : 0, velocity);
            },
      onHorizontalDragCancel: () => _settle(0, 0),
      child: AnimatedBuilder(
        animation: _position,
        child: widget.child,
        builder: (context, child) => ClipRect(
          child: Stack(
            children: [
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.centerRight,
                      widthFactor: (_position.value / _extent).clamp(0, 1),
                      heightFactor: 1,
                      child: SizedBox(
                        width: _extent,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(4, 6, 10, 6),
                          child: ExcludeSemantics(
                            excluding: _position.value < 12,
                            child: IgnorePointer(
                              ignoring: _position.value < 12,
                              child: CupertinoButton(
                                color: CupertinoColors.systemRed,
                                borderRadius: BorderRadius.circular(16),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 10,
                                ),
                                onPressed: _busy ? null : _delete,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      CupertinoIcons.delete,
                                      color: Colors.white,
                                      size: 22,
                                    ),
                                    SizedBox(height: 4),
                                    Text(
                                      '删除',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontFamily: Theme.of(
                                          context,
                                        ).textTheme.labelSmall?.fontFamily,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Transform.translate(
                offset: Offset(
                  -_position.value.clamp(0, _extent + 32).toDouble(),
                  0,
                ),
                child: child,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
