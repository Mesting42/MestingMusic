import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../core/platform/distribution_channel.dart';
import '../../core/platform/windows_desktop.dart';
import '../../features/themes/glass_rendering_mode.dart';
import 'beta_glass_controls.dart';
import 'beta_glass_popover.dart';
import 'beta_popover_anchor.dart';

/// Imports may retain their menu data and callback contract; Beta supplies one
/// shared glass route, with disabled semantics and no default Material overlay.
class BetaPopupMenuButton<T> extends StatelessWidget {
  const BetaPopupMenuButton({
    required this.itemBuilder,
    required this.onSelected,
    this.tooltip = '更多操作',
    this.icon = const Icon(CupertinoIcons.ellipsis),
    this.width = 48,
    this.overArtwork,
    this.embeddedInPill = false,
    this.animateGeometry = true,
    this.profileMotion = false,
    this.desktopMenuWidth,
    this.desktopOutlinedTriggerSize,
    super.key,
  });
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final Widget icon;
  final bool embeddedInPill;
  final bool animateGeometry, profileMotion;
  final double width;
  final double? desktopMenuWidth;
  final double? desktopOutlinedTriggerSize;

  /// Supply the cover state when the trigger sits beside a glass back button.
  final bool? overArtwork;

  @override
  Widget build(BuildContext context) {
    if (!isWindowsDesktop &&
        !DistributionChannel.isBeta &&
        overArtwork == null &&
        !embeddedInPill) {
      return PopupMenuButton<T>(
        tooltip: tooltip,
        icon: width == 48 ? icon : null,
        itemBuilder: itemBuilder,
        onSelected: onSelected,
        child: width == 48 ? null : SizedBox(width: width, child: icon),
      );
    }
    return Builder(
      builder: (anchorContext) {
        Future<void> openMenu() async {
          final box = anchorContext.findRenderObject()! as RenderBox;
          final compact = isWindowsDesktop && desktopMenuWidth != null;
          // Compact profile-style menus keep their measured width and use
          // the same lens transition as the profile trigger.
          final hasGlassScope =
              anchorContext
                  .getInheritedWidgetOfExactType<GlassRenderingModeScope>() !=
              null;
          final morph =
              animateGeometry && (profileMotion ? hasGlassScope : !compact);
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final anchor = box.localToGlobal(Offset.zero) & box.size;
          final menuWidth = compact
              ? desktopMenuWidth! * scale.clamp(1, 2)
              : 300.0;
          Widget content(BuildContext menu) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final entry in itemBuilder(anchorContext))
                if (entry is PopupMenuItem<T>)
                  ListTile(
                    dense: compact,
                    minTileHeight: compact ? 46 : null,
                    enabled: entry.enabled,
                    title: entry.child,
                    trailing: entry is CheckedPopupMenuItem<T> && entry.checked
                        ? const Icon(CupertinoIcons.check_mark, size: 18)
                        : null,
                    onTap: entry.enabled
                        ? () => Navigator.pop(menu, entry.value)
                        : null,
                  )
                else if (entry is PopupMenuDivider)
                  const Divider(height: 10),
            ],
          );
          final pending = profileMotion
              ? showBetaProfileMenu<T>(
                  context: anchorContext,
                  anchor: anchor,
                  width: menuWidth,
                  animateGeometry: morph,
                  builder: content,
                )
              : showBetaGlassPopover<T>(
                  context: anchorContext,
                  anchor: anchor,
                  width: menuWidth,
                  animateGeometry: morph,
                  animatePanel: compact,
                  anchorBehavior: embeddedInPill
                      ? BetaMenuAnchorBehavior.keepVisible
                      : BetaMenuAnchorBehavior.replace,
                  builder: content,
                );
          final selected = await pending;
          if (anchorContext.mounted && selected != null) onSelected(selected);
        }

        final outlinedSize = desktopOutlinedTriggerSize;
        if (isWindowsDesktop && outlinedSize != null) {
          const radius = 9.0;
          final colors = Theme.of(context).colorScheme;
          final foreground = IconTheme.merge(
            data: IconThemeData(color: colors.onSurface, size: 19),
            child: icon,
          );
          return BetaPopoverAnchor(
            radius: radius,
            foreground: Center(child: foreground),
            child: Tooltip(
              message: tooltip,
              child: SizedBox.square(
                dimension: outlinedSize,
                child: OutlinedButton(
                  onPressed: openMenu,
                  style: OutlinedButton.styleFrom(
                    minimumSize: Size.zero,
                    padding: EdgeInsets.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    side: BorderSide(
                      color: colors.onSurface.withValues(alpha: .23),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(radius),
                    ),
                  ),
                  child: foreground,
                ),
              ),
            ),
          );
        }

        if (embeddedInPill) {
          final button = Tooltip(
            message: tooltip,
            child: BetaGlassButton(
              label: tooltip,
              width: width,
              height: 48,
              horizontalPadding: 0,
              embeddedInPill: true,
              accent: true,
              onPressed: openMenu,
              child: icon,
            ),
          );
          // The shared pill still owns the share action. The popover borrows
          // only the more button so expansion returns to its own hit target.
          return profileMotion && isWindowsDesktop
              ? BetaPopoverAnchor(
                  radius: 20,
                  foreground: Center(child: icon),
                  child: button,
                )
              : button;
        }
        final artwork = overArtwork;
        if (artwork != null || (isWindowsDesktop && width == 48)) {
          final button = BetaGlassCircleButton(
            label: tooltip,
            icon: icon,
            onPressed: openMenu,
            overArtwork: artwork ?? false,
          );
          // Loan the actual icon and geometry to the profile-style transition.
          return profileMotion && isWindowsDesktop
              ? BetaPopoverAnchor(
                  foreground: Center(child: icon),
                  child: button,
                )
              : button;
        }
        return BetaGlassButton(
          label: tooltip,
          width: width,
          height: 48,
          onPressed: openMenu,
          child: icon,
        );
      },
    );
  }
}
