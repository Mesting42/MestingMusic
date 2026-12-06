import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../shared/widgets/liquid_glass_sheet.dart';
import '../../shared/widgets/beta_glass_rendering.dart';
import '../../core/platform/distribution_channel.dart';
import '../themes/glass_rendering_mode.dart';

/// One visual fraction drives the persistent stage and the framework sheet.
/// This is deliberately separate from playback/chat state and owns no timers.
class KugouRoomMotion extends ChangeNotifier {
  ValueListenable<double>? _source;
  bool _disposed = false;
  bool _dismissQueued = false;
  VoidCallback? _dismiss;
  final chatHeaderExtent = ValueNotifier<double>(196);
  double get value => _source?.value ?? 0;

  void _relay() => notifyListeners();

  void bind(ValueListenable<double> source, {VoidCallback? onDismiss}) {
    _source?.removeListener(_relay);
    _source = source..addListener(_relay);
    _dismiss = onDismiss;
    notifyListeners();
  }

  void unbind(ValueListenable<double> source) {
    if (_disposed || !identical(_source, source)) return;
    _source?.removeListener(_relay);
    _source = null;
    _dismiss = null;
    notifyListeners();
  }

  /// Account/room replacement can happen during build. Remove only this
  /// owned overlay after the frame, without popping a newer invitation route.
  void dismissAfterFrame() {
    if (_dismissQueued || _dismiss == null) return;
    _dismissQueued = true;
    final dismiss = _dismiss;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _dismissQueued = false;
      dismiss?.call();
    });
  }

  /// Geometry is measured by the stage without rebuilding its children. Publish it
  /// after the frame, never from layout/paint while a route could be building.
  void reportHeaderExtent(double extent) {
    if (_disposed || (chatHeaderExtent.value - extent).abs() < .5) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_disposed && (chatHeaderExtent.value - extent).abs() >= .5) {
        chatHeaderExtent.value = extent;
      }
    });
  }

  @override
  void dispose() {
    dismissAfterFrame();
    _disposed = true;
    _source?.removeListener(_relay);
    _source = null;
    _dismiss = null;
    chatHeaderExtent.dispose();
    super.dispose();
  }
}

/// Uses Flutter's modal route, focus/barrier semantics and BottomSheet drag
/// implementation, with Mesting's existing glass. Its transformed fraction is
/// exposed to the room instead of running a second, independent animation.
Future<void> showKugouRoomChat({
  required BuildContext context,
  required KugouRoomMotion motion,
  required WidgetBuilder builder,
}) async {
  final navigator = Navigator.of(context);
  final route = _KugouRoomChatRoute(
    motion: motion,
    builder: builder,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
    dismissLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    reduced: PlayerMotionPolicy.disabledOf(context),
    performance:
        DistributionChannel.isBeta && BetaGlassRendering.performanceOf(context),
  );
  motion.bind(route.progress, onDismiss: route.dismissOwned);
  try {
    await navigator.push(route);
    // Keep the original stage linked throughout the reverse transition.
    await route.completed;
  } finally {
    motion.unbind(route.progress);
  }
}

class _KugouRoomChatRoute extends PopupRoute<void> {
  _KugouRoomChatRoute({
    required this.motion,
    required this.builder,
    required this.themes,
    required this.dismissLabel,
    required this.reduced,
    required this.performance,
  });

  final KugouRoomMotion motion;
  final WidgetBuilder builder;
  final CapturedThemes themes;
  final String dismissLabel;
  final bool reduced;
  final bool performance;
  final progress = ValueNotifier<double>(0);
  late AnimationController _sheetController;
  ParametricCurve<double> _curve = Easing.legacyDecelerate;

  @override
  Duration get transitionDuration => Duration(
    milliseconds: reduced
        ? 120
        : performance
        ? 180
        : 320,
  );
  @override
  Duration get reverseTransitionDuration => Duration(
    milliseconds: reduced
        ? 100
        : performance
        ? 140
        : 240,
  );
  @override
  bool get barrierDismissible => true;
  @override
  Color get barrierColor => Colors.black.withValues(alpha: .04);
  @override
  String get barrierLabel => dismissLabel;

