import 'package:flutter/material.dart';
import '../../core/audio/playback_mode.dart';
import '../../features/themes/beta_appearance.dart';
import '../../features/themes/music_typography.dart';
import '../../features/themes/theme_pack/theme_pack.dart';
import 'beta_anchored_menu.dart';
import 'beta_glass_controls.dart';
import 'beta_glass_popover.dart';

/// A playlist carries its song count here, directly above the song rows.
/// Paging, account validation and queue creation stay with the page.
class PlaylistSongToolbar extends StatefulWidget {
  const PlaylistSongToolbar({
    this.onPlay,
    this.onPlayWithOrder,
    this.total,
    this.loadedCount,
    this.label = '播放全部',
    this.loading = false,
    this.loadingLabel = '正在准备…',
    this.action,
    this.onShuffle,
    this.playKey,
    this.playLeading = false,
    super.key,
  });

  final VoidCallback? onPlay, onShuffle;
  final ValueChanged<PlaybackOrder>? onPlayWithOrder;
  final int? total, loadedCount;
  final bool loading;
  final String label, loadingLabel;
  final Widget? action;
  final Key? playKey;
  final bool playLeading;

  @override
  State<PlaylistSongToolbar> createState() => _PlaylistSongToolbarState();
}

class _PlaylistSongToolbarState extends State<PlaylistSongToolbar> {
  PlaybackOrder _pending = const PlaybackOrder();

