import '../../music_platform/data/linked_music_mvs.dart';
import '../../music_platform/linked_music_providers.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../themes/beta_appearance.dart';
import 'dart:math' as math;
import 'package:flutter/services.dart';
import '../../../shared/widgets/beta_edge_back.dart';
import '../../kugou_together/kugou_friend_listen_page.dart';
import '../../player/presentation/milk_tea_artwork.dart';
import '../../player/presentation/milk_tea_falling_decorations.dart';
import '../../themes/theme_pack/theme_pack.dart';
import '../../themes/theme_pack/bikini_scene.dart';
import 'player_swipe_to_comments.dart';
import '../../player/sharing/song_share_sheet.dart';
import '../../music_platform/netease/fallback/netease_source_picker.dart';
import '../../music_platform/presentation/kugou_song_artist_follow.dart';
import '../../music_platform/presentation/platform_comments_page.dart';
import '../../music_platform/presentation/source_comments_page.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../downloads/audio_downloads_page.dart';
import '../../audiobooks/audiobook_models.dart';
import '../../auth/account_capabilities.dart';
import '../../auth/presentation/beta_login_navigation.dart';
import 'player_queue_panel.dart';
import '../../queue/presentation/beta_playback_queue.dart';
import 'player_surface_theme.dart';
import '../../themes/listening_atmosphere.dart';
import 'dart:async';
import '../../../shared/models/track.dart';
import '../../music_platform/netease/together/netease_together_panel.dart';
import '../../music_platform/netease/together/netease_together_player_header.dart';
import '../../music_platform/netease/messages/netease_messages_repository.dart';
import '../../music_platform/netease/together/netease_together_controller.dart';
import '../../music_platform/netease/together/netease_together_exit.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, ValueListenable, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/beta_music_chrome_scope.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../library/presentation/favorite_toggle_button.dart';
import '../../player/player_visual_style.dart';
import '../../player/player_fullscreen_cover.dart';
import '../../player/presentation/player_visual_stages.dart';
import '../../playlists/presentation/add_to_playlist_sheet.dart';
import '../../music_platform/platform_recommendation_providers.dart';
import 'apple_player_controls.dart';
import 'immersive_lyrics.dart';
import 'fullscreen_lyrics_stage.dart';
import '../../lyrics/presentation/lyric_timing_tools.dart';
import 'player_pull_to_dismiss.dart';
import 'player_more_menu.dart';
import 'player_orientation_transition.dart';
import 'player_glass_button.dart';
import '../../lyrics/visuals/lyric_stage_options.dart';
import '../../settings/presentation/music_sleep_timer_sheet.dart';
import '../../music_platform/presentation/music_effects_page.dart';
import '../../music_platform/presentation/music_mv_page.dart';
import '../../auth/presentation/beta_welcome_page.dart';
import 'player_chrome_reveal.dart';
import 'player_content_transition.dart';
import 'player_stage_transition.dart';
import 'player_album_backdrop.dart';
import 'player_fullscreen_backdrop.dart';
import 'player_light_sweep.dart';
import 'player_artwork_transition.dart';
import '../../themes/music_typography.dart';

/// THESIS: Artwork and lyrics lead; shared Apple transport recedes below them.
/// PALETTE: Cover-derived blur, a dark readability veil, white transport, red
/// selection. CLASSIC retains its grey turntable; other stages retain motion.
/// GEOMETRY: One bounded column, generous artwork, compact song identity.
/// BEHAVIOR: One audio handler; short windows scroll without squeezing controls.
/// ACCESS: TextScaler, native button targets, reduced motion, semantic actions.
// Use the same recording rules as the detail page. Pending or failed
// lookups leave the direct route available so its normal retry UI can work.
final _playerMvAvailability = StreamProvider.autoDispose
    .family<LinkedMusicMvs, Track>((ref, track) {
      return discoverLinkedMusicMvs(
        track,
        isCurrent: () => ref.mounted,
        repositories: (source) =>
            ref.read(linkedMvSourceProvider(source).future),
      );
    });

class BetaNowPlayingPage extends ConsumerStatefulWidget {
  const BetaNowPlayingPage({
    this.lyricsInitially = false,
    this.queueInitially = false,
    this.togetherInitially = false,
    this.togetherInvitee,
    this.togetherInvitation,
    this.onEmbeddedDismiss,
    this.detailNotice,
    super.key,
  });
  final bool lyricsInitially;

  /// The retained Music tab owns its own lyrics history entry.
  final VoidCallback? onEmbeddedDismiss;
  final Widget? detailNotice;

  /// Used by the read-only diagnostic runner to enter the same production
  /// queue surface without synthesizing a tap or changing the audio owner.
  final bool queueInitially;
  final bool togetherInitially;
  final NeteasePerson? togetherInvitee;
  final String? togetherInvitation;
  @override
  ConsumerState<BetaNowPlayingPage> createState() => _BetaNowPlayingPageState();
}

typedef _FullscreenLyricsSession = ({
  bool originLandscape,
  bool? returnLandscape,
});

class _BetaNowPlayingPageState extends ConsumerState<BetaNowPlayingPage> {
  late bool _lyrics = widget.lyricsInitially;
  late bool _queue = widget.queueInitially;
  double _direction = 1;
  StreamSubscription<String>? _commands;
  bool _routeExitRequested = false;
  bool _orientationRequested = false;
  int _orientationEpoch = 0;
  final _orientationStage = GlobalKey<PlayerOrientationTransitionState>();
  final _orientationArtwork = GlobalKey();
  PlayerOrientationRequest? _orientationChange;
  bool _landscapeControls = false;
  bool _landscapeComments = false;
  (TrackSource, String)? _backdropRecording;

  bool get _androidPlayer =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  final _fullscreenSession = ValueNotifier<_FullscreenLyricsSession?>(null);
  bool get _fullscreenLyrics => _fullscreenSession.value != null;
  Timer? _fullscreenReturnDeadline;
  late final PlayerChromeReveal _chromeReveal;
  NeteaseTogetherController? _togetherController;
  bool _togetherActive = false;
  void _roomVisibilityChanged() {
    final active = _togetherController?.active == true;
    if (mounted && active != _togetherActive) {
      setState(() => _togetherActive = active);
    }
  }

