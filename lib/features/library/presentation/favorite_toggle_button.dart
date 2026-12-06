import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/track.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/artwork_viewport_work.dart';
import '../../../core/platform/distribution_channel.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../themes/beta_appearance.dart';
import '../../player/presentation/milk_tea_favorite_burst.dart';
import 'library_access.dart';
import 'official_count_heart.dart';
import '../../themes/mesting_palette.dart';
import '../library_providers.dart';
import '../data/song_favorite_count.dart';
import '../../music_platform/presentation/platform_feedback.dart';

const _favoriteAccent = MestingPalette.favorite;

/// Shared by the player, list glyphs and their status HUDs.
Color favoriteFeedbackColor(BuildContext context) => DistributionChannel.isBeta
    ? BetaAppearance.favorite(Theme.of(context).brightness)
    : _favoriteAccent;

class FavoriteToggleButton extends ConsumerWidget {
  const FavoriteToggleButton({
    required this.track,
    this.compact = false,
    this.star = false,
    this.showCount = true,
    this.buttonBuilder,
    this.player = false,
    this.desktopPlayer = false,
    this.desktopInk,
    this.milkTeaEffect = false,
    this.prepareTrack,
    super.key,
  });

  final Track track;
  final bool compact;
  final bool star;

  /// Compact toolbars can omit both the count and its background lookup.
  final bool showCount;

  /// Places the same favorite action and animated glyph into a custom toolbar.
  final Widget Function(String label, Widget glyph, VoidCallback onPressed)?
  buttonBuilder;

  /// Extra horizontal room keeps the count beside the player heart.
  final bool player;

  /// A square player action with the same footprint as the adjacent menu.
  final bool desktopPlayer;
  final Color? desktopInk;
  final bool milkTeaEffect;

