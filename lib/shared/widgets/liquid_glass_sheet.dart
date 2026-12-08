import 'music_glass_material.dart';
import '../../features/themes/glass_rendering_mode.dart';

import 'package:flutter/material.dart';
import '../../app/windows/desktop_glass.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassMotionMaterial;
import '../../features/themes/glass_interaction.dart';

import '../../core/platform/distribution_channel.dart';
import '../../core/platform/windows_desktop.dart';
import '../../features/themes/music_theme_tokens.dart';
import '../layout/adaptive_layout.dart';
import 'beta_content_insets.dart';
import 'beta_glass_rendering.dart';

const liquidGlassSheetSurfaceKey = ValueKey<String>(
  'liquid-glass-sheet-surface',
);
const liquidGlassSidePanelSurfaceKey = ValueKey<String>(
  'liquid-glass-side-panel-surface',
);
const liquidGlassSurfaceBodyKey = ValueKey<String>('liquid-glass-surface-body');

Future<T?> showLiquidGlassBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = false,
  bool isScrollControlled = false,
  bool useSafeArea = false,
  bool isDismissible = true,
  bool desktopCloseButton = true,
  double desktopMaxWidth = 680,
  bool desktopDenseGlass = false,
  bool desktopQueueMotion = false,
  bool enableDrag = true,
  bool? showDragHandle,
  bool showTopHighlight = true,
  bool showShadow = true,
  bool showDecorativeGlow = true,
  bool retainInteractiveContent = false,
  double blurSigma = 24,
  BorderRadius? borderRadius,
  Color? surfaceColor,
  Color Function(BuildContext context)? surfaceColorBuilder,
  Color? barrierColor,
  ThemeData Function(BuildContext context)? themeBuilder,
  AnimationStyle? sheetAnimationStyle,
  bool waitForExit = false,
  // Some retained-tab drawers sit above the persistent music controls.
  // Apply the shell's current clearance outside the visible sheet surface.
  bool aboveMusicChrome = false,
  bool followKeyboard = false,
  bool essentialPlayerTransition = false,
  // Exposes only this installed route, allowing an owning operation to remove
  // its own sheet after cancellation without popping an unrelated page.
  ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
}) async {
  assert(surfaceColor == null || surfaceColorBuilder == null);
  final dark = Theme.of(context).brightness == Brightness.dark;
  final viewportWidth = MediaQuery.sizeOf(context).width;
  final wideSheet = viewportWidth >= MestingAdaptiveBreakpoints.medium
      ? BoxConstraints(
          maxWidth: (viewportWidth - 48).clamp(0.0, 720.0).toDouble(),
        )
      : null;
  final performance =
      DistributionChannel.isBeta && BetaGlassRendering.performanceOf(context);
  final style = performance
      ? AnimationStyle(
          duration: essentialPlayerTransition
              ? PlayerMotionPolicy.durationOf(
                  context,
                  const Duration(milliseconds: 180),
                )
              : Duration.zero,
          reverseDuration: essentialPlayerTransition
              ? PlayerMotionPolicy.durationOf(
                  context,
                  const Duration(milliseconds: 140),
                )
              : Duration.zero,
        )
      : sheetAnimationStyle ??
            const AnimationStyle(
              duration: Duration(milliseconds: 320),
              reverseDuration: Duration(milliseconds: 240),
            );
  // Actions that open another page can wait for this actual sheet's exit,
  // avoiding two simultaneous full glass surfaces during the hand-off. Other
  // callers retain showModalBottomSheet's established result timing.
  // A root-Navigator route sits outside the page's secondary music layout.
  // Retain the measured clearance from that layout when the overlay itself
  // cannot inherit the publisher. Nested routes can still read live insets.
  final sourceChromeBottom = aboveMusicChrome
      ? BetaContentInsets.bottomOf(context)
      : 0.0;
  final navigator = Navigator.of(context, rootNavigator: useRootNavigator);
  final localizations = MaterialLocalizations.of(context);
  if (isWindowsDesktop) {
    // Keep the existing operation and route result contracts. Desktop uses a
    // centered dialog with a visible close action and bounded content height.
    final route = DialogRoute<T>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      barrierDismissible: isDismissible,
      animationStyle: desktopQueueMotion
          ? AnimationStyle(
              duration: PlayerMotionPolicy.durationOf(
                context,
                const Duration(milliseconds: 255),
              ),
              reverseDuration: PlayerMotionPolicy.durationOf(
                context,
                const Duration(milliseconds: 195),
              ),
            )
          : sheetAnimationStyle,
      barrierColor: barrierColor ?? Colors.black54,
      builder: (dialogContext) {
        final theme =
            themeBuilder?.call(dialogContext) ?? Theme.of(dialogContext);
        final content = Dialog(
          clipBehavior: Clip.antiAlias,
          backgroundColor: Colors.transparent,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 18,
            vertical: 24,
          ),
          child: DesktopGlass(
            radius: 18,
            dense: desktopDenseGlass,
            edgeHighlight: desktopDenseGlass,
            tint: theme.colorScheme.surfaceContainerHigh,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: desktopMaxWidth,
                maxHeight: MediaQuery.sizeOf(dialogContext).height * .82,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isDismissible && desktopCloseButton)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 10, 12, 4),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: IconButton(
                          tooltip: '关闭',
                          onPressed: () => navigator.maybePop(),
                          icon: const Icon(Icons.close_rounded, size: 20),
                        ),
                      ),
                    ),
                  Flexible(child: Builder(builder: builder)),
                ],
              ),
            ),
          ),
        );
        final motion = ModalRoute.of(dialogContext)?.animation;
        // Only the queue menu borrows the right-hand direction of its trigger.
        // The route still owns the barrier fade, Escape and focus restoration.
        final animated =
            desktopQueueMotion &&
                motion != null &&
                !MediaQuery.disableAnimationsOf(dialogContext)
            ? SlideTransition(
                position: motion
                    .drive(CurveTween(curve: Curves.easeOutCubic))
                    .drive(
                      Tween(begin: const Offset(.045, .012), end: Offset.zero),
                    ),
                child: ScaleTransition(
                  alignment: Alignment.centerRight,
                  scale: motion
                      .drive(CurveTween(curve: Curves.easeOutCubic))
                      .drive(Tween(begin: .92, end: 1.0)),
                  child: content,
                ),
              )
            : content;
        return Theme(data: theme, child: animated);
      },
    );
    final pending = navigator.push(route);
    onRouteCreated?.call(route);
    final result = await pending;
    if (waitForExit) await route.completed;
    return result;
  }
  // Keep the framework helper's captured themes, dismissal semantics and
  // route-owned controller. The route reference also lets callers wait until
  // the closing overlay has really been removed, including interrupted entry.
  final route = ModalBottomSheetRoute<T>(
    capturedThemes: InheritedTheme.capture(
      from: context,
      to: navigator.context,
    ),
    barrierLabel: localizations.scrimLabel,
    barrierOnTapHint: localizations.scrimOnTapHint(
      localizations.bottomSheetLabel,
    ),
    isScrollControlled: isScrollControlled,
    useSafeArea: useSafeArea,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    elevation: 0,
    constraints: wideSheet,
    modalBarrierColor:
        barrierColor ?? Colors.black.withValues(alpha: dark ? 0.56 : 0.42),
    sheetAnimationStyle: style,
    builder: (sheetContext) {
      final chromeBottom =
          sheetContext
              .dependOnInheritedWidgetOfExactType<BetaContentInsets>()
              ?.bottom ??
          sourceChromeBottom;
      // A sliding sheet would filter a different area of the backdrop on
      // every frame. Keep its default gradient and rim with a denser tint.
      // Caller-owned colors and explicitly unfiltered sheets retain their look.
      final lightweightFrost =
          DistributionChannel.isBeta &&
          BetaGlassRendering.lightweightSheets &&
          BetaGlassRendering.performanceOf(sheetContext) &&
          blurSigma > 0 &&
          surfaceColor == null &&
          surfaceColorBuilder == null;
      final surface = GlassMotionMaterial(
        child: aboveMusicChrome
            ? Builder(builder: builder)
            : builder(sheetContext),
        builder: (context, quality, child) => LiquidGlassSurface(
          key: liquidGlassSheetSurfaceKey,
          borderRadius:
              borderRadius ??
              const BorderRadius.only(
                topLeft: Radius.circular(30),
                topRight: Radius.circular(30),
              ),
          showDragHandle: showDragHandle ?? false,
          showTopHighlight: showTopHighlight,
          showShadow: showShadow,
          showDecorativeGlow: showDecorativeGlow,
          retainInteractiveContent: retainInteractiveContent,
          blurSigma: blurSigma,
          lightweightFrost:
              lightweightFrost ||
              quality == 0 &&
                  blurSigma > 0 &&
                  surfaceColor == null &&
                  surfaceColorBuilder == null,
          surfaceColor: surfaceColor,
          surfaceColorBuilder: surfaceColorBuilder,
          child: child!,
        ),
      );
      // Application-owned sheets can opt out of a captured player palette.
      // Resolve inside the route so a system appearance change also updates
      // the glass surface, not just its foreground content.
      final animation = ModalRoute.of(sheetContext)?.animation;
      final movingSurface = animation == null
          ? surface
          : GlassTransitionActivity(animation: animation, child: surface);
      final themedSurface = themeBuilder == null
          ? movingSurface
          : Theme(data: themeBuilder(sheetContext), child: movingSurface);
      if (followKeyboard) {
        // The modal route's constraints do not account for the IME. Apply
        // the Android inset to the surface once so the composer stays visible.
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(sheetContext).bottom,
          ),
          child: themedSurface,
        );
      }
      if (!aboveMusicChrome) return themedSurface;
      return Padding(
        padding: EdgeInsets.only(bottom: chromeBottom),
        child: BetaContentInsets(bottom: chromeBottom, child: themedSurface),
      );
    },
  );
  final pending = navigator.push(route);
  onRouteCreated?.call(route);
  final result = await pending;
  if (waitForExit) await route.completed;
  return result;
}

