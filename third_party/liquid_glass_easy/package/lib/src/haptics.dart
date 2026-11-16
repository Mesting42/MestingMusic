import 'package:flutter/services.dart';

/// Optional host policy for every component haptic. The default preserves the
/// upstream timing and platform patterns. A host can own opt-out/coalescing
/// without intercepting platform channels or altering the optical renderer.
abstract final class LiquidGlassHaptics {
  static Future<void> Function()? onFeedback;

  static Future<void> lightImpact() =>
      onFeedback?.call() ?? HapticFeedback.lightImpact();
  static Future<void> mediumImpact() =>
      onFeedback?.call() ?? HapticFeedback.mediumImpact();
  static Future<void> selectionClick() =>
      onFeedback?.call() ?? HapticFeedback.selectionClick();
  static Future<void> heavyImpact() =>
      onFeedback?.call() ?? HapticFeedback.heavyImpact();
  static Future<void> vibrate() =>
      onFeedback?.call() ?? HapticFeedback.vibrate();
}
