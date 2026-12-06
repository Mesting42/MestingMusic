import '../../../shared/widgets/collection_track_search.dart';
import '../../../shared/widgets/playlist_loading.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import '../../../shared/widgets/beta_selection_controls.dart';
import 'library_collection_masthead.dart';
import 'platform_ranking_header.dart';
import '../../../shared/widgets/collection_play_all_button.dart';
import '../../../shared/widgets/beta_page_motion.dart';
import '../../../shared/widgets/music_list_footer.dart';
import '../../../shared/widgets/beta_content_insets.dart';
import '../../../shared/widgets/music_refresh_indicator.dart';
import '../../../shared/widgets/music_skeleton.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/track.dart';
import '../../../core/audio/playback_mode.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../experience/presentation/editorial_widgets.dart';
import '../data/platform_recommendations.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../platform_catalog_providers.dart';
import '../platform_recommendation_providers.dart';
import '../platform_browse_cache.dart';
import 'retained_platform_snapshot.dart';
import '../../auth/presentation/beta_login_navigation.dart';
import 'platform_design.dart';
import 'platform_feedback.dart';
import '../../../shared/widgets/automatic_song_paging.dart';
import '../../player/presentation/beta_playback_actions.dart';

/// Original md3Music's four discovery modules, rendered in the approved Mesting
/// visual language. Platform providers own ordering and provenance, not widgets.
class PlatformRecommendationHome extends ConsumerWidget {
  const PlatformRecommendationHome({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PlatformStyle(
    child: EditorialScroll(
      scene: BikiniScene.discover,
      onRefresh: () => refreshBrowse(ref, [
        if (ref.exists(platformFmProvider))
          () => ref.refresh(platformFmProvider.future),
        if (ref.exists(platformDailyProvider))
          () => ref.refresh(platformDailyProvider.future),
        if (ref.exists(platformDiscoveryProvider))
          () => ref.refresh(platformDiscoveryProvider.future),
        if (ref.exists(platformNewSongsProvider))
          () => ref.refresh(platformNewSongsProvider.future),
      ]),
      children: const [
        EditorialHeader('发现'),
        PlatformFmSection(),
        PlatformRecommendedSection(title: '每日推荐'),
        PlatformRecommendedSection(
          title: '刷歌推荐',
          kind: PlatformRecommendationKind.discover,
        ),
        PlatformRecommendedSection(title: '新歌速递', newSongs: true),
      ],
    ),
  );
}

class PlatformFmSection extends ConsumerWidget {
  const PlatformFmSection({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(platformAccountProvider).value != null;
    final station = ref.watch(platformFmStationProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EditorialSection(
          '私人 FM',
          onTap: () => Navigator.of(context).push(
            MestingPageRoute<void>(
              builder: (_) => const PlatformRecommendationDetail(
                kind: PlatformRecommendationKind.fm,
                title: '私人 FM',
              ),
            ),
          ),
        ),
        if (!signedIn)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 22),
            child: TextButton.icon(
              onPressed: () => openBetaLogin(context, redirect: '/music'),
              icon: const Icon(Icons.login),
              label: const Text('登录酷狗后查看猜你喜欢和实时推荐'),
            ),
          )
        else ...[
          if (!ref.watch(usesNeteaseProvider))
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
              child: Wrap(
                spacing: 8,
                children: [
                  for (final option in PlatformFmStation.values)
                    BetaSelectionChip(
                      label: Text(option.label),
                      selected: station == option,
                      onSelected: (_) => ref
                          .read(platformFmStationProvider.notifier)
                          .select(option),
                    ),
                ],
              ),
            ),
          const PlatformRecommendedSection(
            title: '',
            kind: PlatformRecommendationKind.fm,
          ),
        ],
      ],
    );
  }
}

