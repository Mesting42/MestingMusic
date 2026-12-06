import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleState;

/// Uses the Flutter target so existing Android widget tests can still exercise
/// mobile behavior when they run on a Windows development machine.
bool get isWindowsDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// An inactive Windows window can still be visible beside another app.
bool appWindowCanAnimate(AppLifecycleState? state) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    (isWindowsDesktop && state == AppLifecycleState.inactive);