class LiquidGlassSurface extends StatelessWidget {
  const LiquidGlassSurface({
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(30)),
    this.showDragHandle = false,
    this.showTopHighlight = true,
    this.showShadow = true,
    this.showDecorativeGlow = true,
    this.blurSigma = 24,
    this.lightweightFrost = false,
    this.retainInteractiveContent = false,
    this.surfaceColor,
    this.surfaceColorBuilder,
    super.key,
  }) : assert(surfaceColor == null || surfaceColorBuilder == null);

  final Widget child;
  final BorderRadius borderRadius;
  final bool showDragHandle;
  final bool showTopHighlight;
  final bool showShadow;
  final bool showDecorativeGlow;
  final double blurSigma;
  final bool lightweightFrost;
  final bool retainInteractiveContent;
  final Color? surfaceColor;
  final Color Function(BuildContext context)? surfaceColorBuilder;

  @override
  Widget build(BuildContext context) {
    final tokens = context.musicThemeTokens;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final resolvedSurfaceColor =
        surfaceColorBuilder?.call(context) ?? surfaceColor;

    final panel = showDragHandle
        ? Padding(padding: const EdgeInsets.only(top: 18), child: child)
        : child;
    // Retain text/buttons independently of the live backdrop in both motion
    // and rest. Moving a full-material sheet must not repaint its content.
    final content = RepaintBoundary(child: panel);
    if (isWindowsDesktop) {
      final radius = borderRadius.topLeft.x;
      final uniform = borderRadius == BorderRadius.circular(radius);
      return ClipRRect(
        borderRadius: borderRadius,
        child: DesktopGlass(
          radius: uniform ? radius : 0,
          tint: resolvedSurfaceColor,
          lens: blurSigma > 0 && !lightweightFrost,
          child: showDragHandle
              ? Stack(
                  children: [
                    content,
                    Align(
                      alignment: Alignment.topCenter,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 7),
                        child: Container(
                          width: 36,
                          height: 4,
                          decoration: BoxDecoration(
                            color: scheme.onSurfaceVariant.withValues(
                              alpha: .55,
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ),
                  ],
                )
              : content,
        ),
      );
    }
    final body = _LiquidGlassSurfaceBody(
      borderRadius: borderRadius,
      showDragHandle: showDragHandle,
      showTopHighlight: showTopHighlight,
      showDecorativeGlow: showDecorativeGlow,
      content: retainInteractiveContent ? const SizedBox.expand() : content,
      tokens: tokens,
      scheme: scheme,
      dark: dark,
      surfaceColor: resolvedSurfaceColor,
      lightweightFrost: lightweightFrost,
    );
    // Full-material filtering remains live through entry, reversal and drag.
    // Only the explicit performance mode selects the lighter material above.
    final material = blurSigma <= 0 || lightweightFrost
        ? body
        : MusicGlassMaterial(
            blurSigma: blurSigma,
            radius: borderRadius.topLeft.x,
            child: body,
          );

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: showShadow
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: dark ? 0.42 : 0.18),
                    blurRadius: 38,
                    offset: const Offset(0, -8),
                  ),
                  BoxShadow(
                    color: scheme.primary.withValues(alpha: dark ? 0.08 : 0.06),
                    blurRadius: 54,
                    spreadRadius: -12,
                    offset: const Offset(0, -14),
                  ),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: borderRadius,
          // Adaptive glass swaps the backdrop when scrolling begins. Layer the
          // interactive child alongside it so the active gesture survives.
          child: retainInteractiveContent
              ? Stack(
                  children: [
                    Positioned.fill(child: IgnorePointer(child: material)),
                    content,
                  ],
                )
              : material,
        ),
      ),
    );
  }
}

