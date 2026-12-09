import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../../shared/widgets/beta_glass_popover.dart';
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
  ValueChanged<ModalRoute<dynamic>>? onRouteCreated,
}) async {
  final desktop = !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;
  final size = MediaQuery.sizeOf(context);
  final surfaceTint = hasBikiniTheme(context)
      ? Theme.of(context).colorScheme.surface
      : null;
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
      showHandle: !desktop,
    );
  }

  final String? result;
  if (desktop) {
    result = await showBetaGlassPopover<String>(
      context: context,
      anchor: anchor,
      width: 368,
      maxHeight: size.height * .72,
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
        child: BetaGlassMenuSurface(
          surfaceTint: surfaceTint,
          child: content(context, null),
        ),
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
    super.key,
  });
  final List<List<PlayerMenuAction>> groups;
  final PlayerMenuDisclosure? disclosure;
  final Track? track;
  final ScrollController? controller;
  final bool showHandle;
  @override
  State<CompactPlayerMenuContent> createState() =>
      _CompactPlayerMenuContentState();
}

class _CompactPlayerMenuContentState extends State<CompactPlayerMenuContent> {
  String? _section;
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

  Widget _action(PlayerMenuAction action) => ListTile(
    leading: Icon(action.icon, size: 22),
    title: Text(action.label),
    trailing: action.selected ? const Icon(CupertinoIcons.check_mark) : null,
    selected: action.selected,
    onTap: () => _choose(action),
  );
  Widget _group(String title, String subtitle, IconData icon, String section) =>
      ListTile(
        leading: Icon(icon, size: 23),
        title: Text(title),
        subtitle: subtitle.isEmpty
            ? null
            : Text(subtitle, style: const TextStyle(fontSize: 12)),
        trailing: const Icon(CupertinoIcons.chevron_right, size: 15),
        onTap: () => setState(() => _section = section),
      );

  @override
  Widget build(BuildContext context) {
    final all = _all;
    final colors = Theme.of(context).colorScheme;
    final accent = hasBikiniTheme(context) ? colors.primary : null;
    final quick = [
      for (final value in _quick)
        ...all.where((action) => action.value == value),
    ];
    final appearance = all
        .where((action) => _appearance.contains(action.value))
        .toList();
    final together = all.where(_together).toList();
    final more = all
        .where(
          (action) =>
              action.value != 'mode' &&
              action.value != 'queue' &&
              !_quick.contains(action.value) &&
              !_appearance.contains(action.value) &&
              !_together(action),
        )
        .toList();
    final title = switch (_section) {
      'appearance' => '歌词与外观',
      'cover' => widget.disclosure?.title ?? '封面样式',
      _ => widget.track?.title ?? '更多操作',
    };
    return SafeArea(
      top: false,
      child: ListView(
        controller: widget.controller,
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
                    onPressed: () => setState(
                      () =>
                          _section = _section == 'cover' ? 'appearance' : null,
                    ),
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
            LayoutBuilder(
              builder: (context, constraints) {
                final largeText =
                    MediaQuery.textScalerOf(context).scale(13) > 18;
                final columns = constraints.maxWidth < 310 || largeText ? 3 : 4;
                return Wrap(
                  children: [
                    for (final action in quick)
                      SizedBox(
                        width: constraints.maxWidth / columns,
                        child: TextButton(
                          onPressed: () => _choose(action),
                          style: TextButton.styleFrom(
                            foregroundColor: Theme.of(
                              context,
                            ).colorScheme.onSurface,
                            padding: const EdgeInsets.symmetric(
                              vertical: 12,
                              horizontal: 2,
                            ),
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(action.icon, size: 24, color: accent),
                              const SizedBox(height: 7),
                              Text(
                                switch (action.value) {
                                  'playlist' => '添加歌单',
                                  _ => action.label,
                                },
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );
              },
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
