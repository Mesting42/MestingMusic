import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Move to the light material while any presentation owns a motion lease.
/// Scrolling renews a separate lease through inertial updates. A menu may
/// finish while a page or scroll is still moving, so leases never share an end.
class GlassInteraction extends ValueNotifier<bool> {
  GlassInteraction() : super(false);

  static const quietPeriod = Duration(milliseconds: 96);
  static const _scroll = Object();
  static const _input = Object();
  final _owners = <Object>{};
  final _expirations = <Object, Timer>{};
  Timer? _quiet;
  bool _scheduled = false, _disposed = false;

  void setMoving(Object owner, bool moving) {
    if (_disposed) return;
    final changed = moving ? _owners.add(owner) : _owners.remove(owner);
    if (!changed) return;
    _quiet?.cancel();
    _quiet = null;
    if (_owners.isNotEmpty) {
      _publish();
    } else {
      _quiet = Timer(quietPeriod, () {
        _quiet = null;
        _publish();
      });
    }
  }

  /// Release a presentation whose own animation has confirmed its endpoint.
  ///
  /// A spring's completion already proves that this owner is stationary. An
  /// additional input quiet timer would postpone the real-glass restoration
  /// to a separate idle frame. Other owners still retain their own leases;
  /// scrolling and unconfirmed/disposed presentations use [setMoving] instead.
  void finishPresentation(Object owner) {
    if (_disposed || !_owners.remove(owner)) return;
    _expirations.remove(owner)?.cancel();
    _quiet?.cancel();
    _quiet = null;
    _publish();
  }

  /// Prime lighter glass before the first navigation frame. The actual
  /// animation takes over with its own lease, so cancelled taps self-expire.
  void expectMotion() {
    if (_disposed) return;
    setMoving(_input, true);
    _expireAfterQuiet(_input);
  }

  bool observeScroll(ScrollNotification notification) {
    if (_disposed) return false;
    // Nested carousels and vertical lists can have independent inertia.
    // The original and relayed notification carry the same scroll context.
    final owner = notification.context ?? _scroll;
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      setMoving(owner, true);
    } else if (notification is! ScrollEndNotification ||
        !_owners.contains(owner)) {
      return false;
    }
    // Keep the lease through short pauses between opposite swipes. The
    // normal quiet period follows its release, so the renderer restores
    // once the scroll has been quiet for roughly 190 ms.
    _expireAfterQuiet(owner);
    return false;
  }

  void _expireAfterQuiet(Object owner) {
    _expirations.remove(owner)?.cancel();
    _expirations[owner] = Timer(quietPeriod, () {
      _expirations.remove(owner);
      setMoving(owner, false);
    });
  }

  void _publish() {
    if (_disposed) return;
    // Navigation can retarget during layout/build. Notify optical surfaces
    // together at the frame boundary instead of marking an ancestor dirty.
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      if (_scheduled) return;
      _scheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _scheduled = false;
        _publish();
      });
      return;
    }
    value = _owners.isNotEmpty || _quiet != null;
  }

  @override
  void dispose() {
    _disposed = true;
    _quiet?.cancel();
    for (final expiry in _expirations.values) {
      expiry.cancel();
    }
    _expirations.clear();
    super.dispose();
  }
}

/// The controller is stable across frames. Descendant navigation only reads
/// it when connecting an animation, and never subscribes to optical updates.
class GlassInteractionScope extends InheritedWidget {
  const GlassInteractionScope({
    required this.controller,
    required super.child,
    super.key,
  });

  final GlassInteraction? controller;

  static GlassInteraction? of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<GlassInteractionScope>()
      ?.controller;

  @override
  bool updateShouldNotify(GlassInteractionScope oldWidget) =>
      oldWidget.controller != controller;
}

/// Entry, interactive back and reverse all use the actual route animation.
class GlassTransitionActivity extends StatefulWidget {
  const GlassTransitionActivity({
    required this.animation,
    required this.child,
    this.finishAtEndpoint = false,
    this.finishAtDismissal = false,
    super.key,
  });

  final Animation<double> animation;
  final Widget child;

  /// Only presentations verified to benefit opt in. Ordinary page bursts
  /// keep the shared quiet policy to avoid repeatedly restoring live lenses.
  final bool finishAtEndpoint;

  /// Opt in when the outgoing surface can restore live glass at the confirmed
  /// dismissal. Opening and cancelled dismissals retain the quiet period.
  final bool finishAtDismissal;

  @override
  State<GlassTransitionActivity> createState() =>
      _GlassTransitionActivityState();
}

class _GlassTransitionActivityState extends State<GlassTransitionActivity> {
  GlassInteraction? _interaction;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = GlassInteractionScope.of(context);
    if (next == _interaction) return;
    if (_interaction != null) {
      widget.animation.removeStatusListener(_report);
      _interaction!.setMoving(this, false);
    }
    _interaction = next;
    if (next != null) {
      widget.animation.addStatusListener(_report);
      _report(widget.animation.status);
    }
  }

  @override
  void didUpdateWidget(covariant GlassTransitionActivity oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_interaction == null ||
        oldWidget.animation == widget.animation &&
            oldWidget.finishAtEndpoint == widget.finishAtEndpoint &&
            oldWidget.finishAtDismissal == widget.finishAtDismissal) {
      return;
    }
    oldWidget.animation.removeStatusListener(_report);
    widget.animation.addStatusListener(_report);
    _report(widget.animation.status);
  }

  void _report(AnimationStatus status) {
    if (status.isAnimating) {
      _interaction?.setMoving(this, true);
    } else if (widget.finishAtEndpoint ||
        widget.finishAtDismissal && status == AnimationStatus.dismissed) {
      // Release only this route's lease at the confirmed animation endpoint.
      // Other presentations and scrolling retain their own leases.
      _interaction?.finishPresentation(this);
    } else {
      _interaction?.setMoving(this, false);
    }
  }

  @override
  void dispose() {
    if (_interaction != null) {
      widget.animation.removeStatusListener(_report);
      _interaction!.setMoving(this, false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
