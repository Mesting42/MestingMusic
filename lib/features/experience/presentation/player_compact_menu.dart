import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
import '../../../shared/widgets/beta_glass_menu_item.dart';
import '../../themes/theme_pack/theme_pack.dart';
import 'player_menu_model.dart';

/// The caller owns all playback actions. This route returns only an action ID;
/// grouping and navigation never change queues, room state or player settings.
Future<String?> showCompactPlayerMenu({
  required BuildContext context,
  required Rect anchor,
  required List<List<PlayerMenuAction>> groups,
  PlayerMenuDisclosure? disclosure,
  Track? track,
  bool anchored = false,
  ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
}) async {
  final desktop = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  final usePopover = desktop || anchored;
  final size = MediaQuery.sizeOf(context);
  ModalRoute<dynamic>? observed;
  Widget content(BuildContext context, ScrollController? controller) {
    final route = ModalRoute.of(context);
    if (observed == null && route != null) {
      observed = route;
      onRouteCreated?.call(route);
    }
    return CompactPlayerMenuContent(
      groups: groups,
      disclosure: disclosure,
      track: track,
      controller: controller,
      showHandle: !usePopover,
      landscapeGrid: anchored,
    );
  }

  final String? result;
  if (usePopover) {
    result = await showBetaGlassPopover<String>(
      context: context,
      anchor: anchor,
      width: 368,
      maxHeight: size.height * (anchored ? .84 : .72),
      boundMotionToContent: anchored,
      anchorBehavior: BetaMenuAnchorBehavior.keepVisible,
      label: '关闭更多菜单',
      builder: (context) => content(context, null),
    );
  } else {
    result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      showDragHandle: false,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: size.height * .62),
        child: BetaGlassMenuSurface(child: content(context, null)),
      ),
    );
  }
  // Navigation and effects start after the dismissed surface is gone.
  await observed?.completed;
  return result;
}

/// Shared structure adapts to a draggable mobile sheet or bounded desktop
/// popover. Large text and short windows scroll instead of shrinking targets.
class CompactPlayerMenuContent extends StatefulWidget {
  const CompactPlayerMenuContent({
    required this.groups,
    this.disclosure,
    this.track,
    this.controller,
    this.showHandle = true,
    this.landscapeGrid = false,
    super.key,
  });
  final List<List<PlayerMenuAction>> groups;
  final PlayerMenuDisclosure? disclosure;
  final Track? track;
  final ScrollController? controller;
  final bool showHandle, landscapeGrid;
  @override
  State<CompactPlayerMenuContent> createState() =>
      _CompactPlayerMenuContentState();
}

class _CompactPlayerMenuContentState extends State<CompactPlayerMenuContent> {
  String? _section;
  final _scroll = ScrollController();

