import 'dart:async';
import 'package:flutter/gestures.dart' show GestureBinding;
import 'package:flutter/material.dart';

/// Shared interaction signal only. It owns no audio/network work and does not
/// request animation frames. Scenes own their clocks and visibility checks.
class ThemePackMotionScope extends InheritedWidget {
  const ThemePackMotionScope({
    required this.paused,
    required super.child,
    this.onScroll,
    super.key,
  });
  final ValueNotifier<bool> paused;
  final void Function(ScrollNotification)? onScroll;

  /// Retained tabs deliberately consume their scroll notifications. Relay the
  /// activity before consumption without changing existing chrome behavior.
  static void reportScroll(BuildContext context, ScrollNotification event) =>
      context
          .getInheritedWidgetOfExactType<ThemePackMotionScope>()
          ?.onScroll
          ?.call(event);
  static ValueNotifier<bool>? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ThemePackMotionScope>()
      ?.paused;
  @override
  bool updateShouldNotify(ThemePackMotionScope oldWidget) =>
      paused != oldWidget.paused;
}

class ThemePackInteractionBoundary extends StatefulWidget {
  const ThemePackInteractionBoundary({
    required this.child,
    this.switching = false,
    super.key,
  });
  final Widget child;
  final bool switching;
  @override
  State<ThemePackInteractionBoundary> createState() =>
      _ThemePackInteractionBoundaryState();
}

class _ThemePackInteractionBoundaryState
    extends State<ThemePackInteractionBoundary>
    with WidgetsBindingObserver {
  static const _quietDelay = Duration(milliseconds: 400);
  final _paused = ValueNotifier(false);
  final _pointers = <int>{};
  final _clock = GestureBinding.instance.samplingClock.stopwatch()..start();
  Timer? _settled;
  Duration _resumeAfter = Duration.zero;
  bool _scrolling = false, _background = false;
  void _publish() => _paused.value =
      widget.switching || _scrolling || _pointers.isNotEmpty || _background;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _background =
        WidgetsBinding.instance.lifecycleState != null &&
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
    _publish();
  }

  @override
  void didUpdateWidget(ThemePackInteractionBoundary oldWidget) {
    super.didUpdateWidget(oldWidget);
    _publish();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _background = state != AppLifecycleState.resumed;
    if (_background) _pointers.clear();
    _publish();
  }

  bool _scroll(ScrollNotification event) {
    if (event is ScrollStartNotification ||
        event is ScrollUpdateNotification ||
        event is OverscrollNotification ||
        event is ScrollEndNotification) {
      _quietPeriod();
    }
    return false;
  }

  void _quietPeriod() {
    // Also cover in-page lyric/cover transitions and release springs which
    // do not own a Navigator route. Keep one timer during sustained input
    // while still waiting the whole quiet period after the last event.
    _resumeAfter = _clock.elapsed + _quietDelay;
    if (!_scrolling) {
      _scrolling = true;
      _publish();
    }
    _settled ??= Timer(_quietDelay, _resumeWhenQuiet);
  }

  void _resumeWhenQuiet() {
    final remaining = _resumeAfter - _clock.elapsed;
    if (remaining > Duration.zero) {
      _settled = Timer(remaining, _resumeWhenQuiet);
      return;
    }
    _settled = null;
    _scrolling = false;
    _publish();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _settled?.cancel();
    _paused.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ThemePackMotionScope(
    paused: _paused,
    onScroll: _scroll,
    child: Listener(
      onPointerDown: (event) {
        _pointers.add(event.pointer);
        _publish();
      },
      onPointerUp: (event) {
        _pointers.remove(event.pointer);
        _quietPeriod();
      },
      onPointerCancel: (event) {
        _pointers.remove(event.pointer);
        _quietPeriod();
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _scroll,
        child: widget.child,
      ),
    ),
  );
}
