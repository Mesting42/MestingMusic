import 'dart:math' as math;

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
    this.shareBackdrop = false,
    this.artworkHeader = false,
    this.compactDisc = false,
    super.key,
  }) : glyph = null;

  const PlayerGlassButton.custom({
    required Widget this.glyph,
    required this.label,
    required this.onPressed,
    this.glassTint,
    this.menuMaterial = false,
    this.shareBackdrop = false,
    this.artworkHeader = false,
    this.compactDisc = false,
    super.key,
  }) : icon = null,
       foreground = null;

  final IconData? icon;
  final Widget? glyph;
  final Color? foreground;
  final Color? glassTint;
  final bool menuMaterial, shareBackdrop, artworkHeader;
  final bool compactDisc;

  /// The glass button grows about 17 dp in diameter. Reserve half the
  /// growth on each side plus room for the spring and drag stretch.
  static const artworkHeaderClearance = 17.0;
  static const neutralGlassTint = Color(0x55FFFFFF);
  static const landscapeGlassTint = Color(0x36FFFFFF);
  static Color landscapeDiscTint(Color foreground) =>
      foreground.computeLuminance() > .5
      ? landscapeGlassTint
      : foreground.withValues(alpha: .12);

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
            BetaGlassMenuSurface.tintOf(
              context,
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

  static Offset _aboveArtwork(TooltipPositionContext position) {
    const edge = 8.0;
    final left = position.target.dx - position.tooltipSize.width / 2;
    final maxLeft =
        position.overlaySize.width - position.tooltipSize.width - edge;
    final top =
        position.target.dy -
        position.targetSize.height / 2 -
        artworkHeaderClearance -
        3 -
        position.tooltipSize.height;
    // Keep the tooltip on the header side of the button. The default
    // placement can flip below the trigger and cover the album artwork.
    return Offset(
      left.clamp(edge, math.max(edge, maxLeft)),
      math.max(edge, top),
    );
  }

  @override
  Widget build(BuildContext context) {
    final iconColor =
        foreground ??
        (hasBikiniTheme(context)
            ? Theme.of(context).colorScheme.onSurface
            : Colors.white);
    final face =
        glyph ?? Icon(icon, color: iconColor, size: compactDisc ? 20 : 24);
    return Semantics(
      label: label,
      button: true,
      child: Tooltip(
        message: label,
        positionDelegate: artworkHeader ? _aboveArtwork : null,
        child: compactDisc
            ? Material(
                type: MaterialType.transparency,
                child: InkResponse(
                  onTap: onPressed,
                  containedInkWell: true,
                  customBorder: const CircleBorder(),
                  child: SizedBox.square(
                    dimension: 44,
                    child: Center(
                      child: Ink(
                        width: 34,
                        height: 34,
                        decoration: ShapeDecoration(
                          color: glassTint ?? landscapeGlassTint,
                          shape: const CircleBorder(),
                        ),
                        child: Center(
                          child: IconTheme.merge(
                            data: const IconThemeData(size: 20),
                            child: face,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              )
            : RepaintBoundary(
                child: GlassButton.custom(
                  onTap: onPressed,
                  persistPressOnDrag: false,
                  width: 48,
                  height: 48,
                  useOwnLayer: !shareBackdrop,
                  quality: BetaGlassRendering.chromeOf(context),
                  shape: const LiquidOval(),
                  settings: _settings(context),
                  child: face,
                ),
              ),
      ),
    );
  }
}
