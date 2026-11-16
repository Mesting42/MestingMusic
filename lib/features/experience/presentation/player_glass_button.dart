import '../../themes/theme_pack/theme_pack.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_glass_rendering.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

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
    super.key,
  });
  final IconData icon;
  final Color? foreground;
  final Color? glassTint;
  final bool menuMaterial;
  static const neutralGlassTint = Color(0x55FFFFFF);
  final String label;
  final VoidCallback onPressed;

  LiquidGlassSettings _settings(BuildContext context) {
    final pill = betaMusicPillGlass(context);
    if (menuMaterial) {
      final lite = BetaGlassRendering.performanceOf(context);
      return pill.copyWith(
        glassColor: BetaGlassMenuSurface.tint(
          Theme.of(context).brightness,
          lite: lite,
        ),
        blur: lite ? 0 : 2.5,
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
  Widget build(BuildContext context) => Semantics(
    label: label,
    button: true,
    child: Tooltip(
      message: label,
      child: RepaintBoundary(
        child: GlassButton.custom(
          onTap: onPressed,
          width: 48,
          height: 48,
          useOwnLayer: true,
          quality: BetaGlassRendering.chromeOf(context),
          shape: const LiquidOval(),
          settings: _settings(context),
          child: Icon(
            icon,
            color:
                foreground ??
                (hasBikiniTheme(context)
                    ? Theme.of(context).colorScheme.onSurface
                    : Colors.white),
            size: 24,
          ),
        ),
      ),
    ),
  );
}
