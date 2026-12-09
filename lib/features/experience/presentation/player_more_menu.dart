import '../../../shared/models/track.dart';
import 'player_compact_menu.dart';
import 'player_menu_model.dart';
export 'player_menu_model.dart';
import 'package:flutter/cupertino.dart';
import '../../../shared/widgets/beta_popover_anchor.dart';
import '../../../shared/widgets/beta_glass_menu_item.dart';
import 'player_glass_button.dart';
import 'package:flutter/material.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../themes/beta_appearance.dart';
import '../../themes/music_typography.dart';

/// Geometry, motion and glass share one owner with the capsule and editing
/// toolbar. Business actions run only after the surface has finished closing.
class PlayerMoreMenu extends StatefulWidget {
  const PlayerMoreMenu({
    required this.groups,
    required this.onSelected,
    this.trigger,
    this.track,
    this.stationaryArtworkTrigger = false,
    this.tooltip = '更多操作',
    this.menuWidth = 236,
    this.disclosure,
    this.foreground,
    this.triggerGlassTint,
    this.shareBackdrop = false,
    this.artworkHeader = false,
    this.compactTrigger = false,
    this.anchorInLandscape = false,
    this.dismissImmediatelyOnSelection,
    super.key,
  });
  final List<List<PlayerMenuAction>> groups;
  final ValueChanged<String> onSelected;
  final Widget? trigger;
  final Track? track;

  /// Navigation on a room backdrop keeps its glyph outside the live lens.
  final bool stationaryArtworkTrigger;
  final String tooltip;
  final double menuWidth;
  final PlayerMenuDisclosure? disclosure;

  /// The page owns contrast against its actual artwork/theme. The trigger
  /// must use the same ink as its neighbouring dismiss control.
  final Color? foreground;
  final Color? triggerGlassTint;
  final bool shareBackdrop, artworkHeader, compactTrigger, anchorInLandscape;
  final bool Function(String action)? dismissImmediatelyOnSelection;

  @override
  State<PlayerMoreMenu> createState() => PlayerMoreMenuState();
}

class PlayerMoreMenuState extends State<PlayerMoreMenu> {
  final _anchor = GlobalKey();
  bool _opening = false;

