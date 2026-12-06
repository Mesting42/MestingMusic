import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassRendererScope, GlassAccessibilityScope;

import '../../core/persistence/app_preferences.dart';
import '../../core/platform/windows_desktop.dart';
import 'glass_interaction.dart';

enum GlassRenderingMode {
  performance('performance', '性能版', '优先流畅，使用静态底色与阴影'),
  fullGlass('fullGlass', '完整玻璃效果版', '实时模糊、折射与液态融合效果'),
  adaptive('adaptive', '动态性能模式', '操作时减轻玻璃渲染，稳定后恢复完整效果');

  const GlassRenderingMode(this.id, this.label, this.description);
  final String id, label, description;

  static GlassRenderingMode fromSaved(String? value) =>
      values.firstWhere((mode) => mode.id == value, orElse: () => performance);
}

const glassRenderingModePreferenceKey = 'glass_rendering_mode';

/// Presentation preference shared by all routes, independent of music accounts.
/// Serial writes keep rapid selections ordered. A failed write leaves the last
/// saved mode active, and the caller can show the existing settings error UI.
class GlassRenderingModeController extends Notifier<GlassRenderingMode> {
  Future<void> _writes = Future<void>.value();
  bool _active = true;

  @override
  GlassRenderingMode build() {
    _active = true;
    ref.onDispose(() => _active = false);
    // Windows always uses full glass, including upgrades from saved adaptive
    // and performance choices. The same identifiers still resolve on mobile.
    if (isWindowsDesktop) return GlassRenderingMode.fullGlass;
    return GlassRenderingMode.fromSaved(
      ref
          .watch(sharedPreferencesProvider)
          .getString(glassRenderingModePreferenceKey),
    );
  }

  Future<void> select(GlassRenderingMode mode) {
    if (isWindowsDesktop) return Future<void>.value();
    final preferences = ref.read(sharedPreferencesProvider);
    final operation = _writes.then((_) async {
      final saved = await preferences.setString(
        glassRenderingModePreferenceKey,
        mode.id,
      );
      if (!saved) throw StateError('玻璃效果模式未保存');
      if (_active) state = mode;
    });
    // A later explicit selection can proceed after a failed save. Return the
    // original operation so its own caller still receives that failure.
    _writes = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return operation;
  }
}

final glassRenderingModeProvider =
    NotifierProvider<GlassRenderingModeController, GlassRenderingMode>(
      GlassRenderingModeController.new,
    );

/// Renderers subscribe to a small inherited value, without owning persistence.
/// The scope also supports isolated components and host-rendered verification.
class GlassRenderingModeScope extends InheritedWidget {
  const GlassRenderingModeScope({
    required this.mode,
    required super.child,
    super.key,
  });
  final GlassRenderingMode mode;

  static GlassRenderingMode of(BuildContext context) {
    if (isWindowsDesktop) return GlassRenderingMode.fullGlass;
    return context
            .dependOnInheritedWidgetOfExactType<GlassRenderingModeScope>()
            ?.mode ??
        GlassRenderingMode.performance;
  }

  @override
  bool updateShouldNotify(GlassRenderingModeScope oldWidget) =>
      mode != oldWidget.mode;
}

/// Mount above MaterialApp's Navigator so existing pages, popup routes and entry
/// overlays observe the same saved mode while retaining their current state.
class GlassRenderingPreferences extends ConsumerStatefulWidget {
  const GlassRenderingPreferences({required this.child, super.key});
  final Widget child;

  @override
  ConsumerState<GlassRenderingPreferences> createState() =>
      _GlassRenderingPreferencesState();
}

class _GlassRenderingPreferencesState
    extends ConsumerState<GlassRenderingPreferences> {
  final _interaction = GlassInteraction();

  @override
  void dispose() {
    _interaction.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(glassRenderingModeProvider);
    final activity = mode == GlassRenderingMode.adaptive ? _interaction : null;
    return GlassRenderingModeScope(
      mode: mode,
      child: GlassRendererScope(
        performance: mode == GlassRenderingMode.performance,
        interaction: activity,
        child: GlassInteractionScope(
          controller: activity,
          child: NotificationListener<ScrollNotification>(
            onNotification: activity?.observeScroll,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// Keeps the operating system's motion preference separate from performance
/// mode. Ordinary decorations/controls use MediaQuery's inexpensive path;
/// the two explicitly requested player transitions retain a short animation.
class GlassMotionPreferences extends StatelessWidget {
  const GlassMotionPreferences({required this.child, super.key});
  final Widget child;

  /// A rendering budget changes glass optics, never the selected style's
  /// identity. Vinyl, PCM rhythm and IP animations retain their own visibility,
  /// playback and lifecycle gates in both modes. Only the OS can opt out here.
  static bool decorationsDisabledOf(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final performance =
        GlassRenderingModeScope.of(context) == GlassRenderingMode.performance;
    // Easy's native controls create their own small views. The engine-level
    // switch stops those views too; a per-lens Lite style alone cannot stop a
    // controller from requesting captures. Skia controls use Lite by default;
    // the Windows playback dock supplies its own bounded refraction source.
    easy.LiquidGlassEngine.liteGlassOnImpeller = performance;
    easy.LiquidGlassEngine.liteGlassOnSkia = true;
    return PlayerMotionPolicy(
      systemDisabled: media.disableAnimations,
      performance: performance,
      child: MediaQuery(
        data: media.copyWith(disableAnimations: media.disableAnimations),
        child: GlassAccessibilityScope(child: child),
      ),
    );
  }
}

class PlayerMotionPolicy extends InheritedWidget {
  const PlayerMotionPolicy({
    required this.systemDisabled,
    required this.performance,
    required super.child,
    super.key,
  });
  final bool systemDisabled, performance;

  static PlayerMotionPolicy? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerMotionPolicy>();

  static bool disabledOf(BuildContext context) =>
      maybeOf(context)?.systemDisabled ??
      MediaQuery.disableAnimationsOf(context);

  static Duration durationOf(BuildContext context, Duration full) {
    if (disabledOf(context)) return Duration.zero;
    return maybeOf(context)?.performance == true
        ? const Duration(milliseconds: 180)
        : full;
  }

  @override
  bool updateShouldNotify(PlayerMotionPolicy oldWidget) =>
      systemDisabled != oldWidget.systemDisabled ||
      performance != oldWidget.performance;
}