class _LiquidGlassSurfaceBody extends StatelessWidget {
  const _LiquidGlassSurfaceBody({
    required this.borderRadius,
    required this.showDragHandle,
    required this.showTopHighlight,
    required this.showDecorativeGlow,
    required this.content,
    required this.tokens,
    required this.scheme,
    required this.dark,
    required this.surfaceColor,
    required this.lightweightFrost,
  });

  final BorderRadius borderRadius;
  final bool showDragHandle;
  final bool showTopHighlight;
  final bool showDecorativeGlow;
  final Widget content;
  final MusicThemeTokens tokens;
  final ColorScheme scheme;
  final bool dark;
  final Color? surfaceColor;
  final bool lightweightFrost;

  @override
  Widget build(BuildContext context) {
    // The old blur included the dimmed page behind the sheet. Mix some of that
    // tone into the gradient while keeping underlying text from bleeding through.
    final glass = lightweightFrost && !dark
        ? Color.lerp(tokens.glass, scheme.scrim, .16)!
        : tokens.glass;
    final strongGlass = lightweightFrost && !dark
        ? Color.lerp(tokens.glassStrong, scheme.scrim, .18)!
        : tokens.glassStrong;
    const frostOpacity = .985;
    final body = Stack(
      children: [
        content,
        if (showDragHandle)
          Positioned(
            top: 8,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tokens.textMuted.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(99),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.white.withValues(
                          alpha: dark ? 0.09 : 0.34,
                        ),
                        blurRadius: 5,
                        offset: const Offset(0, -1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    return DecoratedBox(
      key: liquidGlassSurfaceBodyKey,
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        color: surfaceColor,
        // A bright top edge reads as an unintended white bar against the
        // dark app surfaces. Keep the subtle outline on the other edges,
        // while letting the sheet/card blend into its dark backdrop above.
        border: dark
            ? Border(
                left: BorderSide(
                  color: Colors.white.withValues(alpha: 0.15),
                  width: 0.8,
                ),
                right: BorderSide(
                  color: Colors.white.withValues(alpha: 0.15),
                  width: 0.8,
                ),
                bottom: BorderSide(
                  color: Colors.white.withValues(alpha: 0.15),
                  width: 0.8,
                ),
              )
            : Border.all(
                color: Colors.white.withValues(alpha: 0.48),
                width: 0.8,
              ),
        gradient: surfaceColor == null
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.alphaBlend(
                    Colors.white.withValues(
                      alpha: lightweightFrost ? 0.04 : (dark ? 0.07 : 0.28),
                    ),
                    strongGlass.withValues(
                      alpha: lightweightFrost
                          ? frostOpacity
                          : (dark ? 0.84 : 0.76),
                    ),
                  ),
                  glass.withValues(
                    alpha: lightweightFrost
                        ? frostOpacity
                        : (dark ? 0.78 : 0.68),
                  ),
                  Color.alphaBlend(
                    scheme.primary.withValues(alpha: dark ? 0.08 : 0.045),
                    strongGlass.withValues(
                      alpha: lightweightFrost
                          ? frostOpacity
                          : (dark ? 0.82 : 0.74),
                    ),
                  ),
                ],
                stops: const [0, 0.52, 1],
              )
            : null,
      ),
      child: showDecorativeGlow
          ? CustomPaint(
              foregroundPainter: _LiquidGlassSheetPainter(
                borderRadius: borderRadius,
                accent: scheme.primary,
                dark: dark,
                // The light-only top gleam preserves the clean separation on
                // white sheets without leaving a white stripe in dark mode.
                showTopHighlight: showTopHighlight && !dark,
              ),
              child: body,
            )
          : body,
    );
  }
}

class _LiquidGlassSheetPainter extends CustomPainter {
  const _LiquidGlassSheetPainter({
    required this.borderRadius,
    required this.accent,
    required this.dark,
    required this.showTopHighlight,
  });

