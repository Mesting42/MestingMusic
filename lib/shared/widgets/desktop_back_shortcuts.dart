import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Collection and detail headers share a single visible back action with the
/// desktop shell. A page outside that shell continues to supply its own.
class DesktopShellBack extends InheritedWidget {
  const DesktopShellBack({
    required this.visible,
    required super.child,
    super.key,
  });

  final bool visible;

  static bool isVisibleOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesktopShellBack>()?.visible ??
      false;

  @override
  bool updateShouldNotify(DesktopShellBack oldWidget) =>
      visible != oldWidget.visible;
}

/// Binds back inside the current desktop route, leaving menus and dialogs
/// pushed on its Navigator free to handle Escape with their own focus scope.
class DesktopBackShortcuts extends StatelessWidget {
  const DesktopBackShortcuts({
    required this.onBack,
    this.onEscape,
    this.onFind,
    required this.child,
    super.key,
  });

  final VoidCallback onBack;
  final VoidCallback? onEscape;
  final VoidCallback? onFind;
  final Widget child;

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(
        LogicalKeyboardKey.arrowLeft,
        alt: true,
        includeRepeats: false,
      ): onBack,
      const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
          ?onEscape,
      const SingleActivator(LogicalKeyboardKey.keyF, control: true): ?onFind,
    },
    child: Focus(autofocus: true, skipTraversal: true, child: child),
  );
}