class PlatformRecommendedSection extends ConsumerWidget {
  const PlatformRecommendedSection({
    required this.title,
    this.kind,
    this.newSongs = false,
    super.key,
  });
  final String title;
  final PlatformRecommendationKind? kind;
  final bool newSongs;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = kind == PlatformRecommendationKind.fm
        ? platformFmProvider
        : kind == PlatformRecommendationKind.discover
        ? platformDiscoveryProvider
        : newSongs
        ? platformNewSongsProvider
        : platformDailyProvider;
    final value = ref.watch(provider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title.isNotEmpty)
          EditorialSection(
            title,
            onTap: () => Navigator.of(context).push(
              MestingPageRoute<void>(
                builder: (_) => PlatformRecommendationDetail(
                  kind: kind,
                  title: title,
                  newSongs: newSongs,
                ),
              ),
            ),
          ),
        RetainedPlatformSnapshot(
          cacheKey:
              'home-recommend-${newSongs ? 'new' : kind?.name ?? 'daily'}',
          sweepOnLoad: true,
          value: value,
          artwork: (tracks) => tracks.map((track) => track.coverAsset),
          loading: () => MusicSkeletonLoading(
            label: title.isEmpty ? '歌曲推荐' : title,
            child: const MusicSkeletonRows(count: 4),
            onRetry: () => ref.invalidate(provider),
          ),
          error: (_, _) => EditorialEmpty(
            '暂时无法获取推荐',
            onRetry: () => ref.invalidate(provider),
          ),
          data: (tracks) => tracks.isEmpty
              ? EditorialEmpty(
                  '平台暂未返回内容',
                  onRetry: () => ref.invalidate(provider),
                )
              : Column(
                  children: [
                    for (final track in tracks.take(4))
                      EditorialTrackRow(
                        track: track,
                        contextTracks: tracks,
                        onPlay: () => _play(
                          context,
                          ref,
                          tracks,
                          tracks.indexOf(track),
                          kind,
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

Future<void> _play(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
  int index,
  PlatformRecommendationKind? kind,
) async {
  try {
    if (kind != null) {
      if (await playBetaSelection(context, ref, tracks[index])) {
        ref
            .read(platformRecommendationSessionProvider)
            .adoptCurrent(kind, tracks[index]);
      }
    } else {
      await playEditorialTrack(context, ref, tracks[index], tracks);
    }
  } catch (error) {
    if (context.mounted) showPlatformFailure(context, error);
  }
}

class PlatformRecommendationDetail extends ConsumerStatefulWidget {
  const PlatformRecommendationDetail({
    required this.title,
    this.kind,
    this.newSongs = false,
    super.key,
  });
  final String title;
  final PlatformRecommendationKind? kind;
  final bool newSongs;
  @override
  ConsumerState<PlatformRecommendationDetail> createState() =>
      _PlatformRecommendationDetailState();
}

class _PlatformRecommendationDetailState
    extends ConsumerState<PlatformRecommendationDetail> {
  Future<void> _playFmOrder(List<Track> tracks, PlaybackOrder order) async {
    final account = ref.read(platformAccountProvider).value;
    bool current() =>
        mounted && account == ref.read(platformAccountProvider).value;
    try {
      // Play through the FM session so the queue keeps its recommendation
      // ownership, feedback and refill even when order or repeat is changed.
      await ref
          .read(platformRecommendationSessionProvider)
          .start(
            PlatformRecommendationKind.fm,
            tracks,
            order.startIndex(tracks.length),
            order: order,
            ownerCurrent: current,
          );
    } catch (error) {
      if (mounted && current()) showPlatformFailure(context, error);
    }
  }

  final _extra = <Track>[];
  int _fixedVisible = 30;
  List<Track>? _mergedBase;
  List<Track> _mergedSnapshot = const [];
  int _mergedExtraCount = -1, _mergedGeneration = -1;
  bool _loading = false, _more = true;
  String? _error;
  (String?, String?, PlatformFmStation?)? _baseSignature;
  int _generation = 0;
  Set<String> _baseIds = {};
  List<Track>? _initialBase;
  bool _firstScreenReady = false, _preparingFirstScreen = false;
  String? _initialError;

  /// The FM preview is a small upstream batch, not a complete detail page.
  /// Stage enough unique recordings for the viewport, then publish once. A
  /// bounded loop and the no-progress check also handle exhausted/duplicate
  /// recommendations without an endless spinner or changing upstream order.
  Future<void> _prepareFirstScreen(List<Track> base, int minimum) async {
    final generation = _generation;
    final repository = ref.read(platformRecommendationsProvider);
    final station = ref.read(platformFmStationProvider);
    final staged = <Track>[];
    final ids = base.map((track) => track.id).toSet();
    var more = base.isNotEmpty;
    try {
      for (
        var request = 0;
        ids.length < minimum && more && request < 6;
        request++
      ) {
        final next = await repository.personalFm(
          station,
          first: false,
          anchor: staged.lastOrNull ?? base.lastOrNull,
        );
        if (!mounted || generation != _generation) return;
        final additions = next.where((track) => ids.add(track.id)).toList();
        staged.addAll(additions);
        more = additions.isNotEmpty;
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        _extra.addAll(staged);
        _more = more;
        _firstScreenReady = true;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _initialError = '推荐暂时无法读取');
      }
    } finally {
      if (mounted && generation == _generation) {
        _preparingFirstScreen = false;
      }
    }
  }

  void _resetBatches([List<Track>? base]) {
    _generation++;
    _loading = false;
    _extra.clear();
    _more = true;
    _error = null;
    _initialBase = base;
    _firstScreenReady = false;
    _preparingFirstScreen = false;
    _initialError = null;
  }

  void _stageFirstScreen(List<Track> base, double viewportHeight) {
    if (_preparingFirstScreen) return;
    _preparingFirstScreen = true;
    // Keep the existing bounded prefetch budget for the first viewport.
    final minimum = ((viewportHeight - 180) / 70).ceil().clamp(1, 40);
    final generation = _generation;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && generation == _generation) {
        unawaited(_prepareFirstScreen(base, minimum));
      }
    });
  }

  Future<void> _load() async {
    if (_loading || !_more) return;
    final generation = _generation;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repository = ref.read(platformRecommendationsProvider);
      final fresh = widget.kind == PlatformRecommendationKind.fm
          ? await repository.personalFm(
              ref.read(platformFmStationProvider),
              first: false,
              anchor: _extra.lastOrNull ?? _initialBase?.lastOrNull,
            )
          : await repository.discover(more: true);
      if (!mounted || generation != _generation) return;
      setState(() {
        final ids = {..._baseIds, ..._extra.map((e) => e.id)};
        final additions = fresh.where((e) => ids.add(e.id)).toList();
        _extra.addAll(additions);
        _more = additions.isNotEmpty;
      });
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = '加载失败，点击重试');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = widget.kind == PlatformRecommendationKind.fm
        ? platformFmProvider
        : widget.kind == PlatformRecommendationKind.discover
        ? platformDiscoveryProvider
        : widget.newSongs
        ? platformNewSongsProvider
        : platformDailyProvider;
    final value = ref.watch(provider);
    final isFm = widget.kind == PlatformRecommendationKind.fm;
    final account = ref.watch(platformAccountProvider).value;
    final signature = (
      account?.ownerId,
      account?.token,
      isFm ? ref.watch(platformFmStationProvider) : null,
    );
    if (_baseSignature != signature) {
      _baseSignature = signature;
      _resetBatches();
    }
    void retry() {
      setState(() => _resetBatches());
      ref.invalidate(provider);
    }

    return PlatformPageFrame(
      title: widget.title,
      headerInScroll: true,
      child: PlatformRankingScrollShell(
        title: widget.title,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final fmBase = isFm && !value.isLoading
                ? value.asData?.value
                : null;
            if (fmBase != null && !identical(fmBase, _initialBase)) {
              _resetBatches(fmBase);
            }
            final preparing =
                isFm &&
                !_firstScreenReady &&
                _initialError == null &&
                (value.isLoading || fmBase != null);
            if (preparing && fmBase != null) {
              _stageFirstScreen(fmBase, constraints.maxHeight);
            }
            // The same mounted placeholder spans the initial request and FM's
            // extra batches, then fades into the complete first viewport.
            final loading =
                preparing ||
                (value.isLoading && (!value.hasValue || value.isReloading));
            return PlaylistLoading(
              loading: loading,
              cover: true,
              playbackSecondaryCount: widget.kind == null ? 1 : 0,
              loadingLabel: widget.title,
              onRetry: retry,
              child: loading
                  ? const SizedBox.shrink()
                  : value.when(
                      // Keep the mounted list and its scroll offset during a refresh. The
                      // refresh owner paints the top indicator; continuation/artwork waits
                      // remain at the trailing frontier of this same viewport.
                      skipLoadingOnRefresh: true,
                      loading: () => const SizedBox.shrink(),
                      error: (_, _) =>
                          EditorialEmpty('推荐暂时无法读取', onRetry: retry),
                      data: (base) {
                        if (_initialError case final String error) {
                          return EditorialEmpty(error, onRetry: retry);
                        }
                        // Revealing thirty more rows must not re-index a fixed response of
                        // thousands of songs. Only a changed source snapshot/FM batch does.
                        if (!identical(base, _mergedBase) ||
                            _extra.length != _mergedExtraCount ||
                            _mergedGeneration != _generation) {
                          _mergedBase = base;
                          _mergedExtraCount = _extra.length;
                          _mergedGeneration = _generation;
                          _mergedSnapshot = <String, Track>{
                            for (final t in [...base, ..._extra]) t.id: t,
                          }.values.toList();
                          _baseIds = base.map((track) => track.id).toSet();
                        }
                        final tracks = _mergedSnapshot;
                        final visibleCount = widget.kind == null
                            ? _fixedVisible.clamp(0, tracks.length)
                            : tracks.length;
                        return MusicRefreshIndicator(
                          onRefresh: () async {
                            retry();
                            await ref.read(provider.future);
                          },
                          child: AutomaticSongPaging(
                            songListId:
                                'recommendations:${widget.kind?.name ?? 'daily'}:${widget.newSongs}',
                            fillInitialViewport:
                                widget.kind != PlatformRecommendationKind.fm,
                            enabled: widget.kind == null
                                ? visibleCount < tracks.length
                                : _more && !_loading && _error == null,
                            onLoadMore: widget.kind == null
                                ? () async {
                                    if (mounted) {
                                      setState(() => _fixedVisible += 30);
                                    }
                                  }
                                : _load,
                            child: ListView.builder(
                              cacheExtent: MediaQuery.sizeOf(context).height,
                              padding: EdgeInsets.only(
                                bottom: BetaContentInsets.musicBottomOf(
                                  context,
                                  180,
                                ),
                              ),
                              itemCount: visibleCount + 3,
                              itemBuilder: (context, index) {
                                if (index == 0) {
                                  return LibraryCollectionMasthead(
                                    title: widget.title,
                                    cover: tracks.firstOrNull?.coverAsset ?? '',
                                    total: tracks.length,
                                    showCount: false,
                                    search: CollectionTrackSearch(
                                      tracks: tracks,
                                      onSelected: (track) => playBetaSelection(
                                        context,
                                        ref,
                                        track,
                                      ),
                                    ),
                                  );
                                }
                                if (index == 1) {
                                  return Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      22,
                                      8,
                                      22,
                                      12,
                                    ),
                                    child: PlaylistSongToolbar(
                                      playLeading:
                                          widget.kind == null ||
                                          (isWindowsDesktop && isFm),
                                      playKey: const ValueKey(
                                        'recommendation-play-all',
                                      ),
                                      total: widget.kind == null
                                          ? tracks.length
                                          : null,
                                      loadedCount: widget.kind == null
                                          ? null
                                          : tracks.length,
                                      // A streaming feed keeps its refill session.
                                      label: widget.kind == null
                                          ? '播放全部'
                                          : '播放推荐',
                                      onPlayWithOrder: tracks.isEmpty
                                          ? null
                                          : isWindowsDesktop && isFm
                                          ? (order) =>
                                                _playFmOrder(tracks, order)
                                          : widget.kind == null
                                          ? (order) => playBetaCollection(
                                              context,
                                              ref,
                                              tracks,
                                              order,
                                            )
                                          : null,
                                      onPlay:
                                          tracks.isEmpty || widget.kind == null
                                          ? null
                                          : () => _play(
                                              context,
                                              ref,
                                              tracks,
                                              0,
                                              widget.kind,
                                            ),
                                    ),
                                  );
                                }
                                index -= 2;
                                if (index < visibleCount) {
                                  return EditorialTrackRow(
                                    track: tracks[index],
                                    contextTracks: tracks,
                                    onPlay: () => _play(
                                      context,
                                      ref,
                                      tracks,
                                      index,
                                      widget.kind,
                                    ),
                                  );
                                }
                                if (_loading) {
                                  return const _RecommendationLoading();
                                }
                                if (_error != null) {
                                  return TextButton(
                                    onPressed: _load,
                                    child: Text(_error!),
                                  );
                                }
                                if (tracks.isEmpty) {
                                  return const EditorialEmpty('平台暂未返回歌曲');
                                }
                                return (widget.kind != null && _more) ||
                                        visibleCount < tracks.length
                                    ? const SizedBox(height: 12)
                                    : const MusicListEnd();
                              },
                            ),
                          ),
                        );
                      },
                    ),
            );
          },
        ),
      ),
    );
  }
}

/// List loading keeps the page's own background visible, including the footer.
class _RecommendationLoading extends StatelessWidget {
  const _RecommendationLoading();
  @override
  Widget build(BuildContext context) =>
      const PlaylistLoading(loading: true, child: SizedBox.shrink());
}
