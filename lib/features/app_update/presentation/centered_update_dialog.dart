import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_glass_popover.dart';

/// Update presentation owns its route, never the download/install operation.
/// Keep the open lease until reverse motion has actually removed the route.
Future<void> showCenteredUpdateDialog(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final captured = InheritedTheme.capture(from: context, to: navigator.context);
  final reduced = MediaQuery.disableAnimationsOf(context);
  final route = RawDialogRoute<void>(
    barrierDismissible: dismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: .36),
    transitionDuration: reduced
        ? Duration.zero
        : const Duration(milliseconds: 240),
    // Live glass stays outside whole-dialog opacity. A short translation
    // avoids scaling/re-rasterizing the lens while preserving live sampling.
    transitionBuilder: (_, _, _, child) => child,
    pageBuilder: (dialog, animation, _) => captured.wrap(
      _UpdateDialogFrame(
        animation: animation,
        reduced: reduced,
        child: builder(dialog),
      ),
    ),
  );
  await navigator.push(route);
  await route.completed;
}

class _UpdateDialogFrame extends StatefulWidget {
  const _UpdateDialogFrame({
    required this.animation,
    required this.reduced,
    required this.child,
  });
  final Animation<double> animation;
  final bool reduced;
  final Widget child;
  @override
  State<_UpdateDialogFrame> createState() => _UpdateDialogFrameState();
}

class _UpdateDialogFrameState extends State<_UpdateDialogFrame> {
  late final CurvedAnimation _motion = CurvedAnimation(
    parent: widget.animation,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeOutCubic,
  );

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: LayoutBuilder(
      builder: (context, limits) => Center(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: widget.reduced ? Offset.zero : const Offset(0, .035),
              end: Offset.zero,
            ).animate(_motion),
            child: ConstrainedBox(
              key: const ValueKey('app-update-centered-dialog'),
              constraints: BoxConstraints(
                maxWidth: 520,
                maxHeight: limits.maxHeight * .86,
              ),
              child: BetaGlassMenuSurface(
                radius: 28,
                child: FadeTransition(
                  opacity: widget.reduced ? kAlwaysCompleteAnimation : _motion,
                  child: RepaintBoundary(child: widget.child),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