  void _showLyrics(bool show) => setState(() {
    _direction = show ? 1 : -1;
    _lyrics = show;
    _queue = false;
    _landscapeControls = false;
    _landscapeComments = false;
  });
  void _dismissPlayer() {
    if (widget.onEmbeddedDismiss case final dismiss?) {
      dismiss();
      return;
    }
    if (_routeExitRequested || ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    _routeExitRequested = true;
    // Together entries can arrive on a local chat/feature Navigator route.
    // Dismiss that actual route as well as GoRouter-owned player routes.
    final navigator = Navigator.of(context);
    navigator.canPop() ? navigator.pop() : context.go('/music/recommend');
  }

  @override
  void initState() {
    super.initState();
    _chromeReveal = ref.read(playerChromeRevealProvider)..claim(this);
    // Only room appearance/disappearance affects the player's height budget;
    // heartbeats and duration updates remain inside the small room island.
    ref.listenManual(neteaseTogetherControllerProvider, (_, next) {
      _togetherController?.removeListener(_roomVisibilityChanged);
      _togetherController = next;
      next?.addListener(_roomVisibilityChanged);
      _roomVisibilityChanged();
    }, fireImmediately: true);
    _commands = ref.read(audioHandlerProvider).userCommandStream.listen((
      command,
    ) {
      if (command == 'skipNext') _direction = 1;
      if (command == 'skipPrevious') _direction = -1;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _chromeReveal.publish(this, 0);
      if (mounted && widget.togetherInitially) _openInitialTogether();
    });
  }

  Future<void> _openInitialTogether() async {
    final controller = ref.read(neteaseTogetherControllerProvider);
    await controller?.restore();
    if (mounted &&
        (controller?.active != true ||
            widget.togetherInvitee != null ||
            widget.togetherInvitation != null)) {
      await showNeteaseTogetherPanel(
        context,
        invitee: widget.togetherInvitee,
        invitation: widget.togetherInvitation,
      );
    }
  }

  @override
  void dispose() {
    final previousPlayer = _chromeReveal.release(this);
    if (previousPlayer != null) {
      // Restore after the route's disposal phase; a newer entry can claim the
      // signal in the meantime, in which case publish safely ignores this.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _chromeReveal.publish(previousPlayer, 0);
      });
    }
    _togetherController?.removeListener(_roomVisibilityChanged);
    _commands?.cancel();
    _fullscreenReturnDeadline?.cancel();
    _fullscreenSession.dispose();
    if (_orientationRequested) unawaited(_requestOrientation(const []));
    super.dispose();
  }

  void _toggleQueue() => setState(() {
    _queue = !_queue;
    _landscapeControls = false;
    _landscapeComments = false;
  });

  Future<void> _requestOrientation(List<DeviceOrientation> orientations) async {
    try {
      await SystemChrome.setPreferredOrientations(orientations);
    } on PlatformException {
      // The host may reject an orientation request for its current window.
    } on MissingPluginException {
      // Desktop previews still follow the actual window orientation.
    }
  }

  /// Give the in-app animation its first paint before Android rotates the
  /// activity. A second tap or a dismissed route supersedes a pending request.
  void _applyOrientation(
    List<DeviceOrientation> orientations, {
    bool paintBeforeRotation = false,
  }) {
    final epoch = ++_orientationEpoch;
    if (!paintBeforeRotation && MediaQuery.disableAnimationsOf(context)) {
      unawaited(_requestOrientation(orientations));
      return;
    }
    unawaited(() async {
      if (paintBeforeRotation) {
        // Portrait still shows the player, so a single frame can stabilize
        // the overlay before the platform captures it for rotation.
        WidgetsBinding.instance.ensureVisualUpdate();
        await WidgetsBinding.instance.endOfFrame;
      } else {
        await waitForPlayerTransitionFrames();
      }
      if (mounted && !_routeExitRequested && epoch == _orientationEpoch) {
        await _requestOrientation(orientations);
      }
    }());
  }

  void _setLandscape(bool landscape) {
    final stage = _orientationStage.currentState;
    final reduced = MediaQuery.disableAnimationsOf(context);
    _orientationChange = reduced || stage == null
        ? null
        : PlayerOrientationRequest(
            landscape: landscape,
            track: ref.read(currentTrackProvider),
            viewport: stage.viewport,
            artwork: stage.visibleArtworkBounds,
          );
    _orientationRequested = true;
    _showLyrics(false);
    _applyOrientation(
      landscape
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
  }

  Widget _measureOrientationCover(Track track, Widget child) => Opacity(
    key: _orientationArtwork,
    opacity:
        _orientationChange?.track.id == track.id &&
            _orientationChange?.artwork != null
        ? 0
        : 1,
    child: child,
  );

  void _openFullscreenLyrics() {
    if (_fullscreenLyrics) return;
    final landscape = _isLandscape(context);
    _fullscreenSession.value = (
      originLandscape: landscape,
      returnLandscape: null,
    );
    // Paint the cover immediately. Android can then rotate this surface
    // without capturing a briefly composed portrait lyric stage.
    if (!landscape || !_orientationRequested) {
      _orientationRequested = true;
      // The cover still needs to paint when the system disables animations.
      _applyOrientation(
        fullscreenLandscapeOrientations,
        paintBeforeRotation: !landscape,
      );
    }
  }

  void _exitFullscreenLyrics([Orientation? direction]) {
    final session = _fullscreenSession.value;
    if (session == null || session.returnLandscape != null) return;
    final landscape = direction == null
        ? session.originLandscape
        : direction == Orientation.landscape;
    if (direction != null) _showLyrics(false);
    final target = (
      originLandscape: session.originLandscape,
      returnLandscape: landscape,
    );
    _fullscreenSession.value = target;
    _orientationRequested = true;
    _applyOrientation(
      landscape
          ? fullscreenLandscapeOrientations
          : const [DeviceOrientation.portraitUp],
    );

    if (_isLandscape(context) == landscape) {
      _finishFullscreenExit();
      return;
    }
    // Fixed-size or managed windows can reject a rotation. Keep a way back
    // to the player and supersede any outstanding orientation request.
    _fullscreenReturnDeadline = Timer(fullscreenRotationTimeout, () {
      if (!mounted || _fullscreenSession.value != target) return;
      _applyOrientation(
        _isLandscape(context)
            ? fullscreenLandscapeOrientations
            : const [DeviceOrientation.portraitUp],
      );
      _finishFullscreenExit();
    });
  }

  void _finishFullscreenExit() {
    _fullscreenReturnDeadline?.cancel();
    _fullscreenReturnDeadline = null;
    _fullscreenSession.value = null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final pending = _fullscreenSession.value;
    final target = pending?.returnLandscape;
    if (target == null || _isLandscape(context) != target) return;
    // Reveal on the next frame so the resized player has laid out beneath
    // the cover. A canceled or superseded session cannot dismiss the stage.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _fullscreenSession.value == pending &&
          _isLandscape(context) == target) {
        _finishFullscreenExit();
      }
    });
  }

  void _close() {
    if (_fullscreenLyrics) {
      _exitFullscreenLyrics();
      return;
    }
    if (_androidPlayer && _isLandscape(context)) {
      // The landscape player is a view of the same route. Unwind the
      // orientation before allowing system or edge Back to pop the route.
      if (_orientationChange?.landscape != false) _setLandscape(false);
      return;
    }
    if (_isLandscape(context) && (_landscapeControls || _landscapeComments)) {
      _showLyrics(true);
      return;
    }
    if (_queue) {
      _toggleQueue();
      return;
    }
    if (_lyrics && !_isLandscape(context)) {
      if (widget.onEmbeddedDismiss != null) {
        _dismissPlayer();
      } else {
        _showLyrics(false);
      }
      return;
    }
    _dismissPlayer();
  }

  bool _isLandscape(BuildContext context) =>
      MediaQuery.orientationOf(context) == Orientation.landscape &&
      MediaQuery.sizeOf(context).width >= 480;

  @override
  Widget build(BuildContext context) {
    ref.listen(
      currentTrackProvider.select((track) => (track.source, track.id)),
      (_, recording) {
        final request = _orientationChange;
        final clearOrientation =
            request != null &&
            (request.track.source, request.track.id) != recording;
        if (_backdropRecording != null || clearOrientation) {
          setState(() {
            _backdropRecording = null;
            if (clearOrientation) _orientationChange = null;
          });
        }
      },
    );
    final track = ref.watch(currentTrackProvider);
    final style = ref.watch(playerVisualStyleProvider);
    // Buffer/position publications do not change the full artwork page. Keep
    // the transport's detailed subscriptions local to its own controls.
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final landscape = _isLandscape(context);
    final fullscreenCover =
        _androidPlayer && ref.watch(playerFullscreenCoverProvider);
    final recording = (track.source, track.id);
    final showComments = landscape && _landscapeComments;
    final backdropVisible =
        fullscreenCover && !showComments && _backdropRecording == recording;
    final padding = MediaQuery.paddingOf(context);
    // SafeArea can be asymmetric on a phone with a side cutout. The grip
    // follows the full screen's center while the two panes stay inside it.
    final handleOffset = (padding.right - padding.left) / 2;
    final detail = !landscape && (_lyrics || _queue);
    final milkTeaCover =
        style == PlayerVisualStyle.milkTea && !detail && !landscape;
    final classic = style == PlayerVisualStyle.classic && !detail && !landscape;
    final theme = Theme.of(context);
    final bikini = hasBikiniTheme(context) && !landscape;
    // The art transition keeps the selected cover style. The active theme
    // owns the surrounding surface, navigation, and transport.
    final milkTea = milkTeaCover && !bikini;
    // Lyrics and queue keep their established high-contrast reading surface.
    final brightWater =
        milkTea || (bikini && !detail && theme.brightness == Brightness.light);
    // Both header buttons sit on the same theme accent surface.
    final navigationInk = showComments || backdropVisible
        ? Colors.white
        : bikini
        ? theme.colorScheme.onPrimaryContainer
        : milkTea
        ? const Color(0xFF172F4D)
        : brightWater
        ? theme.colorScheme.onSurface
        : Colors.white;
    final appearance = backdropVisible
        ? PlayerSurfaceAppearance.dark
        : switch ((milkTea, brightWater, bikini, classic)) {
            (true, _, _, _) => PlayerSurfaceAppearance.milkTea,
            (_, true, _, _) => PlayerSurfaceAppearance.waterLight,
            // The island theme keeps the classic player's button treatment.
            (_, _, true, true) => PlayerSurfaceAppearance.waterDarkClassic,
            (_, _, true, _) => PlayerSurfaceAppearance.waterDark,
            (_, _, _, true) => PlayerSurfaceAppearance.classic,
            _ => PlayerSurfaceAppearance.dark,
          };
    final page = BetaMusicChromeCover(
      player: true,
      enabled: widget.onEmbeddedDismiss == null,
      child: Theme(
        data: playerAppearanceTheme(
          theme,
          showComments ? PlayerSurfaceAppearance.dark : appearance,
        ),
        child: Builder(
          builder: (context) => PlayerPullToDismiss(
            onDismiss: _dismissPlayer,
            onProgress: (value) => _chromeReveal.publish(this, value),
            child: BetaEdgeBack(
              onBack: _close,
              child: _FullscreenPlayerScaffold(
                session: _fullscreenSession,
                canPop:
                    !(landscape && _androidPlayer) &&
                    (widget.onEmbeddedDismiss != null ||
                        (!detail &&
                            !_queue &&
                            !(landscape &&
                                (_landscapeControls || _landscapeComments)))),
                onPop: (didPop) {
                  if (didPop) _routeExitRequested = true;
                  if (!didPop) _close();
                },
                backgroundColor: showComments
                    ? const Color(0xFF17191F)
                    : milkTea
                    ? const Color(0xFF9BECEF)
                    : bikini
                    ? theme.colorScheme.surface
                    : const Color(0xFF17191F),
                onExit: _exitFullscreenLyrics,
                onExitTo: _exitFullscreenLyrics,
                child: PlayerOrientationTransition(
                  key: _orientationStage,
                  request: _orientationChange?.track.id == track.id
                      ? _orientationChange
                      : null,
                  landscape: landscape,
                  artworkAnchor: _orientationArtwork,
                  onFinished: (request) {
                    if (identical(_orientationChange, request)) {
                      setState(() => _orientationChange = null);
                    }
                  },
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Positioned.fill(
                        child: showComments
                            ? PlayerAlbumBackdrop(track: track)
                            : milkTea
                            ? const MilkTeaPlayerBackground()
                            : bikini
                            ? BikiniSceneView(
                                scene: BikiniScene.player,
                                showCharacters: false,
                                showBeam: !detail,
                                layout: BikiniSceneLayout.water,
                              )
                            : classic
                            ? const ColoredBox(color: Color(0xFFAAA9AA))
                            : PlayerAlbumBackdrop(track: track),
                      ),
                      if (!bikini && !milkTea && !landscape)
                        const Positioned.fill(
                          child: ListeningAtmosphereLayer(),
                        ),
                      if (!bikini &&
                          style != PlayerVisualStyle.cover &&
                          !classic &&
                          !detail &&
                          !landscape)
                        Positioned.fill(
                          child: PlayerStyleAtmosphere(style: style),
                        ),
                      if (showComments || ((!bikini && !milkTea) || detail))
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: showComments
                                    ? const [
                                        Color(0x7514161C),
                                        Color(0x9914161C),
                                        Color(0xC014161C),
                                      ]
                                    : classic
                                    ? const [
                                        Color(0x08000000),
                                        Color(0x66000000),
                                        Color(0xE817191D),
                                      ]
                                    : landscape
                                    ? const [
                                        Color(0x3314161C),
                                        Color(0x6614161C),
                                        Color(0xB814161C),
                                      ]
                                    : [
                                        Color(
                                          _togetherActive
                                              ? 0x9916191B
                                              : 0x6616191B,
                                        ),
                                        const Color(0x8816191B),
                                        const Color(0xF216191D),
                                      ],
                                stops: const [0, .58, 1],
                              ),
                            ),
                          ),
                        ),
                      if (bikini && !detail)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          height: MediaQuery.viewPaddingOf(context).bottom + 8,
                          child: ColoredBox(
                            color: Theme.of(context).colorScheme.surface,
                          ),
                        ),
                      if (!bikini && !milkTea && !detail && !landscape)
                        Positioned.fill(
                          child: PlayerLightSweep(playing: playing),
                        ),
                      if (fullscreenCover)
                        Positioned.fill(
                          // The key belongs to the Stack child: decorative
                          // layers before it come and go when changing pages.
                          key: ValueKey(('fullscreen-cover-layer', recording)),
                          child: Offstage(
                            offstage: showComments,
                            child: PlayerFullscreenBackdrop(
                              track: track,
                              onAvailabilityChanged: (available) {
                                final next = available ? recording : null;
                                if (mounted && _backdropRecording != next) {
                                  setState(() => _backdropRecording = next);
                                }
                              },
                            ),
                          ),
                        ),
                      SafeArea(
                        child: LayoutBuilder(
                          builder: (context, bounds) {
                            if (landscape) {
                              return _landscapePlayer(
                                context,
                                track: track,
                                playing: playing,
                                foreground: navigationInk,
                                handleOffset: handleOffset,
                                backdropVisible: backdropVisible,
                                fullscreenCover: fullscreenCover,
                              );
                            }
                            final scaled =
                                (MediaQuery.textScalerOf(context).scale(24) -
                                        24)
                                    .clamp(0.0, 96.0);
                            final minimum =
                                (bikini ? 685.0 : 700.0) +
                                scaled * 2 +
                                (_togetherActive ? (classic ? 144 : 112) : 0);
                            final surface = _queue
                                ? PlayerSurface.queue
                                : _lyrics
                                ? PlayerSurface.lyrics
                                : PlayerSurface.cover;
                            final metadataInk = backdropVisible
                                ? Colors.white
                                : milkTea
                                ? const Color(0xFF172F4D)
                                : brightWater
                                ? theme.colorScheme.onSurface
                                : Colors.white;
                            final content = Center(
                              child: SizedBox(
                                width: 560,
                                child: Column(
                                  children: [
                                    const SizedBox(height: 8),
                                    PlayerDismissHandle(onTap: _dismissPlayer),
                                    Expanded(
                                      child: PlayerStageTransition(
                                        surface: surface,
                                        coverActions: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Padding(
                                              // Keep the growing lenses inside the
                                              // stage clip and clear of the artwork.
                                              padding: const EdgeInsets.all(
                                                PlayerGlassButton
                                                    .artworkHeaderClearance,
                                              ),
                                              child: Row(
                                                children: [
                                                  PlayerGlassButton(
                                                    foreground: navigationInk,
                                                    menuMaterial: true,
                                                    key: const ValueKey(
                                                      'player-dismiss-glass',
                                                    ),
                                                    artworkHeader: true,
                                                    label: '收起播放器',
                                                    onPressed: _close,
                                                    icon: CupertinoIcons
                                                        .chevron_down,
                                                  ),
                                                  const Spacer(),
                                                  _more(
                                                    context,
                                                    foreground: navigationInk,
                                                    artworkHeader: true,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            NeteaseTogetherPlayerHeader(
                                              foreground: brightWater || classic
                                                  ? const Color(0xFF17191F)
                                                  : Colors.white,
                                              onManage: () =>
                                                  showNeteaseTogetherPanel(
                                                    context,
                                                  ),
                                            ),
                                          ],
                                        ),
                                        coverMetadata: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                    26,
                                                    0,
                                                    26,
                                                    0,
                                                  ),
                                              child: Row(
                                                children: [
                                                  Expanded(
                                                    child: _Identity(
                                                      track: track,
                                                      title: track.title,
                                                      artist: track.artist,
                                                      direction: _direction,
                                                      foreground: metadataInk,
                                                    ),
                                                  ),
                                                  if (track.isPreview)
                                                    Padding(
                                                      padding:
                                                          const EdgeInsets.only(
                                                            left: 8,
                                                          ),
                                                      child: Text(
                                                        '试听',
                                                        key: const ValueKey(
                                                          'player-official-preview',
                                                        ),
                                                        style: TextStyle(
                                                          color: metadataInk,
                                                          fontSize: 12,
                                                        ),
                                                      ),
                                                    ),
                                                  const SizedBox(width: 12),
                                                  FavoriteToggleButton(
                                                    track: track,
                                                    player: true,
                                                    milkTeaEffect: milkTea,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            if (bikini)
                                              SizedBox(
                                                height: 78,
                                                width: double.infinity,
                                                child: BikiniSceneView(
                                                  scene: BikiniScene.player,
                                                  layout:
                                                      BikiniSceneLayout.shore,
                                                  playing: playing,
                                                ),
                                              ),
                                          ],
                                        ),
                                        detailMetadata: Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  _Identity(
                                                    track: track,
                                                    title: track.title,
                                                    artist: track.artist,
                                                    direction: _direction,
                                                    small: true,
                                                  ),
                                                  ?widget.detailNotice,
                                                ],
                                              ),
                                            ),
                                            FavoriteToggleButton(
                                              track: track,
                                              player: true,
                                              compact: true,
                                            ),
                                            _more(
                                              context,
                                              foreground: navigationInk,
                                            ),
                                          ],
                                        ),
                                        artwork: _PlayerStageArt(
                                          detail: detail,
                                          onTap: detail
                                              ? () => _showLyrics(false)
                                              : () => _showLyrics(true),
                                          child: _measureOrientationCover(
                                            track,
                                            PlayerArtworkTransition(
                                              roomRecord:
                                                  _togetherActive && !detail,
                                              direction: _direction,
                                              style: style,
                                              track: track,
                                              playing: playing,
                                            ),
                                          ),
                                        ),
                                        smallArtwork:
                                            style == PlayerVisualStyle.cover
                                            ? null
                                            : _PlayerStageArt(
                                                detail: true,
                                                onTap: () => _showLyrics(false),
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  child: TrackArtwork(
                                                    track: track,
                                                    width: 48,
                                                    height: 48,
                                                    fit: BoxFit.cover,
                                                  ),
                                                ),
                                              ),
                                        detail: _queue
                                            ? const PlayerQueuePanel(
                                                key: ValueKey(
                                                  'player-queue-panel',
                                                ),
                                              )
                                            : _lyrics
                                            ? ImmersiveLyrics(
                                                onReturnToCover: () =>
                                                    _showLyrics(false),
                                                referenceDesign: true,
                                                key: ValueKey((
                                                  'immersive-lyrics',
                                                  track.id,
                                                )),
                                              )
                                            : null,
                                      ),
                                    ),
                                    _PlayerControlSurface(
                                      shore: bikini && !detail,
                                      child: ApplePlayerControls(
                                        lyricsActive: _lyrics && !_queue,
                                        queueActive: _queue,
                                        onToggleLyrics: () =>
                                            _showLyrics(_queue || !_lyrics),
                                        onToggleQueue: _toggleQueue,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                            return bounds.maxHeight < minimum
                                ? SingleChildScrollView(
                                    child: SizedBox(
                                      height: minimum,
                                      child: content,
                                    ),
                                  )
                                : content;
                          },
                        ),
                      ),
                      if (milkTea)
                        const Positioned.fill(
                          child: MilkTeaFallingDecorations(),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return PlayerSwipeToComments(
      enabled: !landscape && !detail,
      onOpenComments: () => _openComments(context),
      child: page,
    );
  }

  /// Wide phones and tablets keep artwork mounted while the shared panels
  /// switch on the other side. Their transport still uses the same handler.
  /// Keep the default right pane dedicated to reading. Queue and transport
  /// are separate right-hand views, so the cover keeps the same geometry.
  Widget _landscapePlayer(
    BuildContext context, {
    required Track track,
    required bool playing,
    required Color foreground,
    required double handleOffset,
    required bool backdropVisible,
    required bool fullscreenCover,
  }) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1120),
      child: LayoutBuilder(
        builder: (context, viewport) {
          final inset = (viewport.maxWidth * .065).clamp(16.0, 64.0);
          final gap = (viewport.maxWidth * .04).clamp(16.0, 38.0);
          final surface = _landscapeComments
              ? PlayerSurface.comments
              : _queue
              ? PlayerSurface.queue
              : _landscapeControls
              ? PlayerSurface.cover
              : PlayerSurface.lyrics;
          final listQueue = _androidPlayer && surface == PlayerSurface.queue;
          final listComments =
              _androidPlayer && surface == PlayerSurface.comments;
          final browsingList = listQueue || listComments;
          final showHandle =
              !browsingList &&
              !(fullscreenCover && surface == PlayerSurface.lyrics);
          final paneWidth = viewport.maxWidth - inset * 2;
          final leftWidth = math.max(144.0, paneWidth * .36);
          final toolbarWidth = math.min(leftWidth, 138.0);
          final discTint = PlayerGlassButton.landscapeDiscTint(foreground);
          List<Widget> tools({bool compact = false}) => [
            PlayerGlassButton(
              label: '全屏歌词',
              compactDisc: compact,
              foreground: foreground,
              glassTint: compact
                  ? discTint
                  : PlayerGlassButton.landscapeGlassTint,
              menuMaterial: true,
              icon: Icons.open_in_full_rounded,
              onPressed: _openFullscreenLyrics,
            ),
            FavoriteToggleButton(
              track: track,
              compact: true,
              showCount: false,
              buttonForeground: compact ? foreground : null,
              buttonBuilder: (label, glyph, onPressed) =>
                  PlayerGlassButton.custom(
                    label: label,
                    compactDisc: compact,
                    glyph: glyph,
                    glassTint: compact
                        ? discTint
                        : PlayerGlassButton.landscapeGlassTint,
                    menuMaterial: true,
                    onPressed: onPressed,
                  ),
            ),
            if (!compact) _more(context, foreground: foreground),
          ];
          return Padding(
            padding: EdgeInsets.fromLTRB(inset, 0, inset, 10),
            child: Column(
              children: [
                if (showHandle)
                  SizedBox(
                    height: 28,
                    width: double.infinity,
                    child: Semantics(
                      button: true,
                      label: '收起播放器',
                      child: InkWell(
                        onTap: _dismissPlayer,
                        child: Center(
                          child: Transform.translate(
                            offset: Offset(handleOffset, 0),
                            child: DecoratedBox(
                              key: const ValueKey('landscape-player-handle'),
                              decoration: BoxDecoration(
                                color: foreground.withValues(alpha: .54),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: const SizedBox(width: 34, height: 4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, content) {
                      final leftIdentity = backdropVisible;
                      final side = math.min(
                        460.0,
                        listComments
                            ? math.min(leftWidth * .94, content.maxHeight * .82)
                            : math.min(
                                content.maxWidth * .43,
                                content.maxHeight * .9,
                              ),
                      );
                      final cover =
                          listComments || (!listQueue && !backdropVisible)
                          ? SizedBox.square(
                              dimension: side,
                              child: _measureOrientationCover(
                                track,
                                PlayerArtworkTransition(
                                  key: const ValueKey(
                                    'landscape-player-artwork',
                                  ),
                                  direction: _direction,
                                  style: PlayerVisualStyle.cover,
                                  track: track,
                                  playing: playing,
                                ),
                              ),
                            )
                          : null;
                      final identity = _Identity(
                        title: track.title,
                        artist: track.artist,
                        direction: _direction,
                        small: true,
                        landscape: true,
                        foreground: foreground,
                        centered: browsingList,
                      );
                      Widget browseLayout(
                        Widget panel, {
                        required Widget left,
                      }) => Row(
                        key: const ValueKey('landscape-player-split'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SizedBox(width: leftWidth, child: left),
                          SizedBox(width: gap),
                          Expanded(
                            child: Column(
                              children: [
                                // One reachable surface switch on every page,
                                // including comments when the provider is loading.
                                Align(
                                  alignment: AlignmentDirectional.centerEnd,
                                  child: _more(
                                    context,
                                    foreground: foreground,
                                    landscapeList: true,
                                  ),
                                ),
                                Expanded(child: ClipRect(child: panel)),
                              ],
                            ),
                          ),
                        ],
                      );

                      if (listQueue) {
                        return BetaPlaybackQueue(
                          key: const ValueKey('player-queue-panel'),
                          immersive: true,
                          bottomClearance: 6,
                          landscapeLayout: (management, recordings) =>
                              browseLayout(
                                recordings,
                                left: Center(
                                  child: SingleChildScrollView(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Center(
                                          child: SizedBox(
                                            width: toolbarWidth,
                                            child: Row(
                                              key: const ValueKey(
                                                'landscape-list-toolbar',
                                              ),
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: tools(compact: true),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(height: 14),
                                        identity,
                                        const SizedBox(height: 6),
                                        ApplePlayerControls(
                                          landscape: true,
                                          compactRow: true,
                                          queueActive: true,
                                          lyricsActive: true,
                                          compactForeground: foreground,
                                        ),
                                        const SizedBox(height: 6),
                                        management,
                                        if (_togetherActive)
                                          NeteaseTogetherPlayerHeader(
                                            foreground: foreground,
                                            onManage: () =>
                                                showNeteaseTogetherPanel(
                                                  context,
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                        );
                      }
                      if (listComments) {
                        return browseLayout(
                          KeyedSubtree(
                            key: const ValueKey('landscape-player-comments'),
                            child: SourceCommentsPage(
                              key: ValueKey((track.source, track.id)),
                              track: track,
                              inPlayer: true,
                            ),
                          ),
                          left: Center(child: cover),
                        );
                      }

                      return Row(
                        key: const ValueKey('landscape-player-split'),
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (leftIdentity)
                            SizedBox(
                              width: backdropVisible
                                  ? content.maxWidth * .38
                                  : math.max(side, content.maxWidth * .26),
                              child: Center(
                                child: SingleChildScrollView(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (cover != null) ...[
                                        cover,
                                        const SizedBox(height: 12),
                                      ],
                                      identity,
                                    ],
                                  ),
                                ),
                              ),
                            )
                          else
                            Center(child: cover),
                          SizedBox(width: gap),
                          Expanded(
                            child: Column(
                              children: [
                                Row(
                                  spacing: 8,
                                  children: [
                                    if (!leftIdentity)
                                      Expanded(child: identity)
                                    else
                                      const Spacer(),
                                    ...tools(),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                if (_togetherActive)
                                  NeteaseTogetherPlayerHeader(
                                    foreground: foreground,
                                    onManage: () =>
                                        showNeteaseTogetherPanel(context),
                                  ),
                                Expanded(
                                  child: ClipRect(
                                    child: PlayerContentTransition(
                                      surface: surface,
                                      child: _queue
                                          ? const PlayerQueuePanel(
                                              key: ValueKey(
                                                'player-queue-panel',
                                              ),
                                            )
                                          : _landscapeControls
                                          ? SingleChildScrollView(
                                              key: const ValueKey(
                                                'landscape-transport',
                                              ),
                                              child: ApplePlayerControls(
                                                landscape: true,
                                                onToggleLyrics: () =>
                                                    _showLyrics(true),
                                                onToggleQueue: _toggleQueue,
                                              ),
                                            )
                                          : ImmersiveLyrics(
                                              key: ValueKey((
                                                'landscape-lyrics',
                                                track.id,
                                              )),
                                              referenceDesign: true,
                                              landscape: true,
                                            ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  Future<void> _activateLandscapeComments(
    BuildContext context,
    Track track,
  ) async {
    if (bookIdentity(track) != null ||
        !ref.read(showPlatformFeaturesProvider)) {
      await _openComments(context);
      return;
    }
    if (_landscapeComments) return;
    setState(() {
      _queue = false;
      _landscapeControls = false;
      _landscapeComments = true;
    });
  }

  Future<void> _openComments(BuildContext context) async {
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final track = ref.read(currentTrackProvider);
    final isBook = bookIdentity(track) != null;
    if (!isBook && ref.read(platformAccountProvider).value == null) {
      await openBetaLogin(context, redirect: '/player');
    }
    if (context.mounted &&
        (isBook || ref.read(platformAccountProvider).value != null)) {
      await openPlatformSongComments(context, ref, track, fromPlayer: true);
    }
  }

  Widget _more(
    BuildContext context, {
    required Color foreground,
    bool artworkHeader = false,
    bool landscapeList = false,
  }) {
    final current = ref.watch(playerVisualStyleProvider);
    final recommendation = ref.read(platformRecommendationSessionProvider);
    final track = ref.read(currentTrackProvider);
    final landscape = _isLandscape(context);
    final surfaceMenu = landscape && _androidPlayer;
    final canHaveMv =
        track.source == TrackSource.netease ||
        track.source == TrackSource.kugou;
    final mv = canHaveMv ? ref.watch(_playerMvAvailability(track)).value : null;
    final showMv =
        canHaveMv &&
        (mv == null ||
            mv.discovering ||
            mv.choices.isNotEmpty ||
            mv.warnings.isNotEmpty);
    return PlayerMoreMenu(
      track: track,
      artworkHeader: artworkHeader,
      compactTrigger: landscapeList,
      anchorInLandscape: landscape && _androidPlayer,
      foreground: hasBikiniTheme(context)
          ? foreground
          : track.source == TrackSource.netease ||
                ref.watch(
                      platformAccountProvider.select(
                        (state) => state.value?.platform,
                      ),
                    ) ==
                    MusicPlatform.netease
          ? BetaAppearance.neteaseMenuDots
          : foreground,
      triggerGlassTint: landscapeList
          ? PlayerGlassButton.landscapeDiscTint(foreground)
          : landscape
          ? PlayerGlassButton.landscapeGlassTint
          : null,
      dismissImmediatelyOnSelection: (action) =>
          action == 'player-orientation' ||
          action == 'fullscreen-lyrics' ||
          action.startsWith('surface-'),
      onSelected: (value) async {
        if (value == 'surface-queue') {
          if (!_queue) _toggleQueue();
          return;
        }
        if (value == 'surface-lyrics') {
          _showLyrics(true);
          return;
        }
        if (value == 'player-orientation') {
          _setLandscape(!landscape);
          return;
        }
        if (value == 'fullscreen-lyrics') {
          _openFullscreenLyrics();
          return;
        }
        if (value == 'fullscreen-cover') {
          _backdropRecording = null;
          await ref.read(playerFullscreenCoverProvider.notifier).toggle();
          return;
        }
        if (value == 'lyric-visuals') {
          await showLyricVisualOptions(context, ref);
          return;
        }
        if (value == 'landscape-panel') {
          if (_landscapeControls || _landscapeComments) {
            _showLyrics(true);
          } else {
            setState(() {
              _queue = false;
              _landscapeComments = false;
              _landscapeControls = true;
            });
          }
          return;
        }
        if (value == 'share') {
          await showSongShareSheet(context, track);
          return;
        }
        if (value == 'netease-together-exit') {
          final controller = ref.read(neteaseTogetherControllerProvider);
          if (controller != null) {
            await confirmNeteaseTogetherExit(context, controller);
          }
          return;
        }
        if (value == 'choose-source') {
          await showNeteaseTrackSources(context, ref, track);
          return;
        }
        if (value == 'download') {
          await enqueueAudioDownload(context, ref, track);
          return;
        }
        if (value == 'sleep-timer') {
          await showMusicSleepTimer(context, ref);
          return;
        }
        if (value == 'effects' || value == 'mv') {
          final page = value == 'effects'
              ? const MusicEffectsPage()
              : MusicMvPage(track: track);
          await Navigator.of(
            context,
            rootNavigator: true,
          ).push(betaEntryRoute<void>(page));
          return;
        }
        if (value == 'fm-dislike') {
          await recommendation.dislike(track);
          return;
        }
        if (value == 'playlist') {
          await showAddToPlaylistSheet(
            context,
            ref,
            ref.read(currentTrackProvider),
          );
          return;
        }
        if (value == 'mode') {
          _toggleQueue();
          return;
        }
        if (value == 'lyric-timing') {
          await showLyricTimingSheet(context);
          return;
        }
        if (value == 'comments' || value == 'surface-comments') {
          if (landscape && _androidPlayer) {
            await _activateLandscapeComments(context, track);
          } else {
            await _openComments(context);
          }
          return;
        }
        if (value == 'kugou-friend-listen') {
          await showKugouFriendListenPanel(context, ref, track);
          return;
        }
        if (value == 'netease-together') {
          await showNeteaseTogetherPanel(context);
          return;
        }
        final style = PlayerVisualStyle.values.firstWhere(
          (style) => style.name == value,
        );
        _direction = style.index < current.index ? -1 : 1;
        await ref.read(playerVisualStyleProvider.notifier).select(style);
        if (context.mounted) {
          showMusicNotice(
            context,
            icon: CupertinoIcons.music_note,
            title: '已切换为${style.displayName}',
            message: '',
          );
        }
      },
      groups: [
        if (surfaceMenu)
          [
            PlayerMenuAction(
              'surface-queue',
              '待播',
              CupertinoIcons.music_note_list,
              selected: _queue,
            ),
            PlayerMenuAction(
              'surface-lyrics',
              '歌词',
              CupertinoIcons.text_quote,
              selected: !_queue && !_landscapeComments && !_landscapeControls,
            ),
            PlayerMenuAction(
              'surface-comments',
              '评论',
              Icons.chat_bubble_outline,
              selected: _landscapeComments,
            ),
          ],
        [
          PlayerMenuAction(
            'player-orientation',
            landscape ? '返回竖屏' : '横屏播放器',
            landscape
                ? Icons.stay_current_portrait_rounded
                : Icons.stay_current_landscape_rounded,
          ),
          const PlayerMenuAction(
            'fullscreen-lyrics',
            '全屏歌词',
            Icons.open_in_full_rounded,
          ),
          if (_androidPlayer)
            PlayerMenuAction(
              'fullscreen-cover',
              '全屏封面',
              Icons.wallpaper_rounded,
              selected: ref.watch(playerFullscreenCoverProvider),
            ),
          const PlayerMenuAction(
            'lyric-visuals',
            '歌词特效',
            Icons.auto_awesome_outlined,
          ),
          if (landscape)
            PlayerMenuAction(
              'landscape-panel',
              _landscapeControls || _landscapeComments ? '显示歌词' : '播放控制',
              _landscapeControls || _landscapeComments
                  ? CupertinoIcons.text_quote
                  : CupertinoIcons.playpause,
            ),
        ],
        if (_togetherActive)
          [
            const PlayerMenuAction(
              'netease-together',
              '管理一起听',
              CupertinoIcons.person_2,
            ),
            const PlayerMenuAction(
              'netease-together-exit',
              '退出一起听',
              CupertinoIcons.square_arrow_right,
            ),
          ],
        [
          const PlayerMenuAction(
            'mode',
            '待播列表与播放模式',
            CupertinoIcons.list_bullet,
          ),
          const PlayerMenuAction('effects', '音效', CupertinoIcons.waveform),
          const PlayerMenuAction('lyric-timing', '歌词时间调整', CupertinoIcons.time),
          if (!surfaceMenu)
            PlayerMenuAction(
              'comments',
              bookIdentity(track) != null ? '听书评论' : '歌曲评论',
              Icons.chat_bubble_outline,
            ),
          const PlayerMenuAction(
            'share',
            '分享歌曲',
            CupertinoIcons.square_arrow_up,
          ),
          if (track.source == TrackSource.netease && !track.hasLocalAudio)
            const PlayerMenuAction(
              'choose-source',
              '选择音乐来源',
              CupertinoIcons.antenna_radiowaves_left_right,
            ),
          if (track.source == TrackSource.kugou)
            const PlayerMenuAction(
              'kugou-friend-listen',
              '一起听',
              CupertinoIcons.person_2,
            ),
          if (track.source == TrackSource.netease && !_togetherActive)
            const PlayerMenuAction(
              'netease-together',
              '一起听',
              CupertinoIcons.person_2,
            ),
          if (track.isRemote)
            const PlayerMenuAction(
              'download',
              '下载音乐',
              CupertinoIcons.arrow_down_circle,
            ),
          const PlayerMenuAction(
            'playlist',
            '添加到歌单',
            CupertinoIcons.music_note_list,
          ),
          if (recommendation.ownsFmTrack(track.id))
            const PlayerMenuAction(
              'fm-dislike',
              '不喜欢这首',
              CupertinoIcons.hand_thumbsdown,
            ),
        ],
        [
          if (showMv)
            const PlayerMenuAction(
              'mv',
              '观看 MV',
              CupertinoIcons.play_rectangle,
            ),
          const PlayerMenuAction(
            'sleep-timer',
            '定时关闭',
            CupertinoIcons.moon_zzz,
          ),
        ],
      ],
      disclosure: PlayerMenuDisclosure(
        title: '封面样式',
        current: current.displayName,
        actions: [
          for (final style in PlayerVisualStyle.values)
            PlayerMenuAction(style.name, style.displayName, switch (style) {
              PlayerVisualStyle.cover => CupertinoIcons.photo,
              PlayerVisualStyle.classic => CupertinoIcons.circle,
              PlayerVisualStyle.aurora => CupertinoIcons.sparkles,
              PlayerVisualStyle.cassette => CupertinoIcons.circle_grid_hex,
              PlayerVisualStyle.milkTea => CupertinoIcons.circle,
              PlayerVisualStyle.lyricStage ||
              PlayerVisualStyle.rhythm => CupertinoIcons.waveform,
            }, selected: current == style),
        ],
      ),
    );
  }
}

/// The fullscreen toggle rebuilds this shell while the player underneath it
/// retains its widget tree through the first transition frame.
class _FullscreenPlayerScaffold extends StatelessWidget {
  const _FullscreenPlayerScaffold({
    required this.session,
    required this.canPop,
    required this.onPop,
    required this.backgroundColor,
    required this.onExit,
    required this.onExitTo,
    required this.child,
  });

  final ValueListenable<_FullscreenLyricsSession?> session;
  final bool canPop;
  final ValueChanged<bool> onPop;
  final Color backgroundColor;
  final VoidCallback onExit;
  final ValueChanged<Orientation> onExitTo;
  final Widget child;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: session,
    child: child,
    builder: (context, stage, player) => PopScope(
      canPop: stage == null && canPop,
      onPopInvokedWithResult: (didPop, _) => onPop(didPop),
      child: Scaffold(
        backgroundColor: backgroundColor,
        body: FullscreenLyricsTransition(
          visible: stage != null,
          enteringFromPortrait: stage?.originLandscape == false,
          returningToPortrait: stage?.returnLandscape == false,
          onExit: onExit,
          onExitTo: onExitTo,
          child: player!,
        ),
      ),
    ),
  );
}

class _PlayerStageArt extends StatelessWidget {
  const _PlayerStageArt({
    required this.detail,
    required this.onTap,
    required this.child,
  });
  final bool detail;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: detail ? '返回封面' : '查看歌词',
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: child,
    ),
  );
}

class _Identity extends StatelessWidget {
  const _Identity({
    required this.title,
    required this.artist,
    this.track,
    this.small = false,
    this.landscape = false,
    this.centered = false,
    this.direction = 1,
    this.foreground = Colors.white,
  });
  final String title, artist;
  final Track? track;
  final bool small, landscape, centered;
  final Color foreground;
  final double direction;
  @override
  Widget build(BuildContext context) => PlayerContentTransition(
    direction: direction,
    child: SizedBox(
      key: ValueKey('$title/$artist/$small'),
      width: double.infinity,
      child: Column(
        crossAxisAlignment: centered
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          Text(
            title,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            maxLines: small ? 1 : 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: foreground,
              fontSize: small
                  ? MusicTypography.bodySize
                  : MusicTypography.titleSize,
              height: 1.16,
              fontWeight: MusicTypography.titleWeight,
              letterSpacing: -.4,
            ),
          ),
          SizedBox(height: landscape ? 2 : 5),
          if (!small &&
              track?.source == TrackSource.kugou &&
              bookIdentity(track!) == null)
            KugouSongArtistFollow(track: track!, foreground: foreground)
          else
            Text(
              artist,
              textAlign: centered ? TextAlign.center : TextAlign.start,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: landscape
                    ? foreground.withValues(alpha: .68)
                    : foreground,
                height: landscape ? 1.14 : null,
                fontSize: small
                    ? MusicTypography.subheadlineSize
                    : MusicTypography.bodySize,
              ),
            ),
        ],
      ),
    ),
  );
}

/// The sand surface starts exactly at the painted shoreline. Paint under the
/// system inset while keeping transport targets in the original safe area.
class _PlayerControlSurface extends StatelessWidget {
  const _PlayerControlSurface({required this.shore, required this.child});
  final bool shore;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!shore) return child;
    final bottom = MediaQuery.viewPaddingOf(context).bottom;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          bottom: -bottom,
          child: ColoredBox(color: Theme.of(context).colorScheme.surface),
        ),
        child,
        const Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: 34,
          child: BikiniSceneView(
            scene: BikiniScene.player,
            layout: BikiniSceneLayout.footer,
            showCharacters: false,
            animate: false,
          ),
        ),
      ],
    );
  }
}