  final BorderRadius borderRadius;
  final Color accent;
  final bool dark;
  final bool showTopHighlight;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final clipPath = Path()
      ..addRRect(borderRadius.resolve(TextDirection.ltr).toRRect(bounds));
    canvas.save();
    canvas.clipPath(clipPath);

    final glow = Paint()
      ..shader =
          RadialGradient(
            colors: [
              accent.withValues(alpha: dark ? 0.1 : 0.075),
              accent.withValues(alpha: 0),
            ],
          ).createShader(
            Rect.fromCircle(
              center: Offset(size.width * 0.83, size.height * 0.12),
              radius: size.width * 0.44,
            ),
          );
    canvas.drawCircle(
      Offset(size.width * 0.83, size.height * 0.12),
      size.width * 0.44,
      glow,
    );

    if (showTopHighlight) {
      final topHighlight = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..shader = LinearGradient(
          colors: [
            Colors.white.withValues(alpha: dark ? 0.34 : 0.82),
            Colors.white.withValues(alpha: dark ? 0.08 : 0.22),
            Colors.white.withValues(alpha: 0),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, 34));
      final topPath = Path()
        ..moveTo(30, 1)
        ..cubicTo(
          size.width * 0.28,
          0,
          size.width * 0.68,
          2.5,
          size.width - 24,
          0.8,
        );
      canvas.drawPath(topPath, topHighlight);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassSheetPainter oldDelegate) =>
      oldDelegate.borderRadius != borderRadius ||
      oldDelegate.accent != accent ||
      oldDelegate.dark != dark ||
      oldDelegate.showTopHighlight != showTopHighlight;
}