  /// History entries can carry a count identity before their playable hash is known.
  final Future<Track?> Function()? prepareTrack;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorite = ref.watch(
      favoriteTrackIdsProvider.select((ids) => ids.contains(track.id)),
    );
    final song = showCount ? songCountIdentity(track) : null;
    if (!compact || player || desktopPlayer || song == null) {
      final count = song == null
          ? null
          : ref.watch(songFavoriteCountProvider(song)).value ??
                cachedSongFavoriteCount(ref, song);
      final button = _button(context, ref, favorite, song, count);
      return milkTeaEffect
          ? MilkTeaFavoriteBurst(
              favorite: favorite,
              centerOffset: player ? const Offset(-18, 0) : Offset.zero,
              child: button,
            )
          : button;
    }
    return _FavoriteCount(
      song: song,
      builder: (context, count) => _button(context, ref, favorite, song, count),
    );
  }

  Widget _button(
    BuildContext context,
    WidgetRef ref,
    bool favorite,
    SongCountIdentity? song,
    int? count,
  ) {
    final desktopRow = compact && !player && !desktopPlayer && isWindowsDesktop;
    final dimension = desktopRow ? 34.0 : 48.0;
    final buttonWidth = player ? 72.0 : (desktopRow ? 45.0 : dimension);
    final notched = DistributionChannel.isBeta && !star && count != null;

    final tooltip = favorite ? '取消收藏' : '收藏歌曲';
    final ink = favorite
        ? favoriteFeedbackColor(context)
        : desktopPlayer
        ? (desktopInk ?? Colors.white)
        : Theme.of(context).colorScheme.onSurfaceVariant;

    Future<void> toggle() async {
      final allowed = await ensureLibraryAccess(
        context,
        ref,
        reason: '登录后才能收藏歌曲，喜欢的音乐会跟随账号在不同设备间同步。',
        redirect: '/music',
      );
      if (!allowed || !context.mounted) return;
      try {
        final target = prepareTrack == null ? track : await prepareTrack!();
        if (target == null || !context.mounted) return;
        final wasFavorite = ref
            .read(favoriteTrackIdsProvider)
            .contains(target.id);
        final next = await ref
            .read(favoriteMutationsProvider)
            .toggle(target, wasFavorite: wasFavorite);
        if (context.mounted && next != null) {
          if (song != null) {
            ref.read(songFavoriteCountCacheProvider).invalidate(song);
            ref.invalidate(songFavoriteCountProvider(song));
          }
          showMusicNotice(
            context,
            icon: star
                ? (favorite ? Icons.star_border_rounded : Icons.star_rounded)
                : favorite
                ? Icons.heart_broken_outlined
                : Icons.favorite_rounded,
            title: next ? '已添加到我喜欢' : '已取消喜欢',
            message: '',
            iconColor: favoriteFeedbackColor(context),
          );
        }
      } catch (error) {
        if (context.mounted) showPlatformFailure(context, error);
      }
    }

    if (buttonBuilder case final builder?) {
      return Semantics(
        selected: favorite,
        child: KeyedSubtree(
          key: ValueKey('favorite-button-${track.id}'),
          child: builder(
            tooltip,
            IconTheme(
              data: IconThemeData(color: favorite ? ink : Colors.white),
              child: _FavoriteGlyph(favorite: favorite, size: 24, thin: true),
            ),
            toggle,
          ),
        ),
      );
    }

    return _FavoritePressFeedback(
      child: Semantics(
        button: true,
        selected: favorite,
        label: [
          favorite ? '已收藏《${track.title}》' : '收藏《${track.title}》',
          if (count != null) '平台收藏总数 $count',
        ].join('，'),
        child: SizedBox(
          key: ValueKey('favorite-button-${track.id}'),
          width: buttonWidth,
          height: dimension,
          child: Stack(
            children: [
              Positioned.fill(
                child: IconButton(
                  tooltip: tooltip,
                  padding: EdgeInsets.zero,
                  style: IconButton.styleFrom(
                    // Keep a transparent 48dp target, including inside the player theme.
                    backgroundColor: Colors.transparent,
                    tapTargetSize: desktopRow || desktopPlayer
                        ? MaterialTapTargetSize.shrinkWrap
                        : null,
                    minimumSize: Size(buttonWidth, dimension),
                    maximumSize: Size(buttonWidth, dimension),
                    foregroundColor: ink,
                    overlayColor: Colors.transparent,
                  ),
                  onPressed: toggle,
                  icon: Padding(
                    padding: EdgeInsets.only(
                      right: player
                          ? 36
                          : count != null
                          ? (desktopPlayer ? 17 : 12)
                          : 0,
                    ),
                    child: star
                        ? Icon(
                            favorite
                                ? Icons.star_rounded
                                : Icons.star_border_rounded,
                            key: ValueKey(favorite),
                            size: compact ? 25 : 28,
                          )
                        : _FavoriteGlyph(
                            favorite: favorite,
                            size: player
                                ? 28
                                : desktopPlayer
                                ? 25
                                : compact
                                ? 21
                                : 23,
                            thin: player || desktopPlayer,
                            notched: notched,
                          ),
                  ),
                ),
              ),
              if (count != null)
                Positioned(
                  left: desktopPlayer
                      ? 19
                      : desktopRow
                      ? 24
                      : notched
                      ? (player ? 26 : 25)
                      : (player ? 32 : 26),
                  right: 0,
                  top: desktopPlayer
                      ? 6
                      : desktopRow
                      ? 5
                      : notched
                      ? (player ? 11 : 12)
                      : (player ? 8 : 6),
                  child: IgnorePointer(
                    child: ExcludeSemantics(
                      child: SizedBox(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            formatSongFavoriteCount(count),
                            key: ValueKey('song-favorite-count-${track.id}'),
                            style: TextStyle(
                              fontSize: desktopPlayer
                                  ? 10.5
                                  : (player ? 9.5 : 8),
                              height: 1,
                              fontWeight: desktopPlayer
                                  ? FontWeight.w600
                                  : FontWeight.w500,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                              color: favorite
                                  ? favoriteFeedbackColor(context)
                                  : desktopPlayer
                                  ? (desktopInk ?? Colors.white)
                                  : Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A recycled row can still be liked instantly. Its optional public aggregate
/// starts when the row is painted and scrolling has slowed.
class _FavoriteCount extends ConsumerStatefulWidget {
  const _FavoriteCount({required this.song, required this.builder});
  final SongCountIdentity song;
  final Widget Function(BuildContext, int?) builder;

  @override
  ConsumerState<_FavoriteCount> createState() => _FavoriteCountState();
}

class _FavoriteCountState extends ConsumerState<_FavoriteCount> {
  ArtworkViewportWork? _viewport;
  ArtworkWorkRequest? _work;
  bool _ready = false;
  bool _active = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final viewport = ArtworkViewportWork.maybeOf(
      context,
      () => mounted && _active ? context : null,
    );
    if (!ArtworkViewportWork.sameSurface(viewport, _viewport)) {
      _cancel();
      _viewport = viewport;
      _ready = false;
    }
    artworkWorkQueue.wake();
  }

  @override
  void didUpdateWidget(covariant _FavoriteCount oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song != widget.song) {
      _cancel();
      _ready = false;
    }
  }

  void _cancel() {
    _work?.cancel();
    _work = null;
  }

  @override
  void deactivate() {
    _active = false;
    _cancel();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
  }

  @override
  void dispose() {
    _cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final song = widget.song;
    final viewport = _viewport;
    if (viewport != null && !_ready) {
      // Existing values are safe to read synchronously. No subscription means
      // a new provider cannot enqueue a request for a fly-by row.
      final provider = songFavoriteCountProvider(song);
      if (ref.exists(provider) && ref.read(provider).hasValue) {
        _ready = true;
      } else {
        _work ??= artworkWorkQueue.schedule(
          ArtworkWorkPhase.detail,
          viewport,
          () async {
            _work = null;
            setState(() => _ready = true);
            await ref.read(provider.future);
          },
        );
      }
    }
    final count =
        (viewport == null || _ready
            ? ref.watch(songFavoriteCountProvider(song)).value
            : null) ??
        cachedSongFavoriteCount(ref, song);
    return widget.builder(context, count);
  }
}

/// The glyph commits immediately; only its small scale acknowledgment animates.
/// A cloud rollback therefore restores the outline on its first painted frame.
class _FavoriteGlyph extends StatefulWidget {
  const _FavoriteGlyph({
    required this.favorite,
    required this.size,
    this.thin = false,
    this.notched = false,
  });
  final bool favorite;
  final double size;
  final bool thin;
  final bool notched;
  @override
  State<_FavoriteGlyph> createState() => _FavoriteGlyphState();
}

class _FavoriteGlyphState extends State<_FavoriteGlyph>
    with SingleTickerProviderStateMixin {
  late final _motion = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 180),
    value: 1,
  );
  @override
  void didUpdateWidget(covariant _FavoriteGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.favorite != widget.favorite) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _motion.value = 1;
      } else {
        _motion.forward(from: 0);
      }
    }
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: _motion,
      builder: (_, child) => Transform.scale(
        scale: 1 + .12 * (1 - Curves.easeOutCubic.transform(_motion.value)),
        child: child,
      ),
      child: widget.notched
          ? OfficialCountHeart(
              key: const ValueKey('favorite-count-notched-heart'),
              favorite: widget.favorite,
              size: widget.size,
            )
          : Icon(
              widget.thin
                  ? (widget.favorite
                        ? CupertinoIcons.heart_fill
                        : CupertinoIcons.heart)
                  : widget.favorite
                  ? Icons.favorite_rounded
                  : Icons.favorite_border_rounded,
              size: widget.size,
            ),
    ),
  );
}

/// Bare glyphs still acknowledge the pointer immediately, while the existing
/// IconButton owns activation, keyboard access and the eventual cloud result.
class _FavoritePressFeedback extends StatefulWidget {
  const _FavoritePressFeedback({required this.child});
  final Widget child;
  @override
  State<_FavoritePressFeedback> createState() => _FavoritePressFeedbackState();
}

class _FavoritePressFeedbackState extends State<_FavoritePressFeedback> {
  bool _pressed = false;
  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (_) => setState(() => _pressed = true),
    onPointerUp: (_) => setState(() => _pressed = false),
    onPointerCancel: (_) => setState(() => _pressed = false),
    child: AnimatedScale(
      scale: _pressed ? .88 : 1,
      duration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : const Duration(milliseconds: 120),
      curve: Curves.easeOutCubic,
      child: widget.child,
    ),
  );
}