  /// The trigger and fixed interaction sampler use the same guarded action.
  Future<void> openMenu({
    ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
  }) async {
    if (_opening) return;
    final box = _anchor.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    _opening = true;
    try {
      if (widget.groups.fold<int>(0, (sum, group) => sum + group.length) >= 8) {
        final value = await showCompactPlayerMenu(
          context: context,
          anchor: box.localToGlobal(Offset.zero) & box.size,
          groups: widget.groups,
          disclosure: widget.disclosure,
          anchored: widget.anchorInLandscape,
          track: widget.track,
          onRouteCreated: onRouteCreated,
        );
        if (mounted && value != null) widget.onSelected(value);
        return;
      }
      final theme = Theme.of(context);
      final ink = theme.brightness == Brightness.dark
          ? Colors.white
          : const Color(0xFF202024);
      var expanded = false;
      final media = MediaQuery.of(context);
      final minimum = widget.menuWidth < 210 ? widget.menuWidth : 210.0;
      final width = (media.size.width * .62).clamp(minimum, widget.menuWidth);
      final value = await showBetaGlassPopover<String>(
        context: context,
        anchor: box.localToGlobal(Offset.zero) & box.size,
        width: width,
        label: '关闭更多菜单',
        fromInnerEdge: true,
        motion: BetaMenuMotion.player,
        dismissImmediatelyOnSelection: widget.dismissImmediatelyOnSelection,
        onRouteCreated: onRouteCreated,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, update) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (
                  var group = 0;
                  group <
                      (expanded
                          ? 1
                          : widget.groups.length +
                                (widget.disclosure == null ? 0 : 1));
                  group++
                ) ...[
                  if (group > 0)
                    Divider(
                      height: 13,
                      thickness: .5,
                      color: theme.dividerColor.withValues(alpha: .3),
                      indent: 16,
                      endIndent: 16,
                    ),
                  if ((!expanded && group == widget.groups.length) ||
                      expanded) ...[
                    Semantics(
                      button: true,
                      expanded: expanded,
                      child: BetaGlassMenuItem(
                        key: const ValueKey('player-style-disclosure'),
                        onTap: () => update(() => expanded = !expanded),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 12,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                CupertinoIcons.photo_on_rectangle,
                                size: 20,
                                color: ink,
                              ),
                              const SizedBox(width: 13),
                              Expanded(
                                child: Text(
                                  widget.disclosure!.title,
                                  style: TextStyle(
                                    color: ink,
                                    fontSize: MusicTypography.subheadlineSize,
                                  ),
                                ),
                              ),
                              Icon(
                                expanded
                                    ? CupertinoIcons.chevron_left
                                    : CupertinoIcons.chevron_right,
                                size: 13,
                                color: ink,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                  for (final action
                      in expanded
                          ? widget.disclosure!.actions
                          : group < widget.groups.length
                          ? widget.groups[group]
                          : <PlayerMenuAction>[])
                    Semantics(
                      selected: action.selected,
                      button: true,
                      child: BetaGlassMenuItem(
                        onTap: () {
                          Navigator.of(dialogContext).pop(action.value);
                        },
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 46),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
                            child: Row(
                              children: [
                                Icon(action.icon, color: ink, size: 20),
                                const SizedBox(width: 13),
                                Expanded(
                                  child: Text(
                                    action.label,
                                    style: TextStyle(
                                      color: ink,
                                      fontSize: MusicTypography.subheadlineSize,
                                      fontWeight: MusicTypography.bodyWeight,
                                    ),
                                  ),
                                ),
                                if (action.selected)
                                  Padding(
                                    padding: const EdgeInsets.only(left: 8),
                                    child: Icon(
                                      CupertinoIcons.check_mark,
                                      size: 18,
                                      color: BetaAppearance.accent(
                                        theme.brightness,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
        ),
      );
      if (mounted && value != null) widget.onSelected(value);
    } finally {
      _opening = false;
    }
  }

  @override
  Widget build(BuildContext context) => BetaPopoverAnchor(
    surfaceTint: widget.triggerGlassTint,
    foreground: Center(
      child: DefaultTextStyle.merge(
        style: Theme.of(context).textTheme.titleMedium,
        child:
            widget.trigger ??
            Icon(
              CupertinoIcons.ellipsis,
              size: 24,
              color: widget.foreground ?? Colors.white,
            ),
      ),
    ),
    child: widget.trigger != null
        ? Tooltip(
            message: widget.tooltip,
            child: CupertinoButton(
              key: _anchor,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              minimumSize: const Size(44, 44),
              onPressed: openMenu,
              child: DefaultTextStyle(
                style: Theme.of(context).textTheme.titleMedium!,
                child: widget.trigger!,
              ),
            ),
          )
        : widget.stationaryArtworkTrigger
        ? SizedBox.square(
            key: _anchor,
            dimension: 48,
            child: Material(
              color: widget.triggerGlassTint ?? const Color(0xc72a2930),
              shape: const CircleBorder(
                side: BorderSide(color: Color(0x38ffffff)),
              ),
              child: IconButton(
                tooltip: widget.tooltip,
                // The artwork surface is supplied by this Material. A light
                // application's IconButtonTheme must not paint a second,
                // opaque light circle over the room's dark navigation lens.
                style: IconButton.styleFrom(
                  backgroundColor: Colors.transparent,
                ),
                onPressed: openMenu,
                icon: Icon(
                  CupertinoIcons.ellipsis,
                  color: widget.foreground ?? Colors.white,
                ),
              ),
            ),
          )
        : PlayerGlassButton(
            shareBackdrop: widget.shareBackdrop,
            artworkHeader: widget.artworkHeader,
            compactDisc: widget.compactTrigger,
            key: _anchor,
            label: widget.tooltip,
            onPressed: openMenu,
            icon: CupertinoIcons.ellipsis,
            foreground: widget.foreground,
            glassTint: widget.triggerGlassTint,
            menuMaterial: widget.foreground != null,
          ),
  );
}
