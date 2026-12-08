import '../../themes/theme_pack/theme_pack.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_glass_rendering.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../../../app/windows/desktop_glass.dart';
import '../../../core/platform/windows_desktop.dart';

import 'beta_bottom_bar.dart';

/// Matching, stationary player lenses. Keeping the material in one component
/// prevents the dismiss and overflow controls from drifting between styles.
class PlayerGlassButton extends StatelessWidget {
  const PlayerGlassButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.foreground,
    this.glassTint,
    this.menuMaterial = false,
    this.shareBackdrop = false,
    super.key,
  }) : glyph = null;

  const PlayerGlassButton.custom({
    required Widget this.glyph,
    required this.label,
    required this.onPressed,
    this.glassTint,
    this.menuMaterial = false,
    this.shareBackdrop = false,
    super.key,
  }) : icon = null,
       foreground = null;

  final IconData? icon;
  final Widget? glyph;
  final Color? foreground;
  final Color? glassTint;
  final bool menuMaterial, shareBackdrop;
  static const neutralGlassTint = Color(0x55FFFFFF);
  static const landscapeGlassTint = Color(0x36FFFFFF);
  final String label;
  final VoidCallback onPressed;

  LiquidGlassSettings _settings(BuildContext context) {
    final pill = betaMusicPillGlass(context);
    final colors = Theme.of(context).colorScheme;
    if (hasBikiniTheme(context) && glassTint == null) {
      return pill.copyWith(glassColor: colors.primaryContainer.withAlpha(222));
    }
    if (menuMaterial) {
      final lite = BetaGlassRendering.performanceOf(context);
      return pill.copyWith(
        glassColor:
            glassTint ??
            BetaGlassMenuSurface.tint(
              Theme.of(context).brightness,
              lite: lite || MediaQuery.highContrastOf(context),
            ),
        blur: lite ? 0 : BetaGlassMenuSurface.backdropBlur,
        refractiveIndex: 1.08,
      );
    }
    return pill.copyWith(
      glassColor:
          glassTint ??
          (foreground == Colors.white
              ? const Color(0x602C2C2E)
              : neutralGlassTint),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visual =
        glyph ??
        Icon(
          icon,
          color:
              foreground ??
              (hasBikiniTheme(context)
                  ? Theme.of(context).colorScheme.onSurface
                  : Colors.white),
          size: 24,
        );
    if (isWindowsDesktop) {
      return DesktopGlass.playerControl(
        radius: 24,
        child: IconButton(
          tooltip: label,
          onPressed: onPressed,
          style: IconButton.styleFrom(
            backgroundColor: Colors.transparent,
            fixedSize: const Size.square(48),
            minimumSize: Size.zero,
            maximumSize: const Size.square(48),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            overlayColor: const Color(0x1AFFFFFF),
          ),
          icon: visual,
        ),
      );
    }
    final button = Semantics(
      label: label,
      button: true,
      child: Tooltip(
        message: label,
        child: RepaintBoundary(
          child: GlassButton.custom(
            onTap: onPressed,
            persistPressOnDrag: false,
            width: 48,
            height: 48,
            useOwnLayer: !shareBackdrop,
            quality: BetaGlassRendering.chromeOf(context),
            shape: const LiquidOval(),
            settings: _settings(context),
            child: visual,
          ),
        ),
      ),
    );
    return button;
  }
}