  Future<void> _chooseOrder(BuildContext anchor) async {
    var draft = _pending;
    await showBetaAnchoredGlassMenu<void>(
      trigger: anchor,
      label: '播放模式',
      width: 235,
      placement: BetaMenuPlacement.automatic,
      // A tap on the original button can reverse the closing popover and
      // keeps the draft order in the same mounted menu.
      reopenDuringClose: true,
      boundMotionToContent: true,
      builder: (menu) => StatefulBuilder(
        builder: (context, redraw) {
          final colors = Theme.of(context).colorScheme;
          final bikini = hasBikiniTheme(context);
          void select(PlaybackOrder next) {
            if (!mounted) return;
            // Both choices take effect for this playlist's next Play All.
            // Applying one does not start playback or close the second group.
            setState(() => _pending = next);
            redraw(() => draft = next);
          }

          Widget option(
            String title,
            IconData icon,
            bool selected,
            VoidCallback onTap,
          ) => Semantics(
            selected: selected,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ListTile(
                dense: true,
                selected: selected,
                selectedColor: bikini
                    ? colors.onPrimaryContainer
                    : colors.onSurface,
                selectedTileColor: bikini
                    ? colors.primaryContainer
                    : colors.onSurface.withValues(alpha: .07),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(9),
                ),
                leading: Icon(icon, size: 19),
                title: Text(title),
                trailing: selected
                    ? const Icon(Icons.check_rounded, size: 18)
                    : null,
                onTap: onTap,
              ),
            ),
          );

          return SingleChildScrollView(
            primary: false,
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _PlaylistMenuHeading('播放顺序'),
                option(
                  '顺序播放',
                  Icons.playlist_play_rounded,
                  !draft.shuffle,
                  () => select(draft.copyWith(shuffle: false)),
                ),
                option(
                  '随机播放',
                  Icons.shuffle_rounded,
                  draft.shuffle,
                  () => select(draft.copyWith(shuffle: true)),
                ),
                const Divider(indent: 14, endIndent: 14, height: 9),
                _PlaylistMenuHeading('循环方式'),
                for (final repeat in PlaybackRepeat.values)
                  option(
                    repeat == PlaybackRepeat.off ? '不循环' : repeat.label,
                    switch (repeat) {
                      PlaybackRepeat.off => Icons.repeat_rounded,
                      PlaybackRepeat.all => Icons.repeat_on_rounded,
                      PlaybackRepeat.one => Icons.repeat_one_rounded,
                    },
                    draft.repeat == repeat,
                    () => select(draft.copyWith(repeat: repeat)),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final count = widget.total ?? widget.loadedCount;
    final loading = widget.loading;
    final playLabel = loading ? widget.loadingLabel : widget.label;
    final scheme = theme.colorScheme;
    final orderedPlay = widget.onPlayWithOrder;
    final leading = widget.playLeading || orderedPlay != null;
    final action = widget.action;
    final shuffle = leading
        ? Builder(
            builder: (anchor) => BetaGlassCircleButton(
              key: const ValueKey('playlist-play-order'),
              label: '播放模式：${_pending.combinationLabel}',
              icon: const Icon(Icons.playlist_play_rounded),
              onPressed: loading || orderedPlay == null
                  ? null
                  : () => _chooseOrder(anchor),
            ),
          )
        : widget.onShuffle == null
        ? null
        : BetaGlassCircleButton(
            label: '随机播放',
            icon: const Icon(Icons.shuffle_rounded),
            onPressed: loading ? null : widget.onShuffle,
          );
    final play = FilledButton.icon(
      key: widget.playKey,
      onPressed: loading
          ? null
          : orderedPlay == null
          ? widget.onPlay
          : () => orderedPlay(_pending),
      style: FilledButton.styleFrom(
        backgroundColor: leading
            ? BetaAppearance.systemRed(theme.brightness)
            : scheme.onSurface,
        foregroundColor: leading ? Colors.white : scheme.surface,
        minimumSize: const Size(118, 46),
      ),
      icon: loading
          ? BetaActivityIndicator(color: scheme.onSurfaceVariant, radius: 8)
          : const Icon(Icons.play_arrow_rounded, size: 23),
      label: Text(
        playLabel,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
    );
    final countLabel = count == null
        ? null
        : Text(
            '${widget.total == null ? '已加载 ' : ''}$count 首歌曲',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          );
    if (leading) {
      // Preserve the two action groups at large text sizes, wrapping the
      // secondary actions onto their own line when they no longer fit.
      return PlaylistToolbarLayout(
        primary: play,
        secondary: [?shuffle, ?action],
        count: countLabel,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (countLabel != null)
          Padding(padding: const EdgeInsets.only(bottom: 9), child: countLabel),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [?shuffle, play, ?action],
        ),
      ],
    );
  }
}

/// The loaded toolbar and its sweep share one layout, including wrapping.
class PlaylistToolbarLayout extends StatelessWidget {
  const PlaylistToolbarLayout({
    required this.primary,
    required this.secondary,
    this.count,
    super.key,
  });

  final Widget primary;
  final List<Widget> secondary;
  final Widget? count;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OverflowBar(
        spacing: 12,
        overflowSpacing: 8,
        alignment: MainAxisAlignment.spaceBetween,
        overflowAlignment: OverflowBarAlignment.end,
        children: [
          primary,
          if (secondary.isNotEmpty)
            Wrap(
              spacing: 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: secondary,
            ),
        ],
      ),
      if (count case final label?) ...[
        const SizedBox(height: 12),
        label,
        const Divider(height: 14),
      ],
    ],
  );
}

/// Collection pages share a 26dp disc and a 48dp minimum touch target. Keeping
/// the disc explicit avoids TextButton.icon's inherited 18dp icon shrinking it.
/// Keeps labels above each independently selectable set of playback options.
class _PlaylistMenuHeading extends StatelessWidget {
  const _PlaylistMenuHeading(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
    child: Text(title, style: Theme.of(context).textTheme.labelMedium),
  );
}

/// The page still owns fetching, queue construction and account validation.
class CollectionPlayAllButton extends StatelessWidget {
  const CollectionPlayAllButton({
    required this.onPressed,
    this.total,
    this.label = '播放全部',
    this.loading = false,
    this.loadingLabel = '正在准备…',
    super.key,
  });
  final VoidCallback? onPressed;
  final int? total;
  final String label, loadingLabel;
  final bool loading;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: loading ? null : onPressed,
    style: TextButton.styleFrom(
      alignment: Alignment.centerLeft,
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      foregroundColor: Theme.of(context).colorScheme.onSurface,
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CollectionPlayGlyph(loading: loading),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            '${loading ? loadingLabel : label}${total == null ? '' : '（$total）'}',
            style: const TextStyle(
              fontSize: MusicTypography.bodySize,
              fontWeight: MusicTypography.titleWeight,
            ),
          ),
        ),
      ],
    ),
  );
}

/// The same optical size also serves pages with a custom count/loading label.
class CollectionPlayGlyph extends StatelessWidget {
  const CollectionPlayGlyph({this.loading = false, super.key});
  final bool loading;
  @override
  Widget build(BuildContext context) => Container(
    width: 26,
    height: 26,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: BetaAppearance.playbackAction(Theme.of(context).brightness),
    ),
    child: loading
        ? const BetaActivityIndicator(color: Colors.white, radius: 8)
        : const Icon(Icons.play_arrow_rounded, size: 21, color: Colors.white),
  );
}