  void _showSection(String? section) {
    final controller = widget.controller ?? _scroll;
    // The previous page may have been scrolled to reach the section entry.
    // Open at the new page's title so its first action is visible in landscape.
    if (controller.hasClients) controller.jumpTo(0);
    setState(() => _section = section);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  static const _quick = [
    'effects',
    'fullscreen-lyrics',
    'comments',
    'share',
    'download',
    'playlist',
    'sleep-timer',
    'choose-source',
    'kugou-friend-listen',
  ];
  static const _appearance = {
    'player-orientation',
    'fullscreen-cover',
    'lyric-visuals',
    'lyric-timing',
    'landscape-panel',
  };
  List<PlayerMenuAction> get _all =>
      widget.groups.expand((group) => group).toList(growable: false);
  bool _together(PlayerMenuAction action) =>
      action.value.contains('together') || action.value == 'leave';
  void _choose(PlayerMenuAction action) =>
      Navigator.of(context).pop(action.value);

  Widget _action(PlayerMenuAction action) => BetaGlassMenuItem(
    onTap: () => _choose(action),
    child: ListTile(
      leading: Icon(action.icon, size: 22),
      title: Text(action.label),
      trailing: action.selected ? const Icon(CupertinoIcons.check_mark) : null,
      selected: action.selected,
    ),
  );

  Widget _group(String title, String subtitle, IconData icon, String section) =>
      BetaGlassMenuItem(
        onTap: () => _showSection(section),
        child: ListTile(
          leading: Icon(icon, size: 23),
          title: Text(title),
          subtitle: subtitle.isEmpty
              ? null
              : Text(subtitle, style: const TextStyle(fontSize: 12)),
          trailing: const Icon(CupertinoIcons.chevron_right, size: 15),
        ),
      );

  Widget _shortcut(PlayerMenuAction action, Color? accent) => Semantics(
    selected: action.selected,
    child: BetaGlassMenuItem(
      key: ValueKey('player-menu-shortcut-${action.value}'),
      onTap: () => _choose(action),
      child: Padding(
        padding: EdgeInsets.symmetric(
          vertical: widget.landscapeGrid ? 8 : 12,
          horizontal: 3,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              action.icon,
              size: widget.landscapeGrid ? 22 : 24,
              color: action.selected
                  ? Theme.of(context).colorScheme.primary
                  : accent,
            ),
            SizedBox(height: widget.landscapeGrid ? 5 : 7),
            Text(
              action.value == 'playlist' ? '添加歌单' : action.label,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final colors = Theme.of(context).colorScheme;
    final accent = hasBikiniTheme(context) ? colors.primary : null;
    final candidates = all
        .where(
          (action) =>
              action.value != 'mode' &&
              action.value != 'queue' &&
              !_appearance.contains(action.value),
        )
        .toList();
    final priority = [
      if (widget.landscapeGrid) ...[
        'surface-queue',
        'surface-lyrics',
        'surface-comments',
      ],
      ..._quick,
    ];
    final preferred = [
      for (final value in priority)
        ...candidates.where((action) => action.value == value),
    ];
    // Fill all nine slots before placing the remaining available actions
    // beneath the grid. Each action goes to exactly one section.
    final quick = widget.landscapeGrid
        ? [
            ...preferred,
            ...candidates.where((action) => !preferred.contains(action)),
            // A local or unavailable recording can lack download and source
            // actions. Promote a real lyric tool to keep the grid complete.
            ...all.where((action) => action.value == 'lyric-timing'),
          ].take(9).toList()
        : preferred;
    final appearance = all
        .where(
          (action) =>
              _appearance.contains(action.value) && !quick.contains(action),
        )
        .toList();
    final remaining = candidates.where((action) => !quick.contains(action));
    final together = remaining.where(_together);
    final more = remaining.where((action) => !_together(action));
    final title = switch (_section) {
      'appearance' => '歌词与外观',
      'cover' => widget.disclosure?.title ?? '封面样式',
      _ => widget.track?.title ?? '更多操作',
    };
    return SafeArea(
      top: false,
      // A landscape popover already lives in the overlay. Applying the
      // phone's asymmetric cutout inset again shifts its entire grid.
      left: !widget.landscapeGrid,
      right: !widget.landscapeGrid,
      child: ListView(
        controller: widget.controller ?? _scroll,
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        children: [
          if (widget.showHandle)
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  color: Theme.of(
                    context,
                  ).colorScheme.onSurface.withValues(alpha: .3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: _section != null
                ? IconButton(
                    tooltip: '返回上级',
                    color: accent,
                    onPressed: () =>
                        _showSection(_section == 'cover' ? 'appearance' : null),
                    icon: const Icon(CupertinoIcons.chevron_left),
                  )
                : widget.track == null
                ? null
                : ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: TrackArtwork(
                      track: widget.track!,
                      width: 44,
                      height: 44,
                    ),
                  ),
            title: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            subtitle: _section == null && widget.track != null
                ? Text(
                    widget.track!.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : null,
            trailing: IconButton(
              tooltip: '关闭菜单',
              color: accent,
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(CupertinoIcons.xmark_circle_fill),
            ),
          ),
          if (_section == null) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final largeText =
                      MediaQuery.textScalerOf(context).scale(13) > 18;
                  final columns =
                      widget.landscapeGrid ||
                          constraints.maxWidth < 310 ||
                          largeText
                      ? 3
                      : 4;
                  // Rows divide the remaining width exactly. Fractional cell
                  // widths in a Wrap can send the last item to the next row.
                  return Column(
                    key: const ValueKey('compact-player-menu-grid'),
                    children: [
                      for (
                        var offset = 0;
                        offset < quick.length;
                        offset += columns
                      )
                        Row(
                          children: [
                            for (var column = 0; column < columns; column++)
                              Expanded(
                                child: offset + column < quick.length
                                    ? _shortcut(quick[offset + column], accent)
                                    : const SizedBox.shrink(),
                              ),
                          ],
                        ),
                    ],
                  );
                },
              ),
            ),
            const Divider(height: 12),
            // Actions keep their original IDs so the player owns navigation.
            for (final action in together) _action(action),
            if (appearance.isNotEmpty || widget.disclosure != null)
              _group(
                '歌词与外观',
                '横屏 · 特效 · 时间调整 · 封面',
                CupertinoIcons.sparkles,
                'appearance',
              ),
            for (final action in more) _action(action),
          ] else ...[
            for (final action in switch (_section) {
              'appearance' => appearance,
              'cover' => widget.disclosure?.actions ?? <PlayerMenuAction>[],
              _ => const <PlayerMenuAction>[],
            })
              _action(action),
            if (_section == 'appearance' && widget.disclosure != null)
              _group(
                widget.disclosure!.title,
                widget.disclosure!.current,
                CupertinoIcons.photo,
                'cover',
              ),
          ],
        ],
      ),
    );
  }
}
