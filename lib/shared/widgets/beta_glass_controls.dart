import '../../app/windows/desktop_glass.dart';
import '../../core/platform/windows_desktop.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../../features/experience/presentation/beta_bottom_bar.dart';
import '../../features/themes/beta_appearance.dart';
import '../../features/themes/theme_pack/theme_pack.dart';
import 'beta_glass_action.dart';
import 'beta_popover_anchor.dart';
import '../../core/haptics/app_haptics.dart';
import 'music_activity_indicator.dart';
import 'beta_control_material.dart';
import 'beta_glass_rendering.dart';
import '../../features/themes/music_typography.dart';

/// Floating controls share the navigation's optical material. Each surface
/// owns its layer: nesting glass would disable the child's refraction.
class BetaGlassButton extends StatelessWidget {
  const BetaGlassButton({
    required this.child,
    required this.onPressed,
    this.loading = false,
    this.interactionEnabled = true,
    this.hapticFeedback = true,
    this.label,
    this.height = 52,
    this.width,
    this.accent = false,
    this.blue = false,
    this.red = false,
    this.fontSize = MusicTypography.subheadlineSize,
    this.horizontalPadding = 18,
    this.embeddedInPill = false,
    this.borderRadius,
    this.overArtwork = false,
    this.brandColor,
    this.castShadow = true,
    this.themeSurface = false,
    this.navigationCircle = false,
    super.key,
  });
  final Widget child;
  final VoidCallback? onPressed;
  final bool loading, accent, blue, interactionEnabled, hapticFeedback;
  final bool red;
  final String? label;
  final double height;
  final double fontSize;
  final double horizontalPadding;
  final double? width;
  final double? borderRadius;

  /// A segmented action capsule provides one optical layer for its children.
  /// Standalone buttons retain their own layer and all existing press behavior.
  final bool embeddedInPill;
  final bool overArtwork;
  final Color? brandColor;
  final bool castShadow;
  final bool themeSurface;
  final bool navigationCircle;

