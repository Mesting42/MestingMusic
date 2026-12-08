import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../../core/platform/distribution_channel.dart';
import 'beta_glass_controls.dart';
import 'beta_glass_popover.dart';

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
    super.key,
  });
  final PopupMenuItemBuilder<T> itemBuilder;
  final ValueChanged<T> onSelected;
  final String tooltip;
  final Widget icon;
  final bool embeddedInPill;
  final double width;

  /// Supply the cover state when the trigger sits beside a glass back button.
  final bool? overArtwork;

  @override
  Widget build(BuildContext context) {
    if (!DistributionChannel.isBeta && overArtwork == null && !embeddedInPill) {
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
          final selected = await showBetaGlassPopover<T>(
            context: anchorContext,
            anchor: box.localToGlobal(Offset.zero) & box.size,
            anchorBehavior: embeddedInPill
                ? BetaMenuAnchorBehavior.keepVisible
                : BetaMenuAnchorBehavior.replace,
            // The capsule already supplies the source surface. A second blob
            // leaves a bump on the menu's rim while the first blob drains.
            continuousOutline: embeddedInPill,
            builder: (menu) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final entry in itemBuilder(anchorContext))
                  if (entry is PopupMenuItem<T>)
                    ListTile(
                      enabled: entry.enabled,
                      title: entry.child,
                      trailing:
                          entry is CheckedPopupMenuItem<T> && entry.checked
                          ? const Icon(CupertinoIcons.check_mark, size: 18)
                          : null,
                      onTap: entry.enabled
                          ? () => Navigator.pop(menu, entry.value)
                          : null,
                    )
                  else if (entry is PopupMenuDivider)
                    const Divider(height: 10),
              ],
            ),
          );
          if (anchorContext.mounted && selected != null) onSelected(selected);
        }

        if (embeddedInPill) {
          return Tooltip(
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
        }
        final artwork = overArtwork;
        if (artwork != null) {
          return BetaGlassCircleButton(
            label: tooltip,
            icon: icon,
            onPressed: openMenu,
            overArtwork: artwork,
          );
        }
        return BetaGlassButton(
          label: tooltip,
          width: width,
          height: 48,
          themeSurface: true,
          onPressed: openMenu,
          child: icon,
        );
      },
    );
  }
}
