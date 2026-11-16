import 'package:flutter/material.dart';
import 'beta_control_material.dart';

/// Caches only a short transition of a known uniform, opaque entry page.
///
/// The moving page is flattened once instead of re-rasterizing every button,
/// shadow and text line at a new screen position. This is deliberately opt-in:
/// live glass, video/platform views and ordinary music pages stay on their
/// existing renderer. The image belongs to SnapshotWidget and is released as
/// soon as neither route animation is moving; no screenshot is saved to disk.
class BetaEntryTransitionCache extends StatefulWidget {
  const BetaEntryTransitionCache({
    required this.child,
    this.cacheIncoming = true,
    this.enabled = true,
    super.key,
  });

  final Widget child;

  /// The first welcome must be able to reveal its asynchronously decoded
  /// illustration. Only its already-visible outgoing surface is cached.
  final bool cacheIncoming;
  final bool enabled;

  @override
  State<BetaEntryTransitionCache> createState() =>
      _BetaEntryTransitionCacheState();
}

class _BetaEntryTransitionCacheState extends State<BetaEntryTransitionCache> {
  static const _enabled = bool.fromEnvironment(
    'MESTING_ENTRY_TRANSITION_CACHE',
    defaultValue: true,
  );
  final _controller = SnapshotController();
  Animation<double>? _primary;
  Animation<double>? _secondary;
  ThemeData? _theme;
  bool _eligible = false;

  bool _moving(Animation<double>? animation) =>
      animation?.status == AnimationStatus.forward ||
      animation?.status == AnimationStatus.reverse;

  void _update([AnimationStatus? _]) {
    _controller.allowSnapshotting =
        _eligible &&
        ((widget.cacheIncoming && _moving(_primary)) || _moving(_secondary));
  }

  void _unbind() {
    _primary?.removeStatusListener(_update);
    _secondary?.removeStatusListener(_update);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Register an explicit Theme dependency as well as MediaQuery. Otherwise a
    // palette change can rebuild descendants while an old snapshot stays live.
    final theme = Theme.of(context);
    final themeChanged = _theme != theme;
    _theme = theme;
    final route = ModalRoute.of(context);
    if (_primary != route?.animation ||
        _secondary != route?.secondaryAnimation) {
      _unbind();
      _primary = route?.animation;
      _secondary = route?.secondaryAnimation;
      _primary?.addStatusListener(_update);
      _secondary?.addStatusListener(_update);
    }
    // Keyboard/viewport and theme changes must never display old geometry,
    // focus or colours from the beginning of an interrupted transition.
    _eligible =
        _enabled &&
        widget.enabled &&
        BetaControlMaterial.isUniformOf(context) &&
        !MediaQuery.disableAnimationsOf(context) &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    if (themeChanged || _controller.allowSnapshotting) _controller.clear();
    _update();
  }

  @override
  void didUpdateWidget(covariant BetaEntryTransitionCache oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled != widget.enabled) {
      _eligible =
          _enabled &&
          widget.enabled &&
          BetaControlMaterial.isUniformOf(context) &&
          !MediaQuery.disableAnimationsOf(context) &&
          MediaQuery.viewInsetsOf(context).bottom == 0;
    }
    _update();
  }

  @override
  void dispose() {
    _unbind();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SnapshotWidget(
    controller: _controller,
    mode: SnapshotMode.permissive,
    autoresize: true,
    child: widget.child,
  );
}