  @override
  Widget build(BuildContext context) {
    final uniformBackdrop = BetaControlMaterial.isUniformOf(context);
    final scheme = Theme.of(context).colorScheme;
    final available = onPressed != null;
    final interactive = interactionEnabled && available && !loading;
    // Disabled controls own a complete foreground/material pair. The library's
    // generic 50% opacity fades the *whole* blue lens against the page, while
    // our white label used to stay white. Keep premium optics and render an
    // explicit neutral state instead; semantics, focus and hit testing below
    // remain genuinely disabled. A pending request keeps its original tint.
    final emphasized =
        (blue || red || brandColor != null) && (available || loading);
    final glass = emphasized
        ? brandColor != null
              ? betaBlueActionGlass.copyWith(glassColor: brandColor)
              : red
              ? betaBlueActionGlass.copyWith(
                  glassColor: BetaAppearance.playbackAction(
                    Theme.of(context).brightness,
                  ).withAlpha(242),
                )
              : betaBlueActionGlass
        : overArtwork
        ? betaNeutralActionGlass(context).copyWith(
            glassColor: const Color(0x5220242C),
            blur: 6,
            lightIntensity: .32,
            fresnelStrength: .24,
          )
        : themeSurface && hasBikiniTheme(context)
        ? betaNeutralActionGlass(
            context,
          ).copyWith(glassColor: scheme.primaryContainer.withAlpha(228))
        : betaNeutralActionGlass(context);
    final foreground = !available && !loading
        ? scheme.onSurfaceVariant
        : emphasized
        ? Colors.white
        : accent
        ? hasBikiniTheme(context)
              ? scheme.primary
              : BetaAppearance.accent(Theme.of(context).brightness)
        : scheme.onSurface;
    if (isWindowsDesktop) {
      final radius = borderRadius ?? height / 2;
      final dark = scheme.brightness == Brightness.dark;
      final fill = emphasized
          ? brandColor ??
                (red
                    ? BetaAppearance.playbackAction(scheme.brightness)
                    : desktopBlueActionColor)
          : navigationCircle
          ? (dark || overArtwork ? const Color(0xFF272B34) : Colors.white)
          : null;
      final tint =
          fill ??
          (overArtwork
              ? (dark ? const Color(0xAB20242C) : const Color(0xE2F3F6FB))
              : null);
      final desktopForeground = navigationCircle && overArtwork && available
          ? Colors.white
          : foreground;
      final button = SizedBox(
        height: height,
        width: width,
        child: TextButton(
          style: TextButton.styleFrom(
            foregroundColor: desktopForeground,
            disabledForegroundColor: desktopForeground,
            padding: EdgeInsets.symmetric(
              horizontal: width == height ? 0 : horizontalPadding,
            ),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius),
            ),
            textStyle: TextStyle(
              fontSize: fontSize,
              fontWeight: MusicTypography.bodyWeight,
            ),
          ),
          onPressed: interactive
              ? () {
                  if (hapticFeedback) {
                    appHaptic(
                      context,
                      emphasized
                          ? AppHapticEvent.impact
                          : AppHapticEvent.selection,
                    );
                  }
                  onPressed!();
                }
              : null,
          child: loading
              ? BetaActivityIndicator(
                  color: desktopForeground,
                  independent: true,
                )
              : IconTheme.merge(
                  data: IconThemeData(color: desktopForeground),
                  child: child,
                ),
        ),
      );
      return Semantics(
        label: label,
        child: BetaPopoverAnchor(
          radius: radius,
          surfaceTint: tint,
          foreground: Center(child: child),
          child: embeddedInPill
              ? button
              : fill != null
              ? Material(
                  color: fill,
                  elevation: navigationCircle && castShadow ? 3 : 0,
                  shadowColor: scheme.shadow.withValues(alpha: .38),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(radius),
                    side: MediaQuery.highContrastOf(context) && navigationCircle
                        ? BorderSide(color: scheme.outline)
                        : BorderSide.none,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: button,
                )
              : DesktopGlass(radius: radius, tint: tint, child: button),
        ),
      );
    }
    final surface = Semantics(
      button: true,
      label: label,
      enabled: interactive,
      // Blocking a sibling request is an interaction state, not a new optical
      // material. Keep the same glass layer instead of inserting disabled opacity.
      child: ExcludeFocus(
        excluding: !interactive,
        child: IgnorePointer(
          ignoring: !interactive,
          child: RepaintBoundary(
            child: GlassButton.custom(
              onTap: () {
                if (!interactionEnabled || loading || onPressed == null) return;
                if (hapticFeedback) {
                  appHaptic(
                    context,
                    blue || red || brandColor != null
                        ? AppHapticEvent.impact
                        : AppHapticEvent.selection,
                  );
                }
                onPressed!();
              },
              enabled: interactive,
              fadeWhenDisabled: false,
              excludeFromSemantics: true,
              canRequestFocus: interactive,
              height: height,
              width: width,
              useOwnLayer: !embeddedInPill,
              // A shared capsule owns the visible lens. Keep per-action
              // highlight, focus and spring without painting three inner pills.
              style: embeddedInPill
                  ? GlassButtonStyle.transparent
                  : GlassButtonStyle.filled,
              // Uniform surfaces retain the library's rim/tint and press
              // spring, but need no live refraction or background capture.
              quality: uniformBackdrop && !overArtwork
                  ? GlassQuality.minimal
                  : BetaGlassRendering.chromeOf(context),
              stretch: .12,
              // A ListView winning the gesture must cancel every button's press
              // sheen. Raw-pointer tracking would leave neutral glass darkened
              // (and blue glass washed out) for the remainder of a page drag.
              // Tap/keyboard inflation, refraction and highlight remain intact.
              persistPressOnDrag: false,
              ambientBaseLight: emphasized ? .06 : null,
              glowColor: emphasized
                  ? brandColor ??
                        (red
                            ? BetaAppearance.playbackAction(
                                Theme.of(context).brightness,
                              )
                            : const Color(0xFF6CA7FF))
                  : null,
              glowOpacity: emphasized ? .12 : null,
              settings: BetaGlassRendering.tune(
                context,
                castShadow ? glass : glass.copyWith(shadow: const []),
              ),
              shape: LiquidRoundedRectangle(
                borderRadius: borderRadius ?? height / 2,
              ),
              child: Padding(
                padding: width == height
                    ? EdgeInsets.zero
                    : EdgeInsets.symmetric(horizontal: horizontalPadding),
                child: loading
                    ? BetaActivityIndicator(
                        color: foreground,
                        independent: true,
                      )
                    : IconTheme.merge(
                        data: IconThemeData(color: foreground),
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            fontSize: fontSize,
                            fontWeight: MusicTypography.bodyWeight,
                            color: foreground,
                          ),
                          child: child,
                        ),
                      ),
              ),
            ),
          ),
        ),
      ),
    );
    return BetaPopoverAnchor(
      radius: borderRadius ?? height / 2,
      surfaceTint: BetaGlassRendering.tune(context, glass).glassColor,
      foreground: Center(
        child: Padding(
          padding: width == height
              ? EdgeInsets.zero
              : EdgeInsets.symmetric(horizontal: horizontalPadding),
          child: IconTheme.merge(
            data: IconThemeData(color: foreground),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                fontSize: fontSize,
                fontWeight: MusicTypography.bodyWeight,
                color: foreground,
              ),
              child: child,
            ),
          ),
        ),
      ),
      child: surface,
    );
  }
}