  void _updateProgress() {
    progress.value = _curve.transform(_sheetController.value).clamp(0.0, 1.0);
  }

  @override
  AnimationController createAnimationController() {
    _sheetController = super.createAnimationController();
    _sheetController.addListener(_updateProgress);
    return _sheetController;
  }

  void _close() {
    // A late drag callback must never pop a newer comments/invitation route.
    if (isCurrent) navigator?.pop();
  }

  void dismissOwned() {
    if (!isActive) return;
    if (isCurrent) {
      navigator?.pop();
    } else {
      navigator?.removeRoute(this);
    }
  }

  void _dragStart(DragStartDetails details) {
    // Retarget an interrupted entrance from the currently painted position.
    final current = progress.value;
    _sheetController.stop();
    _curve = Curves.linear;
    _sheetController.value = current;
  }

  void _dragEnd(DragEndDetails details, {required bool isClosing}) {
    // Same split curve as the framework's modal sheet: no jump when a drag
    // below the dismissal threshold is cancelled and the panel returns.
    _curve = Split(_sheetController.value, endCurve: Easing.legacyDecelerate);
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return themes.wrap(
      Builder(
        builder: (context) => AnimatedBuilder(
          animation: Listenable.merge([progress, motion.chatHeaderExtent]),
          child: SafeArea(top: false, child: Builder(builder: builder)),
          builder: (context, child) {
            final media = MediaQuery.of(context);
            final available = (media.size.height - media.viewInsets.bottom)
                .clamp(0.0, media.size.height);
            final desiredTop =
                media.padding.top + motion.chatHeaderExtent.value;
            // IME and split-screen get a bounded panel; only the message list
            // flexes, while the composer remains above the keyboard.
            final top = desiredTop.clamp(
              0.0,
              (available - 220).clamp(0.0, available),
            );
            final height = (available - top).clamp(0.0, available);
            return Semantics(
              scopesRoute: true,
              namesRoute: true,
              label: '一起听聊天',
              explicitChildNodes: true,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Positioned(
                    top: top,
                    left: 0,
                    right: 0,
                    height: height,
                    child: Transform.translate(
                      offset: Offset(
                        0,
                        reduced
                            ? 0
                            : (media.size.height - top) * (1 - progress.value),
                      ),
                      child: Opacity(
                        opacity: reduced ? progress.value : 1,
                        child: BottomSheet(
                          animationController: _sheetController,
                          onClosing: _close,
                          onDragStart: _dragStart,
                          onDragEnd: _dragEnd,
                          backgroundColor: Colors.transparent,
                          elevation: 0,
                          // The whole native sheet remains draggable; the visual
                          // handle stays inside Mesting's glass surface.
                          showDragHandle: false,
                          builder: (context) => LiquidGlassSurface(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(30),
                            ),
                            showDragHandle: true,
                            showShadow: false,
                            // The cover backdrop already supplies the color.
                            // Keep the glass and let that color show through.
                            surfaceColorBuilder: (context) {
                              final theme = Theme.of(context);
                              return theme.colorScheme.surface.withValues(
                                alpha: theme.brightness == Brightness.dark
                                    ? .43
                                    : .40,
                              );
                            },
                            lightweightFrost:
                                performance &&
                                BetaGlassRendering.lightweightSheets,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                child!,
                                Align(
                                  alignment: Alignment.topCenter,
                                  child: Semantics(
                                    key: const ValueKey(
                                      'kugou-room-chat-collapse',
                                    ),
                                    button: true,
                                    label: '收起一起听聊天',
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: _close,
                                      child: const SizedBox(
                                        width: 96,
                                        height: 36,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sheetController.removeListener(_updateProgress);
    // TransitionRoute owns and disposes the controller itself.
    progress.dispose();
    super.dispose();
  }
}
