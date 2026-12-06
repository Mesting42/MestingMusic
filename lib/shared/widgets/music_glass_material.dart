import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../../app/windows/desktop_glass.dart';
import '../../core/platform/windows_desktop.dart';

import 'beta_glass_rendering.dart';

/// Shared optical backing for sheets, notices and older product surfaces.
/// Layout, keys and interaction stay with the caller. The controls adapter
/// delegates the actual material to Easy, including the app-wide fast path.
class MusicGlassMaterial extends StatelessWidget {
  const MusicGlassMaterial({
    required this.child,
    this.blurSigma = 18,
    this.radius = 28,
    this.tint,
    super.key,
  });
  final Widget child;
  final double blurSigma, radius;
  final Color? tint;

  @override
  Widget build(BuildContext context) => isWindowsDesktop
      ? DesktopGlass(radius: radius, tint: tint, child: child)
      : GlassContainer(
          useOwnLayer: true,
          quality: BetaGlassRendering.chromeOf(context),
          shape: LiquidRoundedRectangle(borderRadius: radius),
          settings: LiquidGlassSettings(
            glassColor:
                tint ??
                Theme.of(context).colorScheme.surface.withValues(alpha: .12),
            blur: blurSigma,
            thickness: 20,
            lightIntensity: .3,
          ),
          child: child,
        );
}