class BetaGlassBackButton extends StatelessWidget {
  const BetaGlassBackButton({
    this.onPressed,
    this.label = '返回',
    this.overArtwork = false,
    this.compact = false,
    super.key,
  });
  final VoidCallback? onPressed;
  final String label;
  final bool overArtwork, compact;
  @override
  Widget build(BuildContext context) => BetaGlassCircleButton(
    label: label,
    icon: Icon(
      Icons.arrow_back_ios_new_rounded,
      size: isWindowsDesktop ? 15 : (compact ? 16 : 19),
    ),
    dimension: isWindowsDesktop ? 34 : (compact ? 40 : 48),
    overArtwork: overArtwork,
    onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
  );
}

/// Use the same lens for both ends of a navigation row. Artwork headers pair
/// the graphite glass with white icons independently of the app color scheme.
class BetaGlassCircleButton extends StatelessWidget {
  const BetaGlassCircleButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.overArtwork = false,
    this.dimension = 48,
    super.key,
  });

  final String label;
  final Widget icon;
  final VoidCallback? onPressed;
  final bool overArtwork;
  final double dimension;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Center(
      widthFactor: 1,
      heightFactor: 1,
      child: SizedBox.square(
        dimension: dimension,
        child: BetaGlassButton(
          label: label,
          width: dimension,
          height: dimension,
          borderRadius: dimension / 2,
          themeSurface: true,
          overArtwork: overArtwork,
          navigationCircle: true,
          onPressed: onPressed,
          child: IconTheme.merge(
            data: IconThemeData(
              size: 22,
              color: overArtwork ? Colors.white : null,
              opacity: overArtwork && onPressed == null ? .55 : 1,
            ),
            child: icon,
          ),
        ),
      ),
    ),
  );
}

/// The segmented Cupertino spinner is also used by comment sending. Keeping
/// one wrapper makes sizing/semantics consistent across every waiting state.
class BetaActivityIndicator extends StatelessWidget {
  const BetaActivityIndicator({
    this.color,
    this.radius = 10,
    this.label = '正在加载',
    this.independent = false,
    super.key,
  });
  final Color? color;
  final double radius;
  final String label;
  final bool independent;
  @override
  Widget build(BuildContext context) => MusicActivityIndicator(
    label: label,
    color: color,
    radius: radius,
    independent: independent,
  );
}

class BetaGlassField extends StatelessWidget {
  const BetaGlassField({required this.child, super.key});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final field = Theme(
      data: Theme.of(context).copyWith(
        inputDecorationTheme: const InputDecorationTheme(
          filled: false,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          contentPadding: EdgeInsets.symmetric(horizontal: 20, vertical: 17),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: child,
      ),
    );
    if (isWindowsDesktop) return DesktopGlass(radius: 14, child: field);
    final uniform = BetaControlMaterial.isUniformOf(context);
    return RepaintBoundary(
      child: GlassContainer(
        useOwnLayer: true,
        quality: uniform
            ? GlassQuality.minimal
            : BetaGlassRendering.chromeOf(context),
        settings: uniform
            ? betaMusicPillGlass(context).copyWith(blur: 0)
            : betaMusicPillGlass(context),
        shape: const LiquidRoundedRectangle(borderRadius: 24),
        child: field,
      ),
    );
  }
}
