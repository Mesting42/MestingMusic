import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../features/experience/presentation/beta_bottom_bar.dart';
import '../../features/themes/beta_appearance.dart';
import '../../features/themes/theme_pack/theme_pack.dart';
import 'beta_glass_controls.dart';
import 'beta_glass_rendering.dart';

/// Shared dimensions keep the unloaded and loaded collection headers aligned.
abstract final class CollectionHeaderMetrics {
  static const double padding = 20;
  static const double controlHeight = 48;
  static const double actionWidth = 52;
  static const double searchHeight = 44;

  static bool sideBySide(double width) => width >= 600;

  static double artworkSize(double width) =>
      (width * .67).clamp(112.0, sideBySide(width) ? 236.0 : 272.0);
}

/// The two independent actions share one continuous optical surface.
class CollectionToolbarCapsule extends StatelessWidget {
  const CollectionToolbarCapsule({required this.onShare, this.menu, super.key});

  final VoidCallback? onShare;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final capsule = GlassContainer(
      useOwnLayer: true,
      quality: BetaGlassRendering.chromeOf(context),
      settings: betaMusicPillGlass(context),
      shape: const LiquidRoundedRectangle(borderRadius: 24),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message: '分享',
            child: BetaGlassButton(
              key: const ValueKey('ranking-action-share'),
              label: '分享',
              width: CollectionHeaderMetrics.actionWidth,
              height: CollectionHeaderMetrics.controlHeight,
              horizontalPadding: 0,
              embeddedInPill: true,
              onPressed: onShare,
              child: Icon(
                Icons.ios_share_rounded,
                size: 22,
                color: onShare == null
                    ? null
                    : hasBikiniTheme(context)
                    ? Theme.of(context).colorScheme.primary
                    : BetaAppearance.systemRed(Theme.of(context).brightness),
              ),
            ),
          ),
          ?menu,
        ],
      ),
    );
    return GlassRendererScope(
      performance: BetaGlassRendering.performanceOf(context),
      child: capsule,
    );
  }
}

class CollectionSavePlaylistButton extends StatelessWidget {
  const CollectionSavePlaylistButton({
    required this.saved,
    required this.onPressed,
    this.label,
    super.key,
  });

  final bool saved;
  final VoidCallback? onPressed;
  final String? label;

  @override
  Widget build(BuildContext context) => BetaGlassCircleButton(
    label: label ?? (saved ? '取消收藏歌单' : '收藏歌单'),
    onPressed: onPressed,
    icon: Icon(saved ? Icons.check_rounded : Icons.add_rounded, size: 24),
  );
}

/// Callback variant for pages whose menu already owns its sheet and commands.
class CollectionToolbarMoreButton extends StatelessWidget {
  const CollectionToolbarMoreButton({
    required this.onPressed,
    this.label = '更多操作',
    super.key,
  });
  final VoidCallback? onPressed;
  final String label;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: BetaGlassButton(
      label: label,
      width: CollectionHeaderMetrics.actionWidth,
      height: CollectionHeaderMetrics.controlHeight,
      horizontalPadding: 0,
      embeddedInPill: true,
      onPressed: onPressed,
      child: Icon(
        Icons.more_horiz_rounded,
        color: onPressed == null
            ? null
            : BetaAppearance.systemRed(Theme.of(context).brightness),
      ),
    ),
  );
}
