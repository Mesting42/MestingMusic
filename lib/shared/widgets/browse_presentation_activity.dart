import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'beta_entrance_readiness.dart';
import 'beta_root_tab_viewport.dart';

/// Serializes optional feed refreshes between settled frames. Playback and
/// explicit refresh actions keep their own lifetimes and bypass this queue.
class BrowsePresentationActivity extends ChangeNotifier {
  final _pending = <VoidCallback>[];
  bool _visible = true,
      _scrolling = false,
      _scheduled = false,
      _disposed = false;
  Timer? _settle;

  bool get idle => _visible && !_scrolling;

  void setVisible(bool value) {
    if (_visible == value) return;
    _visible = value;
    _changed();
  }

  void scrolling(bool value) {
    _settle?.cancel();
    if (value) {
      if (_scrolling) return;
      _scrolling = true;
      _changed();
    } else {
      // A fast platform return commonly flows straight into a drag. Leave a
      // short quiet interval before publishing optional shelf replacements.
      _settle = Timer(const Duration(milliseconds: 96), () {
        _scrolling = false;
        _changed();
      });
    }
  }

  void enqueue(VoidCallback work) {
    if (_disposed) return;
    _pending.add(work);
    _schedule();
  }

  void _changed() {
    if (_disposed) return;
    notifyListeners();
    _schedule();
  }

  void _schedule() {
    if (_disposed || _scheduled || !idle || _pending.isEmpty) return;
    _scheduled = true;
    SchedulerBinding.instance.scheduleTask<void>(
      () {
        _scheduled = false;
        if (_disposed || !idle || _pending.isEmpty) return;
        _pending.removeAt(0)();
        if (_pending.isEmpty) return;
        // Several cache misses may finish synchronously. Yield a whole frame
        // before invalidating the next provider instead of cascading through all
        // first-screen sections in one microtask.
        WidgetsBinding.instance.addPostFrameCallback((_) => _schedule());
        WidgetsBinding.instance.ensureVisualUpdate();
      },
      Priority.idle,
      debugLabel: 'browse-shelf-refresh',
    );
  }

  @override
  void dispose() {
    _disposed = true;
    _settle?.cancel();
    _pending.clear();
    super.dispose();
  }
}

class BrowsePresentationBoundary extends StatefulWidget {
  const BrowsePresentationBoundary({
    required this.activity,
    required this.child,
    super.key,
  });
  final BrowsePresentationActivity activity;
  final Widget child;

  static BrowsePresentationActivity? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<_BrowseActivityScope>()
      ?.activity;

  @override
  State<BrowsePresentationBoundary> createState() =>
      _BrowsePresentationBoundaryState();
}

class _BrowsePresentationBoundaryState
    extends State<BrowsePresentationBoundary> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    widget.activity.setVisible(
      TickerMode.valuesOf(context).enabled &&
          BetaTabVisibility.settledOf(context) &&
          BetaEntranceReadiness.of(context),
    );
  }

  @override
  Widget build(BuildContext context) => _BrowseActivityScope(
    activity: widget.activity,
    child: NotificationListener<ScrollNotification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          widget.activity.scrolling(true);
        } else if (notification is ScrollEndNotification) {
          widget.activity.scrolling(false);
        }
        return false;
      },
      child: widget.child,
    ),
  );
}

class _BrowseActivityScope extends InheritedWidget {
  const _BrowseActivityScope({required this.activity, required super.child});
  final BrowsePresentationActivity activity;
  @override
  bool updateShouldNotify(_BrowseActivityScope oldWidget) =>
      activity != oldWidget.activity;
}
