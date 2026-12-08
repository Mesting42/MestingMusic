import 'android_playback_prefix.dart';
import 'windows_playback_prefix.dart';
import 'playback_source_cache.dart';
import 'playback_preferences.dart';
import 'playback_transition.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data' show BytesBuilder;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../../shared/models/track.dart';
import '../../features/music_platform/domain/platform_audio_quality.dart';
import 'pause_fade_controller.dart';
import 'playback_completion_gate.dart';
import 'playback_mode.dart';
import 'playback_start_guard.dart';
import 'queue_engine.dart';
import 'music_sleep_timer.dart';
import '../platform/distribution_channel.dart';
import '../platform/windows_desktop.dart';
import '../network/kugou_playback_diagnostics.dart';
import '../network/music_network_diagnostics.dart';
import '../network/system_music_io_client.dart';
import '../cache/playback_disk_storage.dart';

part 'prepared_playback.dart';
part 'playback_candidate_recovery.dart';
part 'windows_quality_player.dart';
part 'windows_streamed_pcm.dart';
part 'windows_vivid_stream.dart';
part 'windows_flac_stream.dart';
part 'windows_pcm_bridge.dart';

typedef RadioTrackLoader =
    Future<List<Track>> Function(Set<String> excludedTrackKeys);
typedef TrackPlaybackResolver = Future<Track> Function(Track track);

/// Explicit queue selections carry their original order and start point.
typedef TogetherQueueSelection = ({
  List<Track> tracks,
  int initialIndex,
  Duration position,
  bool playing,
  bool Function()? current,
});
typedef OwnedSourceResolver =
    Future<Track> Function(
      Track track,
      bool Function() current, {
      required bool speculative,
    });
typedef TrackLoadFailurePolicy = bool Function(Track track, Object error);

/// An observation couples the committed decoder track to its playback state.
typedef LoadedPlayback = ({Track? track, PlaybackState state});

/// A decided room selection, captured before opening its source can mute the
/// previous recording. The peer opens its own audio from this same intent.
typedef SynchronizedTrackSelection = ({
  List<Track> queue,
  Track track,
  Duration position,
  bool playing,
  bool shareQueue,
});

/// The only owner of the active `just_audio` source and media-session state.
///
/// The logical queue is separate from the active decoder. A silent prepared
/// decoder and a brief draining tail remain private to this same owner.
/// In particular, removing a track from the upcoming queue after one second of
/// real playback must not recreate the current audio source, which would cause
/// an audible pause on some devices.
class MestingAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  MestingAudioHandler({
    required List<Track> tracks,
    Random? random,
    AudioPlayer? player,
    AudioPlayer Function()? preparedPlayerFactory,
    @visibleForTesting Future<void> Function(Track)? prefixWarmer,
  }) : _libraryTracks = List.of(tracks),
       _player =
           player ??
           AudioPlayer(
             // WinRT does not accept per-source headers through just_audio.
             // The local proxy forwards CDN headers on desktop. Android keeps
             // its existing native path so a VPN never sees a second proxy.
             useProxyForRequestHeaders: !kIsWeb && Platform.isWindows,
             androidAudioOutputOwner: DistributionChannel.isBeta
                 ? 'mesting-music'
                 : null,
           ),
       _preparedPlayerFactory = preparedPlayerFactory,
       _prefixWarmer = prefixWarmer,
       _random = random ?? Random(),
       _knownTracks = <String, Track>{
         for (final track in tracks) track.id: track,
       },
       _tracks = tracks.isEmpty ? <Track>[] : <Track>[tracks.first] {
    _pauseFadeController = PauseFadeController(
      setVolume: (volume) => _player.setVolume(volume * _desktopVolume),
      pause: () => _player.pause(),
    );
    sleepTimer.addListener(_syncSleepBoundary);
    if (!kIsWeb && Platform.isAndroid) {
      // The pinned local fork exposes this tested application transport hook.
      // ignore: experimental_member_use
      LockCachingAudioSource.networkClientFactory =
          MusicSystemNetwork.shared.cacheClient;
    }
    _bindPlayer(_player);
    _ready = _initialize();
  }

  void configurePlaybackPreferences(PlaybackPreferences value) =>
      _setPlaybackPreferences(value);
  void configureSynchronizedPlayback(bool Function() active) =>
      _setSynchronizedPlayback(active);
  void configureSynchronizedAddressWarmup(
    bool Function() active, {
    bool Function()? kugouRoom,
    bool? Function()? neteasePlayIntent,
  }) {
    _synchronizedAddressWarmup = active;
    _kugouRoomWarmup = kugouRoom;
    _neteaseRoomPlayIntent = neteasePlayIntent;
  }

  PlaybackDiskStorage? _diskStorage;
  String? Function()? _diskOwner;
  StreamSubscription<double>? _cacheCompletion;

  void configureDiskStorage(
    PlaybackDiskStorage storage,
    String? Function() owner,
  ) {
    _diskOwner = owner;
    if (identical(_diskStorage, storage)) return;
    _diskStorage = storage;
    _scheduleCacheTrim();
  }

  Future<int> maintainPlaybackCache({bool clear = false}) async =>
      await _diskStorage?.trim(
        protectedPaths: _activeCachePaths,
        clear: clear,
      ) ??
      0;

  void _scheduleCacheTrim() {
    unawaited(
      maintainPlaybackCache().then<void>((_) {}, onError: (Object _) {}),
    );
  }

  Future<Set<String>> _activeCachePaths() async {
    final selection =
        _refreshingSource ||
            _transition.crossing ||
            _transition.tail != null ||
            _transition.loading != null
        ? _remoteCachingSources.values.toList()
        : [
            for (final id in {
              _loadedTrackId,
              mediaItem.value?.id,
              _transition.ready?.track.id,
            })
              ?_remoteCachingSources[id],
          ];
    return {for (final source in selection) (await source.cacheFile).path};
  }

  final List<Track> _libraryTracks;
  List<Track> _playbackContextTracks = const <Track>[];
  List<Track> _onlineFallbackTracks = const <Track>[];
  List<Track> _radioFallbackTracks = const <Track>[];
  final Map<String, Track> _knownTracks;
  List<Track> _tracks;
  AudioPlayer _player;
  final AudioPlayer Function()? _preparedPlayerFactory;
  final Future<void> Function(Track)? _prefixWarmer;
  final _transition = PlaybackTransition();
  StreamSubscription<AudioInterruptionEvent>? _transitionInterruptions;
  double _interruptionGain = 1;
  double _desktopVolume = 1;

  double get desktopPlaybackVolume => _desktopVolume;

  double get _activePlaybackGain => _interruptionGain * _desktopVolume;

  /// The desktop slider adjusts Mesting's own player. Fade and transition
  /// envelopes consume the newest gain as they publish each decoder frame.
  Future<void> setDesktopPlaybackVolume(double value) async {
    _desktopVolume = value.clamp(0.0, 1.0);
    if (!_pauseFadeController.isFading && !_transition.crossing) {
      await _player.setVolume(_activePlaybackGain);
    }
  }

  PlaybackPreferences _playbackPreferences = const PlaybackPreferences();
  bool Function()? _synchronizedPlayback;
  bool Function()? _synchronizedAddressWarmup;
  bool Function()? _kugouRoomWarmup;
  bool? Function()? _neteaseRoomPlayIntent;
  bool _canWarmInRoom(TrackSource source) => switch (source) {
    TrackSource.netease => _synchronizedAddressWarmup?.call() == true,
    TrackSource.kugou => _kugouRoomWarmup?.call() == true,
    _ => false,
  };
  bool get _roomWarmupActive =>
      _canWarmInRoom(TrackSource.netease) || _canWarmInRoom(TrackSource.kugou);

  // The current decoder can report paused while a newer song is opening.
  // Carry the room's last explicit choice through another manual selection.
  bool _keepPlayingOnRoomSelection() =>
      !_canWarmInRoom(TrackSource.netease) ||
      (_neteaseRoomPlayIntent?.call() ?? _player.playing);

  bool get _allowsSourceRecovery =>
      _synchronizedPlayback?.call() != true ||
      _synchronizedAddressWarmup?.call() == true;
  String? _effectConfig;
  String? _kugouEffectId;
  DateTime? _kugouEffectValidUntil;
  Future<void> _kugouEffectTail = Future.value();
  final _nativeSubscriptions = <StreamSubscription<dynamic>>[];
  final _positions = StreamController<Duration>.broadcast();
  final _durations = StreamController<Duration?>.broadcast();
  final _sessions = StreamController<int?>.broadcast();
  final _repeatBoundaries = StreamController<void>.broadcast();
  final _loadedPlaybackUpdates = StreamController<LoadedPlayback>.broadcast(
    sync: true,
  );
  void _bindPlayer(AudioPlayer player) {
    for (final subscription in _nativeSubscriptions) {
      unawaited(subscription.cancel());
    }
    _nativeSubscriptions.clear();
    _nativeSubscriptions.add(
      player.playbackEventStream.listen(
        (event) {
          if (identical(_player, player)) _broadcastState(event);
        },
        onError: (Object error, StackTrace stackTrace) {
          // Source preparation owns its own failure. Native events from the
          // previous stream must not auto-skip a newly visible selection.
          if (!identical(_player, player) ||
              _pendingQueueEpoch != null ||
              mediaItem.value?.id != _loadedTrackId) {
            return;
          }
          unawaited(
            _handlePlaybackFailure(
              error,
              stackTrace: stackTrace,
              origin: 'playback-event',
            ),
          );
        },
      ),
    );
    _nativeSubscriptions.add(
      player.currentIndexStream.listen((index) {
        if (identical(_player, player)) _handleCurrentIndex(index);
      }),
    );
    _nativeSubscriptions.add(
      player.positionStream.listen((position) {
        if (identical(_player, player)) {
          final resumed = _resumeTiming;
          if (resumed != null &&
              player.playing &&
              player.processingState == ProcessingState.ready &&
              mediaItem.value?.id == resumed.id &&
              position > resumed.position) {
            _resumeTiming = null;
            _trace(
              'restore-first-progress elapsedMs=${resumed.clock.elapsedMilliseconds}',
            );
          }
          _positions.add(position);
          _handlePosition(position);
        }
      }),
    );
    _nativeSubscriptions.add(
      player.durationStream.listen((duration) {
        if (identical(_player, player)) {
          final measured = _usableDuration(duration);
          _durations.add(measured ?? mediaItem.value?.duration);
          _handleDuration(measured);
        }
      }),
    );
    _nativeSubscriptions.add(
      player.processingStateStream.listen((state) {
        if (!identical(_player, player)) return;
        if (state == ProcessingState.buffering && _warmupRunning) {
          _stopWarmup();
          if (_transition.loading != null) _invalidatePreparation();
        }
        if (state == ProcessingState.completed) {
          if (_sleepStoppedAtCompletion ||
              _pendingQueueEpoch != null ||
              _transition.crossing) {
            return;
          }
          final completedTrack = trackForId(mediaItem.value?.id ?? '');
          if (kugouPlaybackDiagnosticsEnabled &&
              completedTrack?.source == TrackSource.kugou) {
            traceKugouPlayback(
              'completed track=${completedTrack!.id.hashCode} '
              'positionMs=${player.position.inMilliseconds} '
              'eventMs=${player.playbackEvent.updatePosition.inMilliseconds} '
              'decodedMs=${player.duration?.inMilliseconds} '
              'catalogMs=${completedTrack.duration.inMilliseconds} '
              'preview=${completedTrack.isPreview} seeking=$_isSeeking '
              'room=${_canWarmInRoom(TrackSource.kugou)}',
            );
          }
          if (_completionGate.takeCompletion() && completedTrack != null) {
            _completedTrackController.add(completedTrack);
          }
          if (sleepTimer.consumeTrackCompletion()) {
            _sleepStoppedAtCompletion = true;
            return;
          }
          unawaited(_advancePlayback(forward: true, automatic: true));
        }
      }),
    );
    _nativeSubscriptions.add(
      player.androidAudioSessionIdStream.listen((id) {
        if (identical(_player, player)) _sessions.add(id);
      }),
    );
    _nativeSubscriptions.add(
      player.positionDiscontinuityStream.listen((event) {
        if (identical(_player, player) &&
            event.reason == PositionDiscontinuityReason.autoAdvance) {
          _repeatBoundaries.add(null);
        }
      }),
    );
  }

  late final MusicSleepTimer sleepTimer = MusicSleepTimer(onExpire: pause);
  bool _sleepStoppedAtCompletion = false;
  bool _sleepBoundaryRequested = false;

  void _syncSleepBoundary() {
    final boundary = sleepTimer.mode == MusicSleepMode.endOfTrack;
    if (boundary == _sleepBoundaryRequested) return;
    _sleepBoundaryRequested = boundary;
    // ExoPlayer's native repeat-one never emits Completed. Temporarily wait
    // for a real boundary without changing the user's saved playback order.
    // Expiry already pauses the owner; defer restoring its loop until play.
    if (!sleepTimer.expiring) unawaited(_applyPlaybackOrder());
  }

  final Random _random;
  final StreamController<PlaybackMode> _modeController =
      StreamController<PlaybackMode>.broadcast();
  final StreamController<List<MediaItem>> _upcomingQueueController =
      StreamController<List<MediaItem>>.broadcast();
  final StreamController<Track> _consumedTrackController =
      StreamController<Track>.broadcast();
  final StreamController<Track> _completedTrackController =
      StreamController<Track>.broadcast();
  final StreamController<String> _userCommandController =
      StreamController<String>.broadcast();
  // Together distinguishes originating user/media controls from its own
  // received commands before async stream delivery can blur that boundary.
  final StreamController<String> _togetherUserCommandController =
      StreamController<String>.broadcast(sync: true);
  final _togetherTrackSelections =
      StreamController<SynchronizedTrackSelection>.broadcast(sync: true);
  final StreamController<bool> _seekingController =
      StreamController<bool>.broadcast(sync: true);
  bool _isSeeking = false;
  int _seeksInFlight = 0;
  // Serialize user seeks so a slow earlier native command cannot finish after
  // the latest release and move playback back. Other transport commands retain
  // their own epoch and can invalidate a queued seek before it reaches audio.
  Future<void> _userSeekTail = Future<void>.value();
  int _userSeekRevision = 0;
  final Map<String, Uri> _artworkUriCache = <String, Uri>{};
  // Existing pinned audio/cache or schema migration API; covered by regression tests.
  // ignore: experimental_member_use
  final Map<String, LockCachingAudioSource> _remoteCachingSources =
      // Existing pinned audio/cache or schema migration API; covered by regression tests.
      // ignore: experimental_member_use
      <String, LockCachingAudioSource>{};

  late final Future<void> _ready;
  late final PauseFadeController _pauseFadeController;
  PlaybackOrder _order = const PlaybackOrder();
  // A deliberate Play All is a finite collection, independent of radio refill.
  List<Track>? _playlistCycle;
  List<String> _unshuffledUpcomingIds = const [];
  PlaybackMode get _mode => _order.legacy;
  final _orderController = StreamController<PlaybackOrder>.broadcast();
  bool _randomUpcoming = false;
  String? _explicitNextId;
  final _randomUpcomingController = StreamController<bool>.broadcast();
  final _reservedRandomUpcoming = <String>[];
  bool get randomUpcoming => _randomUpcoming;
  Stream<bool> get randomUpcomingStream async* {
    yield _randomUpcoming;
    yield* _randomUpcomingController.stream;
  }

  /// This chooses from remaining pending recordings, never shuffles the
  /// displayed list or changes the playing source/global repeat order.
  Future<void> setRandomUpcoming(bool enabled) async {
    if (_randomUpcoming == enabled) return;
    _randomUpcoming = enabled;
    _reservedRandomUpcoming.clear();
    _stopWarmup(cancelLookup: _pendingQueueEpoch == null);
    _invalidatePreparation();
    _randomUpcomingController.add(enabled);
  }

  PlaybackOrder get playbackOrder => _order;
  Stream<PlaybackOrder> get playbackOrderStream async* {
    yield _order;
    yield* _orderController.stream;
  }

  List<MediaItem> _upcomingMediaItems = const <MediaItem>[];
  // The confirmed room's next recording may also be the current recording.
  // The reserve is private until the host confirms it with the room service.
  String? _togetherPreparationAnchor;
  Track? _togetherNextTrack;
  List<Track> _togetherWarmTracks = const [];
  bool _currentFavorite = false;
  bool _lyricsOverlayVisible = false;
  bool _lyricsOverlayLocked = false;
  final List<Track> _playbackHistory = <Track>[];
  bool _awaitingRestoredPlayback = false;
  ({String id, Duration position, Stopwatch clock})? _resumeTiming;
  bool _restoringPlaybackOwner = false;
  bool _historyNavigation = false;
  bool _completionInFlight = false;
  _PendingAdvanceRequest? _pendingAdvanceRequest;
  final PlaybackCompletionGate _completionGate = PlaybackCompletionGate();
  int _consecutiveLoadFailures = 0;
  // Async artwork/source resolution may finish after a new tap. These epochs
  // make stale results harmless instead of allowing them to replace a newer
  // user-selected queue or restored session.
  int _queueLoadEpoch = 0;
  // Logical selection is visible while transport is still resolving. Mask old
  // native events so they cannot become progress/history for the new song.
  int? _pendingQueueEpoch;
  Track? _loadedTrack;
  String? get _loadedTrackId => _loadedTrack?.id;
  ({int load, int command})? _listeningSourceSwitch;
  ({String id, Duration position})? _deferredRestore;
  final _deferredPositions = StreamController<Duration>.broadcast();
  String? _resolutionError;
  int _userCommandEpoch = 0;
  // Separate transport intent from serialized Next taps and queue edits. A
  // delayed source lookup must never undo a later Pause, Stop or Seek command.
  int _transportIntentEpoch = 0;
  Timer? _consumptionTimer;
  Timer? _playbackStartTimer;
  String? _confirmedConsumedMediaId;
  String? _lastFailedTrackId;
  int? _lastFailedLoadEpoch;
  bool _handlingPlaybackFailure = false;
  bool? _lastLoggedPlaying;
  ProcessingState? _lastLoggedProcessingState;
  bool _currentSourceFromCache = false;
  final Set<String> _directRemoteSourceIds = <String>{};
  RadioTrackLoader? _radioTrackLoader;
  bool _preserveServerOrder = false;
  bool _explicitPlaybackContext = false;
  bool _orderedRecommendationContext = false;
  bool _continueAfterExplicitQueue = false;
  final Set<String> _recommendedUpcomingIds = {};

  /// Generated continuation must not trigger a destructive-queue confirmation.
  List<MediaItem> get manuallyQueuedItems => List.unmodifiable(
    _upcomingMediaItems.where(
      (item) => !_recommendedUpcomingIds.contains(item.id),
    ),
  );
  bool isAutomaticallyQueued(String id) => _recommendedUpcomingIds.contains(id);
  void Function()? _onExplicitPlayback;
  Object? _togetherAdvanceOwner;
  Future<bool> Function(bool forward, bool automatic)? _togetherAdvance;
  Future<void>? Function(TogetherQueueSelection)? _togetherReplaceQueue;
  Future<void>? Function(Duration)? _togetherSeek;
  Future<void>? Function(Track, bool, bool Function()?)? _togetherSelectSong;
  bool Function()? _togetherCanResume;

  /// An active pair room owns Next/Previous from every audio-service entry
  /// point. Return true only when that room consumed the request. Keeping this
  /// hook at the decision boundary also routes natural completion once.
  void bindTogetherAdvance(
    Object owner,
    Future<bool> Function(bool forward, bool automatic) advance, {
    Future<void>? Function(TogetherQueueSelection)? replaceQueue,
    Future<void>? Function(Duration)? seek,
    Future<void>? Function(Track, bool, bool Function()?)? selectSong,
    bool Function()? canResume,
  }) {
    _clearTogetherPrefetch();
    _togetherAdvanceOwner = owner;
    _togetherAdvance = advance;
    _togetherReplaceQueue = replaceQueue;
    _togetherSeek = seek;
    _togetherSelectSong = selectSong;
    _togetherCanResume = canResume;
  }

  void unbindTogetherAdvance(Object owner) {
    if (!identical(owner, _togetherAdvanceOwner)) return;
    _clearTogetherPrefetch();
    _togetherAdvanceOwner = null;
    _togetherAdvance = null;
    _togetherReplaceQueue = null;
    _togetherSeek = null;
    _togetherSelectSong = null;
    _togetherCanResume = null;
  }

  /// Supply the confirmed mode's next recording and an unpublished reserve
  /// to the same warmup worker used by synchronized playback.
  void prefetchTogetherTracks(
    Object owner, {
    Track? next,
    Iterable<Track> recommendations = const [],
  }) {
    if (!identical(owner, _togetherAdvanceOwner)) return;
    final anchor = mediaItem.value?.id;
    final seen = <String?>{anchor, next?.id};
    final fresh = recommendations
        .where(
          (track) =>
              track.source == TrackSource.kugou &&
              track.isPlayable &&
              !track.isPreview &&
              seen.add(track.id),
        )
        .take(PlaybackSourceCache.upcomingLimit)
        .toList(growable: false);
    final nextChanged =
        _togetherPreparationAnchor != anchor ||
        _togetherNextTrack?.id != next?.id ||
        _togetherNextTrack?.playbackQuality != next?.playbackQuality;
    if (!nextChanged &&
        listEquals(
          _togetherWarmTracks.map(_sourceKey).toList(),
          fresh.map(_sourceKey).toList(),
        )) {
      return;
    }
    _togetherPreparationAnchor = anchor;
    _togetherNextTrack = next;
    _togetherWarmTracks = fresh;
    if (nextChanged && _transition.roomPreparation) _invalidatePreparation();
    _stopWarmup(cancelLookup: _pendingQueueEpoch == null);
    if (_canWarmInRoom(TrackSource.kugou)) {
      _tickSynchronizedWarmup(TrackSource.kugou);
    }
  }

  void clearTogetherPrefetch(Object owner) {
    if (identical(owner, _togetherAdvanceOwner)) _clearTogetherPrefetch();
  }

  void _clearTogetherPrefetch() {
    if (_togetherPreparationAnchor == null &&
        _togetherNextTrack == null &&
        _togetherWarmTracks.isEmpty) {
      return;
    }
    _togetherPreparationAnchor = null;
    _togetherNextTrack = null;
    _togetherWarmTracks = const [];
    if (_transition.roomPreparation) _invalidatePreparation();
    _stopWarmup(cancelLookup: _pendingQueueEpoch == null);
  }

  TrackPlaybackResolver? _trackPlaybackResolver;
  TrackLoadFailurePolicy? _skipUnplayableTrack;
  void Function()? _cancelTrackResolution;
  int _advanceEpoch = 0;

  /// A transport decision must not own a network-length lock. Retire the old
  /// decision now; its late result/finally block cannot release the new owner.
  void _interruptAdvance() {
    ++_advanceEpoch;
    _completionInFlight = false;
    ++_transportIntentEpoch;
    _cancelPendingAdvance();
  }

  /// While the account store reads a destination checkpoint, controls still
  /// on screen belong to the departing owner. Retire those transport intents.
  void setPlaybackOwnerRestoring(bool restoring) {
    _restoringPlaybackOwner = restoring;
    if (restoring) {
      _windowsPrefix.clear();
      _interruptAdvance();
      _stopWarmup();
      _invalidatePreparation();
      invalidateRadioRecommendations();
      // A destination request must not wait for the departed owner's service.
      _radioLoadInFlight = null;
    }
  }

  /// The old queue and silent preload are invalidated during account handoff.
  /// Return a release callback for the UI to run after its destination paints.
  VoidCallback holdPreparedDecoderRelease() => _transition.holdDecoderRelease();

  Object? _sourceRefresh;
  bool get _refreshingSource => _sourceRefresh != null;
  final _sourceCache = PlaybackSourceCache();
  final _prefixCache = AndroidPlaybackPrefix();
  final _windowsPrefix = WindowsPlaybackPrefix();
  final _windowsQualityBuffers = _WindowsQualityBuffers();
  OwnedSourceResolver? _ownedResolver;
  OwnedSourceResolver? _restoreResolver;
  Future<Track?> Function(Track, bool Function())? _localResolver;
  void Function(Track)? _rejectCachedSource;
  PlaybackCandidatePolicy? Function(Track)? _candidatePolicy;
  Object? Function(Track)? _sourceScope;
  int _warmupRevision = 0;
  String? _warmupQueueKey;
  bool _warmupRunning = false;
  bool _warmupComplete = false;
  DateTime? _warmupRetryAt;
  final _prefixAttempts = <Object>{};
  bool _warmingPrefix = false;

  Object _sourceKey(Track track) => (
    track.source,
    track.id,
    // A local download can have a different origin from the cached stream.
    track.hasLocalAudio ? (track.audioAsset, track.audioOrigin) : null,
    _sourceScope?.call(track) ?? track.playbackQuality,
  );

  Future<({Track track, bool reused})> _resolveForPlayback(
    Track track, {
    required bool speculative,
    bool restoring = false,
    bool previous = false,
    bool Function()? warmupCurrent,
  }) async {
    // Hydration retires cached online URLs but is not a new user intent.
    // Consume the newly restored local file before taking a source-cache key.
    final localIntent = _transportIntentEpoch;
    final local = await _localResolver?.call(
      track,
      () => localIntent == _transportIntentEpoch,
    );
    if (localIntent != _transportIntentEpoch ||
        warmupCurrent?.call() == false) {
      throw const PlaybackContinuationException('播放请求已变化');
    }
    if (local != null) return (track: local, reused: false);
    final key = _sourceKey(track);
    Future<Track> resolver(Track track, bool Function() current) async {
      bool stillCurrent() =>
          // The foreground can adopt this exact lookup when it plays
          // the prefetched song. Cache ownership and source scope still apply.
          current() && key == _sourceKey(track);
      final resolveOwned = restoring ? _restoreResolver : _ownedResolver;
      final result =
          await resolveOwned?.call(
            track,
            stillCurrent,
            speculative: speculative,
          ) ??
          await _trackPlaybackResolver?.call(track) ??
          track;
      if (!stillCurrent()) throw const PlaybackContinuationException('播放请求已变化');
      return result;
    }

    // Completed downloads outrank cached/expiring streams and in-flight URL
    // preparation too. This gate covers direct play, media-session next,
    // restored queues and speculative preparation through the same owner.

    if (_synchronizedPlayback?.call() == true &&
        !_canWarmInRoom(track.source)) {
      return (track: await resolver(track, () => true), reused: false);
    }
    final result = await _sourceCache.resolve(
      key,
      track,
      resolver,
      speculative: speculative,
      previous: previous,
      abort: _cancelTrackResolution,
    );
    if (result.reused && result.track.source == TrackSource.qishui) {
      final uri = Uri.tryParse(result.track.audioAsset);
      if (uri?.scheme == 'file' && !File.fromUri(uri!).existsSync()) {
        _sourceCache.forget(key);
        return _sourceCache.resolve(
          key,
          track,
          resolver,
          speculative: speculative,
          previous: previous,
          abort: _cancelTrackResolution,
        );
      }
    }
    return result;
  }

  /// A provider may refresh expiring URLs without coupling this audio owner to
  /// a particular account system, server transport or music catalogue.
  void configureTrackPlaybackResolver(
    TrackPlaybackResolver? resolver, {
    TrackLoadFailurePolicy? skipUnplayableTrack,
    void Function()? cancelResolution,
    OwnedSourceResolver? ownedResolver,
    OwnedSourceResolver? restoreResolver,
    void Function(Track)? rejectCachedSource,
    PlaybackCandidatePolicy? Function(Track)? candidatePolicy,
    Object? Function(Track)? sourceScope,
    Future<Track?> Function(Track, bool Function())? localResolver,
  }) {
    _invalidatePreparation();
    _trackPlaybackResolver = resolver;
    _skipUnplayableTrack = skipUnplayableTrack;
    _cancelTrackResolution = cancelResolution;
    _ownedResolver = ownedResolver;
    _restoreResolver = restoreResolver;
    _localResolver = localResolver;
    _rejectCachedSource = rejectCachedSource;
    _candidatePolicy = candidatePolicy;
    _sourceScope = sourceScope;
  }

  /// Refresh the current stream without rebuilding the logical queue, history,
  /// playback mode or consumed-track timer. Resolve while the old stream keeps
  /// playing; a newer seek/pause/skip/account reset makes this result stale.
  /// Only this audio owner may swap sources. UI never creates another player.
  Future<bool> refreshCurrentSource() => MusicPlaybackTrace.run(
    MusicPlaybackRole.foreground,
    _refreshCurrentSource,
  );

  /// A verified choice may refresh its own URL after a native open failure.
  /// The audio owner retries the selected recording and tier on this decoder.
  Future<bool> refreshVerifiedSource(
    TrackPlaybackResolver resolve, {
    Future<Track?> Function(bool Function() current)? retry,
    bool Function()? stillCurrent,
  }) => _refreshCurrentSource(
    resolveSource: resolve,
    retryVerified: retry,
    stillCurrent: stillCurrent,
  );

  Future<bool> _refreshCurrentSource({
    TrackPlaybackResolver? resolveSource,
    Future<Track?> Function(bool Function() current)? retryVerified,
    bool Function()? stillCurrent,
  }) async {
    await _ready;
    final current = _loadedTrack?.id == mediaItem.value?.id
        ? _loadedTrack
        : trackForId(mediaItem.value?.id ?? '');
    final resolver = resolveSource ?? _trackPlaybackResolver;
    if (current == null || resolver == null) return false;
    if (resolveSource != null &&
        (_resolutionError != null || current.id != _loadedTrackId)) {
      return false;
    }
    if (_resolutionError != null || current.id != _loadedTrackId) {
      await playSingleTrack(current);
      return mediaItem.value?.id == current.id &&
          _loadedTrackId == current.id &&
          _resolutionError == null;
    }
    _markUserCommand('changeQuality');
    final command = _userCommandEpoch;
    final epoch = _queueLoadEpoch;
    final listeningSwitch = (load: epoch, command: command);
    bool currentRequest() =>
        command == _userCommandEpoch &&
        epoch == _queueLoadEpoch &&
        mediaItem.value?.id == current.id &&
        (stillCurrent?.call() ?? true);
    final sourceKey = _sourceKey(current);
    Track resolved;
    try {
      resolved = await resolver(current);
    } on Object catch (error) {
      if (!currentRequest()) return false;
      _recordPlaybackPhase(
        current,
        MusicDiagnosticPhase.playbackResolve,
        classifyMusicNetworkError(error),
      );
      rethrow;
    }
    if (resolved.id != current.id || !currentRequest()) return false;
    _recordPlaybackPhase(
      current,
      MusicDiagnosticPhase.playbackResolve,
      MusicNetworkOutcome.success,
    );
    final previous = _player;
    final position = previous.position;
    final playing = previous.playing;
    final stageWindowsQuality =
        isWindowsDesktop &&
        resolveSource != null &&
        resolved.isRemote &&
        resolved.audioOrigin?.isNetease == true;
    if (!stageWindowsQuality) _cancelPlaybackStartGuard();
    final refresh = Object();
    _sourceRefresh = refresh;
    AudioPlayer? stagingPlayer;
    var sourceCommitted = false;
    try {
      final policy = resolveSource != null && resolved.isRemote
          ? PlaybackCandidatePolicy(
              verifiedQuality: true,
              refresh: (_, valid) =>
                  retryVerified?.call(valid) ?? Future.value(),
            )
          : resolveSource == null && _allowsSourceRecovery
          ? _candidatePolicy?.call(current)
          : null;
      final MediaItem item;
      if (policy != null && resolved.isRemote) {
        final staged = !stageWindowsQuality
            ? null
            : _preparedPlayerFactory == null
            ? _WindowsQualityPlayer(
                _windowsQualityBuffers,
                _sourceKey(resolved),
              )
            : _newPreparedPlayer();
        stagingPlayer = staged;
        if (staged != null) await staged.setVolume(0);
        final loaded = await _openPlaybackCandidates(
          initial: resolved,
          sourceKey: sourceKey,
          policy: policy,
          isCurrent: () => currentRequest() && sourceKey == _sourceKey(current),
          position: position,
          latestPosition: staged == null ? null : () => previous.position,
          streamLead: playing
              ? Duration(milliseconds: (1800 * previous.speed).round())
              : Duration.zero,
          stagingPlayer: staged,
          verifyOutput: staged == null
              ? null
              : (valid) => _prepareWindowsQualityHandoff(
                  staged,
                  previous,
                  playing,
                  valid,
                ),
        );
        if (loaded == null || !currentRequest()) return false;
        resolved = loaded.track;
        item = loaded.item;
        if (staged != null) {
          if (!currentRequest() || !identical(previous, _player)) return false;
          await staged
              .setVolume(previous.volume)
              .timeout(const Duration(seconds: 2));
          if (!currentRequest() || !identical(previous, _player)) return false;
          _cancelPlaybackStartGuard();
          _beginListeningSourceSwitch();
          _player = staged;
          if (staged is _WindowsQualityPlayer) staged.allowBufferReuse();
          _currentSourceFromCache = false;
          stagingPlayer = null;
        }
      } else {
        item = await _mediaItemFor(resolved);
        final source = await _audioSourceFor(resolved, item);
        if (!currentRequest()) return false;
        _beginListeningSourceSwitch();
        await _player.setAudioSources([source], initialPosition: position);
      }
      if (!currentRequest()) return false;
      _recordPlaybackPhase(
        current,
        MusicDiagnosticPhase.playbackOpen,
        MusicNetworkOutcome.success,
      );
      _sourceCache.rememberPlayed(sourceKey, resolved);
      _loadedTrack = resolved;
      sourceCommitted = true;
      _knownTracks[resolved.id] = resolved;
      _tracks = [
        for (final track in _tracks)
          if (track.id == resolved.id) resolved else track,
      ];
      queue.add([
        for (final old in queue.value)
          if (old.id == resolved.id) item else old,
      ]);
      mediaItem.add(item);
      if (stageWindowsQuality) {
        _bindPlayer(_player);
        unawaited(previous.pause().catchError((Object _) {}));
        unawaited(_transition.retireDecoder(previous));
      }
      if (playing) await _startPlayer();
      return true;
    } on Object catch (error) {
      if (!currentRequest()) return false;
      _recordPlaybackPhase(
        current,
        MusicDiagnosticPhase.playbackOpen,
        classifyMusicNetworkError(error),
      );
      if (stageWindowsQuality) rethrow;
      // Restore the working source once. If that also fails, keep the original
      // selected-source error so the user knows why their switch failed.
      try {
        final previousItem = await _mediaItemFor(current);
        final previousSource = await _audioSourceFor(current, previousItem);
        if (currentRequest()) {
          await _configureLoudness(_player, current);
          if (!currentRequest()) return false;
          _beginListeningSourceSwitch();
          await _player.setAudioSources([
            previousSource,
          ], initialPosition: position);
          if (currentRequest()) {
            _loadedTrack = current;
            sourceCommitted = true;
            if (playing) await _startPlayer();
          }
        }
      } on Object {
        if (!currentRequest()) return false;
      }
      if (!currentRequest()) return false;
      rethrow;
    } finally {
      if (identical(_sourceRefresh, refresh)) _sourceRefresh = null;
      if (stagingPlayer != null) {
        unawaited(_transition.retireDecoder(stagingPlayer));
      }
      if (_listeningSourceSwitch == listeningSwitch) {
        _listeningSourceSwitch = null;
        if (_queueLoadEpoch == epoch) {
          // An interrupted load can have replaced the decoder without
          // committing metadata. Require a subsequent successful binding.
          if (!sourceCommitted) {
            _loadedTrack = _loadedTrack?.copyWith(clearAudioOrigin: true);
          }
          _broadcastState(_player.playbackEvent);
        }
      }
    }
  }

  Future<void>? _radioLoadInFlight;
  final Set<String> _autoplaySessionTrackKeys = <String>{};
  int _radioRecommendationGeneration = 0;
  int _consecutiveRadioRefillMisses = 0;

  static const _recentFallbackWindow = 8;
  static const _radioPrefetchThreshold = 24;
  static const _radioRefillAttemptLimit = 3;
  static const _lyricsOverlayChannel = MethodChannel(
    'com.mesting.music/lyrics_overlay',
  );
  static const _windowsRhythm = MethodChannel(
    'com.mesting.music/windows_audio_rhythm',
  );
  static const _maximumRadioPoolSize = 360;
  static const _playbackStartGuard = PlaybackStartGuard();

  static const notificationToggleFavoriteAction = 'notificationToggleFavorite';
  static const notificationToggleLyricsAction = 'notificationToggleLyrics';

  List<Track> get tracks => List.unmodifiable(_tracks);

  late final Stream<Duration> positionStream = Stream<Duration>.multi((events) {
    var completed = 0;
    void done() {
      if (++completed == 2) events.close();
    }

    final native = _positions.stream.listen(
      (position) => events.add(_deferredPosition ?? position),
      onError: events.addError,
      onDone: done,
    );
    final restored = _deferredPositions.stream.listen(
      events.add,
      onError: events.addError,
      onDone: done,
    );
    events.add(_deferredPosition ?? currentPosition);
    events.onCancel = () async {
      await native.cancel();
      await restored.cancel();
    };
  }, isBroadcast: true);

  Duration? get _deferredPosition => _deferredRestore?.id == mediaItem.value?.id
      ? _deferredRestore?.position
      : null;
  Stream<Duration?> get durationStream async* {
    yield _usableDuration(_player.duration) ?? mediaItem.value?.duration;
    yield* _durations.stream;
  }

  /// Windows reports zero before the decoder knows the new stream's length.
  /// Keep the committed recording's length until the decoder measures it.
  static Duration? _usableDuration(Duration? value) =>
      value != null && value > Duration.zero ? value : null;

  /// Explicit seek work can leave just_audio's playing flag true. Listening
  /// accounting observes this edge instead of charging decoder seek latency.
  Stream<bool> get seekingStream => _seekingController.stream;
  bool get isSeeking => _isSeeking;
  Stream<void> get nativeRepeatBoundaryStream => _repeatBoundaries.stream;

  LoadedPlayback get loadedPlayback => _listeningPlayback(playbackState.value);
  Stream<LoadedPlayback> get loadedPlaybackStream =>
      _loadedPlaybackUpdates.stream;
  bool get changingListeningSource =>
      _listeningSourceSwitch?.load == _queueLoadEpoch;

  LoadedPlayback _listeningPlayback(PlaybackState state) {
    // While a same-song reload is in flight, pause measurement of the old
    // recording until its replacement is committed or the old source returns.
    final switching = changingListeningSource;
    final track = _loadedTrack?.id == mediaItem.value?.id ? _loadedTrack : null;
    if (switching || _pendingQueueEpoch != null || track == null) {
      return (
        track: track,
        state: state.copyWith(
          playing: false,
          processingState: AudioProcessingState.loading,
        ),
      );
    }
    return (track: track, state: state);
  }

  void _publishLoadedPlayback(PlaybackState state) {
    if (_loadedPlaybackUpdates.hasListener) {
      _loadedPlaybackUpdates.add(_listeningPlayback(state));
    }
  }

  void _beginListeningSourceSwitch() {
    final next = (load: _queueLoadEpoch, command: _userCommandEpoch);
    if (_listeningSourceSwitch == next) return;
    _listeningSourceSwitch = next;
    _publishLoadedPlayback(playbackState.value);
  }

  void _publishPlaybackState(PlaybackState state) {
    playbackState.add(state);
    _publishLoadedPlayback(state);
  }

  int? get androidAudioSessionId => _player.androidAudioSessionId;

  /// The existing single player owns this PCM effect and its native lifetime.
  /// A UI meter never changes playback, audio focus, routing or permissions.
  Future<Map<String, Object?>> musicRhythmFrame(bool enabled) async {
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.windows) {
      return await _windowsRhythm.invokeMapMethod<String, Object?>(
            'sample',
            enabled,
          ) ??
          const {};
    }
    return _player.musicRhythmFrame(enabled);
  }

  /// Account/entitlement checks belong to the Soda effect controller.
  Future<Map<String, Object?>> setQishuiAudioEffect(String? config) {
    _effectConfig = config;
    _invalidatePreparation();
    return _player.setSodaAudioEffect(config);
  }

  Future<Map<String, Object?>> qishuiAudioEffectStatus() =>
      _player.sodaAudioEffectStatus();

  /// The desktop effect status follows the player that still owns the queue.
  Future<Duration?> windowsSoundPlayingPosition() async {
    final player = _player;
    final position = await player.windowsPlayingPosition();
    return identical(player, _player) ? position : null;
  }

  /// The platform effect controller owns account state. Prepared and fading
  /// decoders must observe the same selection before another track is adopted.
  Future<Map<String, Object?>> setKugouAudioEffect(
    String? id, {
    DateTime? validUntil,
  }) {
    if (id != null && !availableKugouPcmEffectIds.contains(id)) {
      return Future.value({
        'configured': false,
        'failure': 'unsupported_effect',
      });
    }
    final result = _kugouEffectTail.then((_) async {
      _invalidatePreparation();
      await _cancelTransition();
      final status = await _player.setKugouAudioEffect(
        id,
        validUntil: validUntil,
      );
      if (status['failure'] == '') {
        _kugouEffectId = id;
        _kugouEffectValidUntil = validUntil;
        // A prefetch started while the player switched can still hold the
        // previous selection. Invalidate it before the next adoption.
        _invalidatePreparation();
      }
      return status;
    });
    _kugouEffectTail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, Object?>> kugouAudioEffectStatus() =>
      _player.kugouAudioEffectStatus();
  Stream<int?> get androidAudioSessionIdStream async* {
    yield _player.androidAudioSessionId;
    yield* _sessions.stream;
  }

  /// A modal MV may resume only while no later transport command supersedes it.
  int get transportRevision => _userCommandEpoch;

  /// Invalidates only the transport still owned by one Together application.
  /// A timeout cannot cancel a newer tap, account request or normally playing
  /// source. Epoch invalidation stops a late lookup from loading/autoplaying;
  /// it intentionally never issues a delayed stop against the next selection.
  bool cancelPendingTogetherPlayback(int expectedTransportRevision) {
    if (_userCommandEpoch != expectedTransportRevision) return false;
    ++_userCommandEpoch;
    ++_transportIntentEpoch;
    ++_queueLoadEpoch;
    if (_pendingQueueEpoch != null) {
      _pendingQueueEpoch = null;
      _resolutionError = '一起听播放同步等待重试';
      _cancelPlaybackStartGuard();
      _broadcastState(_player.playbackEvent);
    }
    return true;
  }

  bool _togetherCurrent(bool Function()? guard, int revision) =>
      guard == null || guard() && transportRevision == revision;
  Stream<PlaybackMode> get playbackModeStream async* {
    yield _mode;
    yield* _modeController.stream;
  }

  Stream<List<MediaItem>> get upcomingQueueStream async* {
    yield upcomingQueue;
    yield* _upcomingQueueController.stream;
  }

  /// Emits after a track has played continuously for one second. Queue restore
  /// and source preloading do not emit, so it is safe for recent-play history.
  Stream<Track> get consumedTrackStream => _consumedTrackController.stream;

  /// Emits only when the audio engine reaches the natural end of a track.
  Stream<Track> get completedTrackStream => _completedTrackController.stream;
  Stream<String> get userCommandStream => _userCommandController.stream;
  Stream<String> get togetherUserCommandStream =>
      _togetherUserCommandController.stream;
  Stream<SynchronizedTrackSelection> get togetherTrackSelections =>
      _togetherTrackSelections.stream;

  PlaybackMode get playbackMode => _mode;
  Duration get currentPosition =>
      _pendingQueueEpoch == null &&
          _resolutionError == null &&
          mediaItem.value?.id == _loadedTrackId
      ? _player.position
      : _deferredPosition ?? Duration.zero;

  /// The decoder length can disagree with the room's canonical song length.
  Duration? get currentDecodedDuration =>
      mediaItem.value?.id == _loadedTrackId ? _player.duration : null;

  /// Confirm an end event belongs to the active decoder, outside a seek or
  /// source load. A stale media item can still be visible during both.
  bool get kugouRoomDecoderCompleted =>
      !_isSeeking &&
      _pendingQueueEpoch == null &&
      _loadedTrackId != null &&
      mediaItem.value?.id == _loadedTrackId &&
      _player.processingState == ProcessingState.completed;

  /// Drop the suspect cache result and reopen the same recording once using
  /// the official resolver and direct transport. Only the room owns the seek.
  Future<void> recoverKugouRoomSource(
    Track recording,
    List<Track> queue, {
    required Duration position,
    required bool Function() current,
    bool autoplay = true,
  }) async {
    if (!current() || mediaItem.value?.id != recording.id) return;
    _directRemoteSourceIds.add(recording.id);
    _sourceCache.forget(_sourceKey(recording));
    await replaceQueue(
      [recording, ...queue.where((track) => track.id != recording.id)],
      initialPosition: position,
      autoplay: autoplay,
      togetherGuard: current,
      roomUpdate: true,
    );
  }

  int get currentIndex => _player.currentIndex ?? 0;
  @visibleForTesting
  int get debugAudioSourceCount => _player.sequence.length;
  @visibleForTesting
  bool get debugCurrentSourceFromCache => _currentSourceFromCache;
  @visibleForTesting
  bool get debugPauseFadeInProgress => _pauseFadeController.isFading;
  @visibleForTesting
  Future<bool> debugIsRemoteCacheComplete(String trackId) async {
    final source = _remoteCachingSources[trackId];
    if (source == null) return false;
    return (await source.cacheFile).exists();
  }

  @visibleForTesting
  Future<void> debugDispose() async {
    await _cacheCompletion?.cancel();
    _stopWarmup();
    _sourceCache.clear(_cancelTrackResolution);
    _windowsPrefix.clear();
    _transition.invalidate();
    await _cancelTransition();
    await _transition.clearPreparation();
    for (final sub in _nativeSubscriptions) {
      await sub.cancel();
    }
    await _positions.close();
    await _durations.close();
    await _sessions.close();
    await _repeatBoundaries.close();
    await _loadedPlaybackUpdates.close();
    await _transitionInterruptions?.cancel();
    sleepTimer.dispose();
    _cancelPlaybackStartGuard();
    _consumptionTimer?.cancel();
    await _pauseFadeController.cancel();
    await _cancelTransition();
    await _userCommandController.close();
    await _togetherUserCommandController.close();
    await _togetherTrackSelections.close();
    await _seekingController.close();
    await _deferredPositions.close();
    await _randomUpcomingController.close();
    await _player.dispose();
  }

  List<MediaItem> get upcomingQueue =>
      List<MediaItem>.unmodifiable(_upcomingMediaItems);

  /// Previous follows this session's transport history, independently of the
  /// listening statistics recorded for the account.
  List<Track> get playbackHistorySnapshot =>
      List<Track>.unmodifiable(_playbackHistory);

  /// Nearest Previous target first. The persisted window stores catalogue
  /// metadata and never needs to store temporary stream addresses.
  List<Track> get previousQueueSnapshot => [
    for (final track in _previousWarmupTracks())
      if (track.isRemote || track.source == TrackSource.qishui)
        track.copyWith(
          audioAsset: '',
          audioAlternatives: const [],
          audioHeaders: const {},
          clearAudioOrigin: true,
        )
      else
        track,
  ];

  List<Track> get playlistCycleSnapshot => _playlistCycle ?? const [];

  TrackSource? get _currentCatalogue =>
      trackForId(mediaItem.value?.id ?? '')?.source;

  bool _acceptsQueueTrack(Track track) =>
      _currentCatalogue?.acceptsQueueSource(track.source) ?? true;

  List<MediaItem> get _advanceCandidates {
    final manual = manuallyQueuedItems;
    final candidates = _playlistCycle != null
        ? manual
        : _continueAfterExplicitQueue && manual.isNotEmpty
        ? manual
        : _upcomingMediaItems;
    if (_currentCatalogue?.hasSeparatePlaybackQueue != true) return candidates;
    return candidates
        .where((item) {
          final track = trackForId(item.id);
          return track != null && _acceptsQueueTrack(track);
        })
        .toList(growable: false);
  }

  /// Snapshot used for persistence: current track followed by upcoming tracks.
  ///
  /// It intentionally excludes historical/fallback pools and de-duplicates by
  /// id, so restoration reproduces what the listener can actually play next.
  List<Track> get persistedQueue {
    final currentId = mediaItem.value?.id;
    final result = <Track>[];
    final seen = <String>{};
    if (currentId != null) {
      final current = trackForId(currentId);
      if (current != null) {
        result.add(current);
        seen.add(current.id);
      }
    }
    for (final item in _upcomingMediaItems) {
      final track = trackForId(item.id);
      if (track != null && _acceptsQueueTrack(track) && seen.add(track.id)) {
        result.add(track);
      }
    }
    return List<Track>.unmodifiable(result);
  }

  Future<void> _initialize() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    _transitionInterruptions = session.interruptionEventStream.listen((event) {
      _interruptionGain =
          event.begin && event.type == AudioInterruptionType.duck ? .5 : 1;
      if (event.begin) {
        _invalidatePreparation();
        // Let each decoder process its ordinary session interruption first.
        // An envelope must not undo system ducking or revive paused audio.
        unawaited(
          Future<void>.microtask(_cancelTransition).catchError((Object _) {}),
        );
      }
    });
    await _loadQueue(_tracks);
    await _applyPlaybackOrder();
  }

  /// Replaces the logical queue while protecting against stale async loads.
  ///
  /// [requiredUserCommandEpoch] is used by cold-session restoration: if the
  /// listener taps a track before the restore finishes, the restore is dropped
  /// rather than taking control back from that explicit command.
  Future<bool> _loadQueue(
    List<Track> tracks, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool preload = true,
    bool deferSource = false,
    int? requiredUserCommandEpoch,
    int? requiredTransportIntentEpoch,
    bool Function()? ownerCurrent,
    bool allowFailureRecovery = false,
    bool? roomAutoplay,
    bool shareRoomQueue = false,
  }) async {
    // Resolve one bounded queue snapshot, in order, without recursive loads or
    // recommendation refills. Each failed identity is removed for this round.
    // A newer tap, Pause, account change or failed global service cancels it.
    final intent = requiredTransportIntentEpoch ?? _transportIntentEpoch;
    var remaining = tracks;
    var index = initialIndex;
    if (tracks.isNotEmpty) {
      final selected = tracks[initialIndex.clamp(0, tracks.length - 1)];
      if (selected.source.hasSeparatePlaybackQueue) {
        remaining = tracks
            .where((track) => selected.source.acceptsQueueSource(track.source))
            .toList(growable: false);
        index = remaining.indexOf(selected);
      }
    }
    var position = initialPosition;
    final attempted = <String>{};
    while (true) {
      final attemptEpoch = _queueLoadEpoch + 1;
      try {
        return await MusicPlaybackTrace.run(
          MusicPlaybackRole.foreground,
          () => _loadQueueOnce(
            remaining,
            initialIndex: index,
            initialPosition: position,
            preload: preload,
            deferSource: deferSource,
            requiredUserCommandEpoch: requiredUserCommandEpoch,
            requiredTransportIntentEpoch: intent,
            ownerCurrent: ownerCurrent,
            roomAutoplay: roomAutoplay,
            shareRoomQueue: shareRoomQueue,
          ),
        );
      } on Object catch (error) {
        if (remaining.isEmpty ||
            !allowFailureRecovery ||
            deferSource ||
            intent != _transportIntentEpoch ||
            attemptEpoch != _queueLoadEpoch ||
            ownerCurrent?.call() == false ||
            (requiredUserCommandEpoch != null &&
                requiredUserCommandEpoch != _userCommandEpoch)) {
          rethrow;
        }
        final safeIndex = index.clamp(0, remaining.length - 1);
        final failed = remaining[safeIndex];
        if (_skipUnplayableTrack?.call(failed, error) != true) rethrow;
        attempted.add(failed.id);
        remaining = [
          ...remaining.skip(safeIndex + 1),
          ...remaining.take(safeIndex),
        ].where((track) => !attempted.contains(track.id)).toList();
        if (remaining.isEmpty) {
          _resolutionError = '本轮队列没有可播放的歌曲，已停止，请稍后重试';
          _publishPlaybackState(
            playbackState.value.copyWith(
              processingState: AudioProcessingState.error,
              playing: false,
              errorMessage: _resolutionError,
            ),
          );
          throw PlaybackContinuationException(_resolutionError!);
        }
        index = 0;
        position = Duration.zero;
      }
    }
  }

  Future<bool> _loadQueueOnce(
    List<Track> tracks, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool preload = true,
    bool deferSource = false,
    int? requiredUserCommandEpoch,
    int? requiredTransportIntentEpoch,
    bool Function()? ownerCurrent,
    bool? roomAutoplay,
    bool shareRoomQueue = false,
  }) async {
    final transportEpoch =
        requiredTransportIntentEpoch ?? _transportIntentEpoch;
    // A delayed, already superseded command must not invalidate the newer load.
    if (ownerCurrent?.call() == false ||
        transportEpoch != _transportIntentEpoch ||
        (requiredUserCommandEpoch != null &&
            requiredUserCommandEpoch != _userCommandEpoch)) {
      return false;
    }
    await _cancelTransition();
    if (transportEpoch != _transportIntentEpoch ||
        ownerCurrent?.call() == false ||
        (requiredUserCommandEpoch != null &&
            requiredUserCommandEpoch != _userCommandEpoch)) {
      return false;
    }
    final loadEpoch = ++_queueLoadEpoch;
    bool isCurrent() =>
        ownerCurrent?.call() != false &&
        loadEpoch == _queueLoadEpoch &&
        transportEpoch == _transportIntentEpoch &&
        (requiredUserCommandEpoch == null ||
            requiredUserCommandEpoch == _userCommandEpoch);
    if (!isCurrent()) return false;
    _cancelPlaybackStartGuard();
    _resolutionError = null;
    for (final track in tracks) {
      _knownTracks[track.id] = track;
    }
    if (tracks.isEmpty) {
      _deferredRestore = null;
      _pendingQueueEpoch = null;
      _loadedTrack = null;
      _tracks = <Track>[];
      queue.add(const <MediaItem>[]);
      _upcomingMediaItems = const <MediaItem>[];
      _publishUpcomingQueue();
      mediaItem.add(null);
      _publishLoadedPlayback(playbackState.value);
      _resetConsumptionConfirmation();
      _completionGate.reset();
      await _player.setAudioSources(const []);
      _trace('load-empty');
      return true;
    }

    final safeIndex = initialIndex.clamp(0, tracks.length - 1);
    final orderedTracks = <Track>[
      tracks[safeIndex],
      ...tracks.skip(safeIndex + 1),
      ...tracks.take(safeIndex),
    ];
    if (deferSource) {
      // Publish a paused, saved queue before resolving a short-lived audio URL.
      // Offline startup and expired sessions must leave the resume UI usable.
      _pendingQueueEpoch = null;
      _loadedTrack = null;
      _deferredRestore = (
        id: orderedTracks.first.id,
        position: initialPosition,
      );
      _resetConsumptionConfirmation();
      _completionGate.reset();
      await _player.stop();
      if (!isCurrent()) return false;
      await _player.setAudioSources(const []);
      if (!isCurrent()) return false;
      _tracks = orderedTracks;
      final items = orderedTracks.map((track) => track.toMediaItem()).toList();
      queue.add(items);
      _upcomingMediaItems = items.skip(1).toList(growable: false);
      mediaItem.add(items.first);
      _publishUpcomingQueue();
      _deferredPositions.add(initialPosition);
      _broadcastState(_player.playbackEvent);
      return true;
    }
    final reopenDesktopRoom =
        isWindowsDesktop &&
        _deferredRestore != null &&
        orderedTracks.first.source == TrackSource.netease &&
        _canWarmInRoom(TrackSource.netease);
    if (_deferredRestore?.id != orderedTracks.first.id) _deferredRestore = null;
    _pendingQueueEpoch = loadEpoch;
    _resetConsumptionConfirmation();
    _completionGate.reset();
    final requestedTrack = orderedTracks.first;
    if (roomAutoplay != null &&
        requestedTrack.source == TrackSource.netease &&
        _synchronizedAddressWarmup?.call() == true &&
        _togetherTrackSelections.hasListener) {
      _togetherTrackSelections.add((
        queue: List.unmodifiable(orderedTracks),
        track: requestedTrack,
        position: initialPosition,
        playing: roomAutoplay,
        shareQueue: shareRoomQueue,
      ));
    }
    final sourceKey = _sourceKey(requestedTrack);
    _stopWarmup(keep: sourceKey);
    final joinedPreparation = _sourceCache.preparing(sourceKey);
    final prepared = _transition.ready;
    if (prepared != null &&
        (prepared.resumePosition == null
            ? initialPosition == Duration.zero ||
                  (_transition.roomPreparation &&
                      initialPosition <= const Duration(seconds: 5))
            : _deferredRestore?.id == requestedTrack.id &&
                  prepared.resumePosition == initialPosition) &&
        prepared.sourceKey == sourceKey &&
        prepared.player.processingState == ProcessingState.ready &&
        DateTime.now().difference(prepared.created) <
            PlaybackSourceCache.lifetime) {
      _transition.ready = null;
      _transition.roomPreparation = false;
      final previous = _player;
      _player = prepared.player;
      _bindPlayer(_player);
      _currentSourceFromCache = false;
      final restore = _player.setVolume(_activePlaybackGain);
      if (prepared.resumePosition == null && initialPosition > Duration.zero) {
        // A follower may already be a few seconds into the same ready source.
        // Seek locally instead of opening the warmed URL a second time.
        await _player.seek(initialPosition);
      }
      if (isWindowsDesktop) {
        if (previous.playing) await previous.pause().catchError((Object _) {});
        unawaited(_transition.retireDecoder(previous));
      } else {
        await previous.stop();
        await previous.dispose();
      }
      await restore;
      if (!isCurrent()) return false;
      orderedTracks[0] = prepared.track;
      final publication = _publishPrepared(
        orderedTracks,
        isCurrent,
      ).catchError((Object _) => false);
      final published = await publication;
      if (!isCurrent()) return false;
      await _player.setMusicOutputOwner('mesting-music');
      _recordPlaybackPhase(
        requestedTrack,
        MusicDiagnosticPhase.playbackOpen,
        MusicNetworkOutcome.success,
      );
      return published;
    }
    _invalidatePreparation();
    // Stop is issued before any network work. Publish loading before changing
    // identity so listening reporters never attribute the old audio to it.
    final stopped = _player.stop();
    _broadcastState(_player.playbackEvent);
    _tracks = orderedTracks;
    final selectedItems = orderedTracks.map((t) => t.toMediaItem()).toList();
    queue.add(selectedItems);
    _upcomingMediaItems = selectedItems.skip(1).toList(growable: false);
    mediaItem.add(selectedItems.first);
    _publishUpcomingQueue();
    var phase = MusicDiagnosticPhase.playbackResolve;
    final loadClock = Stopwatch()..start();
    try {
      await stopped;
      if (!isCurrent()) return false;
      if (reopenDesktopRoom) {
        // Media Foundation's previous deck was detached during account
        // hydration. Open the verified room source on a fresh native session.
        final previous = _player;
        final decoder = _newPreparedPlayer();
        _player = decoder;
        _bindPlayer(decoder);
        unawaited(_transition.retireDecoder(previous));
        await decoder.setMusicOutputOwner('mesting-music');
        if (!isCurrent()) return false;
      }
      var reused = false;
      if (_trackPlaybackResolver != null || _ownedResolver != null) {
        try {
          final lookup = await _resolveForPlayback(
            requestedTrack,
            speculative: false,
          );
          if (!isCurrent()) return false;
          reused = lookup.reused;
          orderedTracks[0] = lookup.track;
        } catch (_) {
          if (!isCurrent()) return false;
          // A joined speculative failure is followed by the normal lookup on
          // the user's path. Report only the result of the current selection.
          if (!_sourceCache.preparing(sourceKey) && !joinedPreparation) rethrow;
          _sourceCache.forget(sourceKey);
          final lookup = await _resolveForPlayback(
            requestedTrack,
            speculative: false,
          );
          if (!isCurrent()) return false;
          orderedTracks[0] = lookup.track;
        }
        _knownTracks[orderedTracks.first.id] = orderedTracks.first;
      }
      _recordPlaybackPhase(
        requestedTrack,
        phase,
        MusicNetworkOutcome.success,
        elapsedMs: loadClock.elapsedMilliseconds,
      );
      phase = MusicDiagnosticPhase.playbackOpen;
      // A saved file is ready independently of every queue item's artwork.
      // URI artwork can be consumed by the notification layer on its own time.
      final restoring = _deferredRestore?.id == requestedTrack.id;
      final mediaItems = orderedTracks.first.hasLocalAudio || restoring
          ? orderedTracks.map((track) => track.toMediaItem()).toList()
          : await Future.wait(orderedTracks.map(_mediaItemFor));
      if (!isCurrent()) {
        _trace('load-stale-before-source epoch=$loadEpoch');
        return false;
      }

      final policy = preload && _allowsSourceRecovery
          ? _candidatePolicy?.call(requestedTrack)
          : null;
      if (policy != null && orderedTracks.first.isRemote) {
        final loaded = await _openPlaybackCandidates(
          initial: orderedTracks.first,
          sourceKey: sourceKey,
          policy: policy,
          isCurrent: () =>
              isCurrent() && sourceKey == _sourceKey(requestedTrack),
          position: initialPosition,
          seekAfterOpen: reopenDesktopRoom,
        );
        if (loaded == null || !isCurrent()) return false;
        orderedTracks[0] = loaded.track;
        mediaItems[0] = loaded.item;
        _knownTracks[loaded.track.id] = loaded.track;
        _tracks = orderedTracks;
        queue.add(mediaItems);
        _upcomingMediaItems = mediaItems.skip(1).toList(growable: false);
        mediaItem.add(loaded.item);
      } else {
        final activeSource = await _audioSourceFor(
          orderedTracks.first,
          mediaItems.first,
          prefixScope: sourceKey,
        );
        if (!isCurrent()) {
          _trace('load-stale-after-source-resolution epoch=$loadEpoch');
          return false;
        }
        // Refine the selected metadata with the resolved source, keeping its identity.
        _tracks = orderedTracks;
        queue.add(mediaItems);
        _upcomingMediaItems = mediaItems.skip(1).toList(growable: false);
        mediaItem.add(mediaItems.first);
        await _configureLoudness(_player, orderedTracks.first);
        if (!isCurrent()) return false;
        try {
          final open = _player.setAudioSources(
            <AudioSource>[activeSource],
            preload: preload,
            initialIndex: 0,
            initialPosition: initialPosition,
          );
          if (isWindowsDesktop && orderedTracks.first.hasLocalAudio) {
            // Media Foundation can fail before delivering a final session
            // state. Native errors remain visible and a stalled file can retry.
            await open.timeout(const Duration(seconds: 12));
          } else {
            await open;
          }
        } on Object catch (error) {
          if (!isCurrent()) return false;
          final selected = orderedTracks.first;
          if (reused && _recoverableNetworkLoad(error)) {
            // The cached URL can expire earlier than our in-memory deadline.
            // Refresh it once and reopen at the user's selected position.
            _sourceCache.forget(sourceKey);
            _rejectCachedSource?.call(selected);
            final refreshed = await _resolveForPlayback(
              requestedTrack,
              speculative: false,
            );
            if (!isCurrent()) return false;
            final item = await _mediaItemFor(refreshed.track);
            final source = await _audioSourceFor(
              refreshed.track,
              item,
              skipPrefix: true,
            );
            if (!isCurrent()) return false;
            await _configureLoudness(_player, refreshed.track);
            if (!isCurrent()) return false;
            await _player.setAudioSources(
              [source],
              preload: preload,
              initialIndex: 0,
              initialPosition: initialPosition,
            );
            if (!isCurrent()) return false;
            orderedTracks[0] = refreshed.track;
            mediaItems[0] = item;
            _knownTracks[refreshed.track.id] = refreshed.track;
            queue.add(List.of(mediaItems));
            mediaItem.add(item);
          } else {
            MusicNetworkDiagnostics.shared.record(
              platform: 'audio',
              operation: MusicNetworkOperation.audio,
              outcome: classifyMusicNetworkError(error),
              transport: 'cache',
            );
            // Initial preparation errors were excluded by the playback-event guard,
            // so the existing direct retry never ran for this common failure path.
            // Retry the same recording/quality once; no skip or listening is added.
            // Existing pinned cache API; the fork has bounded network regressions.
            // ignore: experimental_member_use
            if (activeSource is! LockCachingAudioSource &&
                    !_usesAndroidPrefix(selected) &&
                    !_currentSourceFromCache ||
                !_recoverableNetworkLoad(error) ||
                !selected.isRemote ||
                !_directRemoteSourceIds.add(selected.id)) {
              rethrow;
            }
            final direct = await _audioSourceFor(selected, mediaItems.first);
            if (!isCurrent()) return false;
            try {
              await _player.setAudioSources(
                [direct],
                preload: preload,
                initialIndex: 0,
                initialPosition: initialPosition,
              );
            } on Object {
              if (!isCurrent()) return false;
              var restored = false;
              // Alternatives are supplied by this exact resolved recording, never
              // guessed from CDN patterns or borrowed from another source/quality.
              for (final backup in publicAudioAlternatives(
                selected.audioAlternatives,
              )) {
                if (!isCurrent()) return false;
                final candidate = selected.copyWith(audioAsset: backup);
                final candidateItem = await _mediaItemFor(candidate);
                final candidateSource = await _audioSourceFor(
                  candidate,
                  candidateItem,
                );
                if (!isCurrent()) return false;
                try {
                  await _player.setAudioSources(
                    [candidateSource],
                    preload: preload,
                    initialIndex: 0,
                    initialPosition: initialPosition,
                  );
                } on Object {
                  if (!isCurrent()) return false;
                  continue;
                }
                if (!isCurrent()) return false;
                orderedTracks[0] = candidate;
                _knownTracks[candidate.id] = candidate;
                mediaItems[0] = candidateItem;
                queue.add(List.of(mediaItems));
                mediaItem.add(candidateItem);
                restored = true;
                break;
              }
              if (!restored) rethrow;
            }
            MusicNetworkDiagnostics.shared.record(
              platform: 'audio',
              operation: MusicNetworkOperation.audio,
              outcome: MusicNetworkOutcome.success,
              attempt: 2,
              transport: 'nativeAudio',
            );
          }
        }
      }
      if (!isCurrent()) {
        _trace('load-stale-after-source epoch=$loadEpoch');
        return false;
      }
      _recordPlaybackPhase(
        requestedTrack,
        phase,
        MusicNetworkOutcome.success,
        elapsedMs: loadClock.elapsedMilliseconds,
      );
      _pendingQueueEpoch = null;
      _loadedTrack = orderedTracks.first;
      _sourceCache.rememberPlayed(sourceKey, orderedTracks.first);
      _deferredRestore = null;
      _handleDuration(_player.duration);
      _broadcastState(_player.playbackEvent);
      _publishUpcomingQueue();
      // The native engine has one active source. Its index often stays at zero,
      // so distinct currentIndex events cannot own the logical playback history.
      _recordPlaybackHistory(orderedTracks.first);
      await _applyPlaybackOrder();
      _scheduleConsumptionConfirmation();
      _trace(
        'load-current id=${mediaItems.first.id} '
        'upcoming=${_upcomingMediaItems.length} sourceCount=${_player.sequence.length}',
      );
      return true;
    } on Object catch (error) {
      if (!isCurrent()) return false;
      _recordPlaybackPhase(
        requestedTrack,
        phase,
        classifyMusicNetworkError(error),
        elapsedMs: loadClock.elapsedMilliseconds,
      );
      _pendingQueueEpoch = null;
      _resolutionError = error is PlaybackContinuationException
          ? error.message
          : '歌曲加载失败，请重试或选择其他音源';
      _publishPlaybackState(
        playbackState.value.copyWith(
          processingState: AudioProcessingState.error,
          playing: false,
          updatePosition: _deferredPosition ?? Duration.zero,
          errorMessage: _resolutionError,
        ),
      );
      rethrow;
    } finally {
      // An abandoned UI owner can return after publishing loading. Only clear
      // this load's marker; a newer selection retains its own pending state.
      if (_pendingQueueEpoch == loadEpoch) {
        _pendingQueueEpoch = null;
        if (loadEpoch == _queueLoadEpoch) {
          _broadcastState(_player.playbackEvent);
        }
      }
    }
  }

  void _recordPlaybackPhase(
    Track track,
    MusicDiagnosticPhase phase,
    MusicNetworkOutcome outcome, {
    int elapsedMs = 0,
  }) {
    MusicNetworkDiagnostics.shared.record(
      platform: track.source.name,
      operation: phase == MusicDiagnosticPhase.playbackResolve
          ? MusicNetworkOperation.playbackUrl
          : MusicNetworkOperation.audio,
      outcome: outcome,
      elapsedMs: elapsedMs,
      phase: phase,
      transport: phase == MusicDiagnosticPhase.playbackResolve
          ? 'dart'
          : 'nativeAudio',
    );
  }

  Future<MediaItem> _mediaItemFor(Track track) async {
    if (track.isRemote) return track.toMediaItem();
    final localArtwork = Uri.tryParse(track.coverAsset);
    // A downloaded recording often retains its online artwork. It is media
    // metadata, not an audio prerequisite; never load that URL as an asset.
    if (localArtwork?.scheme == 'https' ||
        localArtwork?.scheme == 'http' ||
        track.source != TrackSource.local && track.hasLocalAudio) {
      return track.toMediaItem();
    }
    if (localArtwork != null &&
        (localArtwork.scheme == 'file' || localArtwork.scheme == 'content')) {
      return track.toMediaItem(artUri: localArtwork);
    }
    final cached = _artworkUriCache[track.coverAsset];
    if (cached != null) return track.toMediaItem(artUri: cached);

    try {
      final bytes = await rootBundle.load(track.coverAsset);
      final cacheDirectory = await getTemporaryDirectory();
      final artworkDirectory = Directory(
        '${cacheDirectory.path}${Platform.pathSeparator}notification_artwork',
      );
      await artworkDirectory.create(recursive: true);
      final extension = _fileExtension(track.coverAsset);
      final safeId = track.id.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
      final artworkFile = File(
        '${artworkDirectory.path}${Platform.pathSeparator}$safeId$extension',
      );
      final data = bytes.buffer.asUint8List(
        bytes.offsetInBytes,
        bytes.lengthInBytes,
      );
      if (!await artworkFile.exists() ||
          await artworkFile.length() != data.length) {
        await artworkFile.writeAsBytes(data, flush: true);
      }
      final uri = artworkFile.uri;
      _artworkUriCache[track.coverAsset] = uri;
      return track.toMediaItem(artUri: uri);
    } on Object {
      // Playback should remain available even if an individual artwork asset
      // cannot be prepared for the Android media notification.
      return track.toMediaItem();
    }
  }

  String _fileExtension(String path) {
    final cleanPath = path.split('?').first;
    final dot = cleanPath.lastIndexOf('.');
    if (dot < 0 || dot < cleanPath.lastIndexOf('/')) return '.png';
    return cleanPath.substring(dot).toLowerCase();
  }

  /// A programming/decoder failure must not be converted into a successful
  /// network retry. Android's pinned player reports source I/O as type 0;
  /// renderer/codec failures use different ExoPlaybackException types.
  static bool _recoverableNetworkLoad(Object error) =>
      error is SocketException ||
      error is HttpException ||
      error is TlsException ||
      error is TimeoutException ||
      error is PlayerException && error.code == 0;

  Future<AudioSource> _audioSourceFor(
    Track track,
    MediaItem item, {
    bool direct = false,
    bool skipPrefix = false,
    Object? prefixScope,
  }) async {
    if (track.isRemote) {
      final remoteUri = Uri.parse(track.audioAsset);
      if (direct || _directRemoteSourceIds.contains(track.id)) {
        _currentSourceFromCache = false;
        _trace('source-remote id=${track.id} strategy=direct');
        return AudioSource.uri(
          remoteUri,
          headers: track.audioHeaders.isEmpty
              ? null
              : publicAudioHeaders(track.audioHeaders),
          tag: item,
        );
      }
      // Existing pinned audio/cache or schema migration API; covered by regression tests.
      File? cacheFile;
      try {
        cacheFile = await _diskStorage?.stableFile(
          _diskOwner?.call(),
          track,
          remoteUri,
        );
      } on Object {
        // A storage failure does not change which online source can play.
      }
      // ignore: experimental_member_use
      final cachingSource = LockCachingAudioSource(
        remoteUri,
        cacheFile: cacheFile,
        headers: publicAudioHeaders(track.audioHeaders),
        tag: item,
      );
      _remoteCachingSources[track.id] = cachingSource;
      final resolved = await cachingSource.resolve();
      if (!skipPrefix &&
          cacheFile == null &&
          identical(resolved, cachingSource) &&
          _usesAndroidPrefix(track)) {
        _currentSourceFromCache = false;
        return _prefixCache.source(track, item);
      }
      if (!skipPrefix &&
          cacheFile == null &&
          identical(resolved, cachingSource) &&
          _usesWindowsPrefix(track)) {
        final prefetched = _windowsPrefix.source(
          prefixScope ?? _sourceKey(track),
          track,
          item,
        );
        if (prefetched != null) {
          _currentSourceFromCache = true;
          return prefetched;
        }
      }
      _currentSourceFromCache = !identical(resolved, cachingSource);
      if (_diskStorage != null) {
        if (_currentSourceFromCache) {
          unawaited(
            cachingSource.cacheFile
                .then((file) => file.setLastModified(DateTime.now()))
                .then<void>((_) {}, onError: (Object _) {}),
          );
        }
        unawaited(_cacheCompletion?.cancel());
        _cacheCompletion = cachingSource.downloadProgressStream
            .where((progress) => progress >= 1)
            .take(1)
            .listen((_) => _scheduleCacheTrim(), onError: (Object _) {});
      }
      _trace(
        'source-remote id=${track.id} strategy=cache '
        'cacheHit=$_currentSourceFromCache',
      );
      return resolved;
    }
    _currentSourceFromCache = false;
    final localUri = Uri.tryParse(track.audioAsset);
    if (localUri != null &&
        (localUri.scheme == 'file' || localUri.scheme == 'content')) {
      return AudioSource.uri(localUri, tag: item);
    }
    return AudioSource.asset(track.audioAsset, tag: item);
  }

  void _handleCurrentIndex(int? index) {
    if (_refreshingSource ||
        _pendingQueueEpoch != null ||
        mediaItem.value?.id != _loadedTrackId) {
      return;
    }
    final items = queue.value;
    if (index == null || index < 0 || index >= items.length) return;
    final current = items[index];
    mediaItem.add(current);
    if (!_continueAfterExplicitQueue) {
      final track = trackForId(current.id);
      if (track != null) _recordPlaybackHistory(track);
    }
    _scheduleConsumptionConfirmation();
    _broadcastState(_player.playbackEvent);
  }

  void _recordPlaybackHistory(Track currentTrack) {
    if (_playbackHistory.isNotEmpty &&
        !currentTrack.source.acceptsQueueSource(_playbackHistory.last.source)) {
      _playbackHistory.clear();
    }
    if (!_historyNavigation &&
        (_playbackHistory.isEmpty ||
            _playbackHistory.last.id != currentTrack.id)) {
      _playbackHistory.add(currentTrack);
      if (_playbackHistory.length > 100) _playbackHistory.removeAt(0);
    }
    _historyNavigation = false;
  }

  void _resetConsumptionConfirmation() {
    _consumptionTimer?.cancel();
    _consumptionTimer = null;
    _confirmedConsumedMediaId = null;
  }

  void _scheduleConsumptionConfirmation() {
    final currentId = mediaItem.value?.id;
    if (_pendingQueueEpoch != null ||
        _player.processingState != ProcessingState.ready ||
        !_player.playing ||
        currentId == null ||
        currentId == _confirmedConsumedMediaId ||
        _consumptionTimer != null) {
      if (!_player.playing) {
        _consumptionTimer?.cancel();
        _consumptionTimer = null;
      }
      return;
    }
    _consumptionTimer = Timer(const Duration(seconds: 1), () {
      _consumptionTimer = null;
      if (!_player.playing || mediaItem.value?.id != currentId) return;
      _confirmCurrentConsumed(currentId);
    });
  }

  void _confirmCurrentConsumed(String currentId) {
    if (_confirmedConsumedMediaId == currentId) return;
    _confirmedConsumedMediaId = currentId;
    final consumedTrack = trackForId(currentId);
    if (consumedTrack != null) {
      _consumedTrackController.add(consumedTrack);
      _diskStorage?.notePlay(_diskOwner?.call(), consumedTrack);
      _scheduleCacheTrim();
    }

    // Update application-level queue metadata only. Do not call
    // setAudioSources here: the active source must keep playing while the UI
    // removes the consumed track from its pending-queue representation.
    final previousUpcomingLength = _upcomingMediaItems.length;
    _upcomingMediaItems = QueueEngine.withoutId(
      _upcomingMediaItems,
      currentId,
      idOf: (item) => item.id,
    );
    _tracks = QueueEngine.keepCurrentAndRemoveDuplicate(
      _tracks,
      currentId,
      idOf: (track) => track.id,
    );
    queue.add(
      QueueEngine.keepCurrentAndRemoveDuplicate(
        queue.value,
        currentId,
        idOf: (item) => item.id,
      ),
    );
    if (_upcomingMediaItems.length != previousUpcomingLength) {
      _publishUpcomingQueue();
    }
    _trace(
      'consumed id=$currentId upcoming=${_upcomingMediaItems.length} '
      'sourceCount=${_player.sequence.length}',
    );
  }

  void _publishUpcomingQueue() {
    if (_continueAfterExplicitQueue) {
      // Manual additions take priority in BOTH the visible queue and actual
      // playback; the old grouped sheet already presented this ordering.
      _upcomingMediaItems = [
        ..._upcomingMediaItems.where(
          (item) => !_recommendedUpcomingIds.contains(item.id),
        ),
        ..._upcomingMediaItems.where(
          (item) => _recommendedUpcomingIds.contains(item.id),
        ),
      ];
    }
    _upcomingQueueController.add(upcomingQueue);
    if (_reservedRandomUpcoming.isNotEmpty) {
      final ids = _upcomingMediaItems.map((item) => item.id).toSet();
      _reservedRandomUpcoming.removeWhere((id) => !ids.contains(id));
    }
    if (_pendingQueueEpoch == null &&
        _warmupQueueKey != null &&
        _warmupQueueKey != _nextQueueKey()) {
      _stopWarmup();
    }
    if (_transition.ready?.queueKey != null &&
        _transition.ready!.queueKey != _nextQueueKey()) {
      _invalidatePreparation();
    }
  }

  void _handleDuration(Duration? duration) {
    if (_usableDuration(duration) == null ||
        _pendingQueueEpoch != null ||
        mediaItem.value?.id != _loadedTrackId) {
      return;
    }
    final current = mediaItem.value;
    if (current == null || duration == null || current.duration == duration) {
      return;
    }
    mediaItem.add(current.copyWith(duration: duration));
    final known = trackForId(current.id);
    // Decoder measurements belong to this exact recording. Persist a complete
    // source's duration, but never replace full-song metadata with a preview.
    if (known != null && !known.isPreview && duration > Duration.zero) {
      _knownTracks[current.id] = known.copyWith(duration: duration);
      var changed = false;
      _upcomingMediaItems = _upcomingMediaItems
          .map((item) {
            if (item.id != current.id || item.duration == duration) return item;
            changed = true;
            return item.copyWith(duration: duration);
          })
          .toList(growable: false);
      if (changed) _publishUpcomingQueue();
    }
  }

  void _handlePosition(Duration position) {
    sleepTimer.checkDeadline();
    _tickPreparation(position);
    if (position <= Duration.zero) return;
    _cancelPlaybackStartGuard();
    // Source replacement can update the current index before any bytes have
    // played. Count a failure as recovered only after real progress arrives.
    _consecutiveLoadFailures = 0;
  }

  bool _isNetworkTrack(Track track) {
    final uri = Uri.tryParse(track.audioAsset);
    return uri != null && (uri.scheme == 'http' || uri.scheme == 'https');
  }

  void _cancelPlaybackStartGuard() {
    _playbackStartTimer?.cancel();
    _playbackStartTimer = null;
  }

  void _armPlaybackStartGuard() {
    _cancelPlaybackStartGuard();
    final trackId = mediaItem.value?.id;
    final track = trackId == null ? null : trackForId(trackId);
    if (trackId == null || track == null || !_isNetworkTrack(track)) return;

    final loadEpoch = _queueLoadEpoch;
    _playbackStartTimer = Timer(_playbackStartGuard.timeout, () {
      _playbackStartTimer = null;
      if (mediaItem.value?.id != trackId || _queueLoadEpoch != loadEpoch) {
        return;
      }
      if (!_playbackStartGuard.shouldReportStalled(
        isNetworkSource: true,
        playing: _player.playing,
        processingState: _player.processingState,
        position: _player.position,
      )) {
        return;
      }
      _trace('start-watchdog-stalled id=$trackId');
      unawaited(
        _handlePlaybackFailure(
          StateError('音源未返回可播放的音频数据'),
          origin: 'start-watchdog',
          expectedTrackId: trackId,
          expectedLoadEpoch: loadEpoch,
        ),
      );
    });
  }

  Future<void> _handlePlaybackFailure(
    Object error, {
    StackTrace? stackTrace,
    required String origin,
    String? expectedTrackId,
    int? expectedLoadEpoch,
  }) async {
    final failedTrackId = expectedTrackId ?? mediaItem.value?.id;
    final failureEpoch = expectedLoadEpoch ?? _queueLoadEpoch;
    if (_refreshingSource ||
        failedTrackId == null ||
        (expectedTrackId != null && mediaItem.value?.id != expectedTrackId) ||
        (expectedLoadEpoch != null && _queueLoadEpoch != expectedLoadEpoch) ||
        _handlingPlaybackFailure ||
        (_lastFailedTrackId == failedTrackId &&
            _lastFailedLoadEpoch == failureEpoch)) {
      return;
    }

    _handlingPlaybackFailure = true;
    _lastFailedTrackId = failedTrackId;
    _lastFailedLoadEpoch = failureEpoch;
    var restartRecoveredTrack = false;
    try {
      _cancelPlaybackStartGuard();
      _completionGate.reset();
      _resetConsumptionConfirmation();
      final failedTrack = trackForId(failedTrackId);
      // The cache proxy improves repeat playback, but a few source hosts do
      // not cooperate with its HTTP/range requests. Retry the same source once
      // directly before treating the link itself as unavailable.
      if (failedTrack != null &&
          _isNetworkTrack(failedTrack) &&
          _directRemoteSourceIds.add(failedTrackId)) {
        _sourceCache.forget(_sourceKey(failedTrack));
        _rejectCachedSource?.call(failedTrack);
        _trace('playback-retry-direct id=$failedTrackId origin=$origin');
        try {
          final applied = await _loadQueue(_tracks);
          if (applied) {
            await _applyPlaybackOrder();
            await _startPlayer();
            return;
          }
        } on Object catch (retryError, retryStackTrace) {
          developer.log(
            'direct-playback-retry-failed',
            name: 'MestingAudio',
            error: retryError,
            stackTrace: retryStackTrace,
          );
        }
      }

      if (mediaItem.value?.id != failedTrackId) return;
      try {
        await _player.pause();
      } on Object {
        // The terminal error state below is still more useful than leaving the
        // UI looking as though a zero-length song is currently playing.
      }
      developer.log(
        'playback-failed origin=$origin',
        name: 'MestingAudio',
        error: error,
        stackTrace: stackTrace,
      );
      _publishPlaybackState(
        playbackState.value.copyWith(
          processingState: AudioProcessingState.error,
          playing: false,
          errorMessage: '当前音源不可播放，请切换歌曲后重试',
        ),
      );
      _consecutiveLoadFailures += 1;
      _trace(
        'playback-failed id=$failedTrackId origin=$origin '
        'failures=$_consecutiveLoadFailures',
      );
      if (failedTrack?.source == TrackSource.qishui) {
        // Native failures share the same bounded recovery as lookup failures.
        // Consume only the remaining snapshot; do not wrap to failed tracks or
        // fetch an unbounded recommendation chain after the entire queue fails.
        if (_skipUnplayableTrack?.call(failedTrack!, error) != true) return;
        final remaining = _tracks
            .skip(1)
            .where((track) => track.id != failedTrackId)
            .toList();
        if (remaining.isEmpty) {
          _resolutionError = '本轮队列没有可播放的歌曲，已停止，请稍后重试';
          _publishPlaybackState(
            playbackState.value.copyWith(
              processingState: AudioProcessingState.error,
              playing: false,
              errorMessage: _resolutionError,
            ),
          );
          return;
        }
        final intent = _transportIntentEpoch;
        final command = _userCommandEpoch;
        try {
          final applied = await _loadQueue(
            remaining,
            requiredTransportIntentEpoch: intent,
            requiredUserCommandEpoch: command,
            allowFailureRecovery: true,
          );
          restartRecoveredTrack =
              applied &&
              intent == _transportIntentEpoch &&
              command == _userCommandEpoch;
        } on Object {
          // The source loader has already published its classified terminal
          // state. Runtime recovery has no UI awaiting this Future to catch it.
        }
        return;
      }
      if (_consecutiveLoadFailures <= 4) {
        // A broken source must not be repeated forever in single-track mode.
        unawaited(
          _advancePlayback(
            forward: true,
            automatic: true,
            bypassSingleRepeat: true,
          ),
        );
      }
    } finally {
      _handlingPlaybackFailure = false;
      // Play may fail synchronously. Release the previous failure before
      // starting this track so its own error can advance the remaining queue.
      if (restartRecoveredTrack) await _startPlayer();
    }
  }

  void _broadcastState(PlaybackEvent event) {
    final bound =
        _pendingQueueEpoch == null &&
        _resolutionError == null &&
        mediaItem.value?.id == _loadedTrackId;
    _scheduleConsumptionConfirmation();
    if (_lastLoggedPlaying != _player.playing ||
        _lastLoggedProcessingState != _player.processingState) {
      _lastLoggedPlaying = _player.playing;
      _lastLoggedProcessingState = _player.processingState;
      _trace(
        'state playing=${_player.playing} '
        'processing=${_player.processingState.name} '
        'positionMs=${_player.position.inMilliseconds}',
      );
    }
    _publishPlaybackState(
      PlaybackState(
        controls: [
          MediaControl.custom(
            androidIcon: _currentFavorite
                ? 'drawable/ic_notification_favorite'
                : 'drawable/ic_notification_favorite_border',
            label: _currentFavorite ? '取消收藏' : '收藏',
            name: notificationToggleFavoriteAction,
          ),
          MediaControl.skipToPrevious,
          if (_player.playing) MediaControl.pause else MediaControl.play,
          MediaControl.skipToNext,
          MediaControl.custom(
            androidIcon: _lyricsOverlayVisible
                ? 'drawable/ic_notification_lyrics_on'
                : 'drawable/ic_notification_lyrics',
            label: _lyricsOverlayLocked
                ? '解锁桌面歌词'
                : _lyricsOverlayVisible
                ? '关闭桌面歌词'
                : '打开桌面歌词',
            name: notificationToggleLyricsAction,
          ),
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [1, 2, 3],
        processingState: _resolutionError != null
            ? AudioProcessingState.error
            : _pendingQueueEpoch != null
            ? AudioProcessingState.loading
            : !bound
            ? AudioProcessingState.idle
            : switch (_player.processingState) {
                ProcessingState.idle => AudioProcessingState.idle,
                ProcessingState.loading => AudioProcessingState.loading,
                ProcessingState.buffering => AudioProcessingState.buffering,
                ProcessingState.ready => AudioProcessingState.ready,
                ProcessingState.completed => AudioProcessingState.completed,
              },
        playing: bound && _player.playing,
        errorMessage: _resolutionError,
        updatePosition: bound
            ? _player.position
            : _deferredPosition ?? Duration.zero,
        bufferedPosition: bound ? _player.bufferedPosition : Duration.zero,
        speed: _player.speed,
        queueIndex: mediaItem.value == null ? null : 0,
        repeatMode: switch (_order.repeat) {
          PlaybackRepeat.off => AudioServiceRepeatMode.none,
          PlaybackRepeat.all => AudioServiceRepeatMode.all,
          PlaybackRepeat.one => AudioServiceRepeatMode.one,
        },
        shuffleMode: _order.shuffle
            ? AudioServiceShuffleMode.all
            : AudioServiceShuffleMode.none,
      ),
    );
  }

  Future<void> updateNotificationExtras({
    required bool favorite,
    required bool lyricsOverlayVisible,
    required bool lyricsOverlayLocked,
  }) async {
    if (_currentFavorite == favorite &&
        _lyricsOverlayVisible == lyricsOverlayVisible &&
        _lyricsOverlayLocked == lyricsOverlayLocked) {
      return;
    }
    _currentFavorite = favorite;
    _lyricsOverlayVisible = lyricsOverlayVisible;
    _lyricsOverlayLocked = lyricsOverlayLocked;
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == notificationToggleLyricsAction) {
      final permissionRequestLaunched =
          await _requestOverlayPermissionFromNotification();
      customEvent.add(<String, Object?>{
        'action': name,
        'permissionRequestLaunched': permissionRequestLaunched,
      });
      return;
    }
    if (name == notificationToggleFavoriteAction) {
      customEvent.add(<String, Object?>{'action': name});
      return;
    }
    await super.customAction(name, extras);
  }

  Future<bool> _requestOverlayPermissionFromNotification() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      return await _lyricsOverlayChannel.invokeMethod<bool>(
            'requestPermissionFromNotification',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<void> play({bool Function()? togetherGuard}) async {
    if (_restoringPlaybackOwner ||
        togetherGuard?.call() == false ||
        togetherGuard == null && _togetherCanResume?.call() == false) {
      return;
    }
    _awaitingRestoredPlayback = false;
    final restartAfterSleep = _sleepStoppedAtCompletion;
    _markUserCommand('play', together: togetherGuard != null);
    if (_deferredRestore case (id: final id, position: final position)) {
      _resumeTiming = (id: id, position: position, clock: Stopwatch()..start());
    }
    final togetherRevision = transportRevision;
    await _ready;
    if (!_togetherCurrent(togetherGuard, togetherRevision)) return;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    if (!_togetherCurrent(togetherGuard, togetherRevision)) return;
    if (restartAfterSleep) {
      _completionGate.reset();
      await _seekPlayer(Duration.zero);
      if (!_togetherCurrent(togetherGuard, togetherRevision)) return;
      await _applyPlaybackOrder();
      if (!_togetherCurrent(togetherGuard, togetherRevision)) return;
    }
    _consecutiveLoadFailures = 0;
    if (_resolutionError != null || mediaItem.value?.id != _loadedTrackId) {
      final resumePosition = _deferredPosition;
      final applied = await _loadQueue(
        _tracks,
        initialPosition: resumePosition ?? Duration.zero,
        // If a resumed track needs a new login or network, keep that track and
        // its checkpoint so the user can retry it after recovering access.
        allowFailureRecovery: togetherGuard == null && resumePosition == null,
      );
      if (!applied || !_togetherCurrent(togetherGuard, togetherRevision)) {
        return;
      }
    }
    await _startPlayer();
    if (_continueAfterExplicitQueue) unawaited(_ensureRadioFallbackTracks());
  }

  Future<void> _startPlayer() async {
    _awaitingRestoredPlayback = false;
    final decoder = _player;
    final expectedTrackId = mediaItem.value?.id;
    final expectedLoadEpoch = _queueLoadEpoch;
    final expectedIntentEpoch = _transportIntentEpoch;

    void failed(Object error, StackTrace stackTrace) {
      if (expectedIntentEpoch != _transportIntentEpoch) return;
      unawaited(
        _handlePlaybackFailure(
          error,
          stackTrace: stackTrace,
          origin: 'play-command',
          expectedTrackId: expectedTrackId,
          expectedLoadEpoch: expectedLoadEpoch,
        ),
      );
    }

    try {
      if (isWindowsDesktop && !decoder.playing) {
        // A promoted or reopened Windows deck must have its audible gain
        // before MediaPlayer starts the playback clock.
        await decoder.setVolume(_activePlaybackGain);
        if (!identical(decoder, _player) ||
            expectedLoadEpoch != _queueLoadEpoch ||
            expectedIntentEpoch != _transportIntentEpoch) {
          return;
        }
      }
      _trace('command-play id=$expectedTrackId');
      _completionGate.onPlay(decoder.position);
      _armPlaybackStartGuard();
      // just_audio completes play() when the song ends, pauses, or stops.
      // Return after dispatch so Next and Previous can still acquire the lock.
      unawaited(decoder.play().onError(failed));
    } on Object catch (error, stackTrace) {
      failed(error, stackTrace);
    }
  }

  @override
  Future<void> pause({bool Function()? togetherGuard}) async {
    if (togetherGuard?.call() == false) return;
    _markUserCommand('pause', together: togetherGuard != null);
    final togetherRevision = transportRevision;
    await _ready;
    if (!_togetherCurrent(togetherGuard, togetherRevision)) return;
    _cancelPlaybackStartGuard();
    if (togetherGuard != null) {
      // A received pause is already a settled peer intent. Apply it directly
      // rather than keeping the room's command queue behind a UI-style fade.
      await _pauseFadeController.cancel();
      await _cancelTransition();
      if (!_togetherCurrent(togetherGuard, togetherRevision)) return;
      await _player.pause();
      return;
    }
    if (!_player.playing || _player.processingState != ProcessingState.ready) {
      await _pauseFadeController.cancel();
      await _cancelTransition();
      _trace(
        'command-pause-immediate id=${mediaItem.value?.id} '
        'processing=${_player.processingState.name}',
      );
      await _player.pause();
      return;
    }
    _trace(
      'command-pause-fade id=${mediaItem.value?.id} '
      'durationMs=${_pauseFadeController.duration.inMilliseconds}',
    );
    await _pauseFadeController.fadeOutAndPause(
      !kIsWeb && Platform.isWindows ? _interruptionGain : _player.volume,
    );
  }

  @override
  Future<void> stop() async {
    sleepTimer.cancel();
    _markUserCommand('stop');
    await _ready;
    _cancelPlaybackStartGuard();
    await _pauseFadeController.cancel();
    await _cancelTransition();
    _resetConsumptionConfirmation();
    _trace('command-stop id=${mediaItem.value?.id}');
    await _player.stop();
    await super.stop();
    _publishLoadedPlayback(playbackState.value);
  }

  @override
  Future<void> seek(Duration position, {bool Function()? togetherGuard}) async {
    if (togetherGuard?.call() == false) return;
    // Capture the requested room position before the native seek completes.
    if (togetherGuard == null) {
      final roomSeek = _togetherSeek?.call(position);
      if (roomSeek != null) return roomSeek;
    }
    _markUserCommand('seek', together: togetherGuard != null);
    final togetherRevision = transportRevision;
    final trackId = mediaItem.value?.id;
    final seekRevision = ++_userSeekRevision;
    final queueEpoch = _queueLoadEpoch;
    // Pausing affects sound, not the last chosen position. Only a newer seek,
    // another queue/decoder, or an invalid together command retires this seek.
    bool current() =>
        seekRevision == _userSeekRevision &&
        queueEpoch == _queueLoadEpoch &&
        mediaItem.value?.id == trackId &&
        _togetherCurrent(togetherGuard, togetherRevision);
    if (_deferredPosition != null && _pendingQueueEpoch == null) {
      // Publish synchronously so an immediate Play already sees this target.
      // Deferred startup has no decoder or fade to wait for.
      _deferredRestore = (id: mediaItem.value!.id, position: position);
      _deferredPositions.add(position);
      _broadcastState(_player.playbackEvent);
      _seekingController.add(false);
      return;
    }
    final command = _userSeekTail.then((_) async {
      await _ready;
      if (!current()) return;
      await _pauseFadeController.cancel();
      await _cancelTransition();
      if (!current()) return;
      if (_deferredPosition != null && _pendingQueueEpoch == null) {
        // A selection before Play updates and persists only the resume point;
        // it must not resolve a URL, start the decoder, or make sound.
        _deferredRestore = (id: mediaItem.value!.id, position: position);
        _deferredPositions.add(position);
        _broadcastState(_player.playbackEvent);
        _seekingController.add(false);
        return;
      }
      _completionGate.onSeek(from: _player.position, to: position);
      await _seekPlayer(position);
      if (current()) {
        // just_audio's periodic stream may not tick while paused. Publish the
        // confirmed position now to hand the UI back without a stale frame.
        _positions.add(currentPosition);
        _broadcastState(_player.playbackEvent);
      }
    });
    _userSeekTail = command.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    await command;
  }

  Future<void> _seekPlayer(Duration position) async {
    _seeksInFlight++;
    _isSeeking = true;
    _seekingController.add(true);
    try {
      await _player.seek(position);
    } finally {
      _seeksInFlight--;
      _isSeeking = _seeksInFlight > 0;
      _seekingController.add(_isSeeking);
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (_restoringPlaybackOwner) return;
    if (index == 0) {
      final seek = _togetherSeek?.call(Duration.zero);
      if (seek != null) {
        await seek;
        return;
      }
    }
    _markUserCommand('skipToQueueItem');
    await _ready;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    if (index < 0 || index >= _tracks.length) return;
    if (index == 0) {
      await _seekPlayer(Duration.zero);
      return;
    }
    await playSingleTrack(_tracks[index]);
  }

  @override
  Future<void> skipToNext() => _skip(forward: true);

  @override
  Future<void> skipToPrevious() => _skip(forward: false);

  /// Metadata for a visual swipe preview. The actual transport command still
  /// resolves permissions, room ownership and sources through [_skip].
  Track? previewSkipTarget({required bool forward}) {
    if (_restoringPlaybackOwner || _togetherAdvance != null) return null;
    if (forward) return _nextCandidate(predictableOnly: true);
    final previous = _historyPrevious;
    if (previous != null) return previous;
    if (_continueAfterExplicitQueue || _preserveServerOrder) return null;
    if (_explicitPlaybackContext) {
      return _orderedPrevious(trackForId(mediaItem.value?.id ?? ''));
    }
    return _nextCandidate(predictableOnly: true);
  }

  Track? get _historyPrevious {
    if (_playbackHistory.length < 2 ||
        (_explicitPlaybackContext && !_continueAfterExplicitQueue)) {
      return null;
    }
    final previous = _playbackHistory[_playbackHistory.length - 2];
    return _acceptsQueueTrack(previous) ? previous : null;
  }

  Track? _orderedPrevious(Track? current) {
    final tracks = _playbackContextTracks
        .where(_acceptsQueueTrack)
        .toList(growable: false);
    final index = tracks.indexWhere((track) => track.id == current?.id);
    return tracks.length > 1 && index >= 0
        ? tracks[(index - 1) % tracks.length]
        : null;
  }

  Future<void> _skip({required bool forward}) async {
    if (_restoringPlaybackOwner) return;
    _markUserCommand(forward ? 'skipNext' : 'skipPrevious');
    _interruptAdvance();
    final intent = _transportIntentEpoch;
    await _ready;
    _consecutiveLoadFailures = 0;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    if (intent != _transportIntentEpoch) return;
    if (!_continueAfterExplicitQueue) {
      await _advancePlayback(forward: forward);
      return;
    }
    final completion = Completer<void>();
    // Keep the user's command alive while recommendation discovery runs. Its
    // eventual failure must reach the same visible control that initiated it.
    unawaited(_advancePlayback(forward: forward, completion: completion));
    await completion.future;
  }

  /// Serializes next/previous/auto-advance decisions into one transition.
  ///
  /// Network radio discovery is deferred outside this lock so a slow refill
  /// cannot discard later next/previous commands from the listener.
  Future<void> _advancePlayback({
    required bool forward,
    bool automatic = false,
    bool bypassSingleRepeat = false,
    Completer<void>? completion,
  }) async {
    if (_restoringPlaybackOwner) {
      if (completion?.isCompleted == false) completion!.complete();
      return;
    }
    final together = _togetherAdvance;
    if (together != null && await together(forward, automatic)) {
      if (completion != null && !completion.isCompleted) completion.complete();
      return;
    }
    final request = _PendingAdvanceRequest(
      forward: forward,
      automatic: automatic,
      bypassSingleRepeat: bypassSingleRepeat,
      completion: completion,
    );
    if (_completionInFlight) {
      _deferAdvance(request);
      return;
    }
    _completionInFlight = true;
    final advanceEpoch = ++_advanceEpoch;
    bool ownsAdvance() => advanceEpoch == _advanceEpoch;
    // Completion belongs to a playing recording. Manual room navigation
    // inherits the confirmed play or pause intent instead of engine readiness.
    final autoplay = automatic
        ? !_awaitingRestoredPlayback
        : _keepPlayingOnRoomSelection();
    var advanced = false;
    var deferred = false;
    try {
      if (automatic && !autoplay) return;
      if (automatic &&
          _order.repeat == PlaybackRepeat.one &&
          !bypassSingleRepeat) {
        await seek(Duration.zero);
        await play();
        return;
      }

      final historyPrevious = forward ? null : _historyPrevious;
      if (historyPrevious != null) {
        // An interrupted selection can be visible before it owns a source.
        // History still belongs to the last successfully bound recording.
        final current = trackForId(_loadedTrackId ?? mediaItem.value?.id ?? '');
        await playSingleTrack(
          historyPrevious,
          autoplay: autoplay,
          fromHistory: true,
          preservePendingAdvance: true,
          returnToUpcoming: current,
        );
        // Commit the history cursor only after the recording changes. A Pause
        // during lookup leaves both the live source and its history intact.
        advanced =
            mediaItem.value?.id == historyPrevious.id &&
            _loadedTrackId == historyPrevious.id;
        if (ownsAdvance() &&
            advanced &&
            _playbackHistory.lastOrNull?.id == current?.id &&
            _playbackHistory.isNotEmpty) {
          _playbackHistory.removeLast();
        }
        return;
      }

      if (!forward && _continueAfterExplicitQueue) {
        await seek(Duration.zero);
        return;
      }

      if (!forward && _explicitPlaybackContext) {
        // Cold/restored queues may have no previous playback history. Resolve
        // Previous from their ordered list BEFORE considering forward Up Next.
        final current = trackForId(mediaItem.value?.id ?? '');
        final previous = _orderedPrevious(current);
        if (previous != null) {
          await playSingleTrack(
            previous,
            autoplay: autoplay,
            preservePendingAdvance: true,
            returnToUpcoming: current,
          );
          advanced = true;
        } else {
          await seek(Duration.zero);
        }
        return;
      }

      if (!forward && _preserveServerOrder) {
        // A newly opened FM session has no previous song yet. Restart its
        // current song; never consume the next recommendation as Previous.
        await seek(Duration.zero);
        return;
      }

      final candidates = _advanceCandidates;
      if (candidates.isNotEmpty) {
        final forcedIndex = candidates.indexWhere(
          (item) => item.id == _explicitNextId,
        );
        final preparedIndex = candidates.indexWhere(
          (item) => item.id == _transition.ready?.track.id,
        );
        final reservedIndex = candidates.indexWhere(
          (item) => item.id == _nextReservedRandom(candidates),
        );
        final targetIndex = forcedIndex >= 0
            ? forcedIndex
            : preparedIndex >= 0
            ? preparedIndex
            : reservedIndex >= 0
            ? reservedIndex
            : QueueEngine.resolveUpcomingIndex(
                length: candidates.length,
                // Shuffle is materialized in the visible queue when enabled, so
                // Next must play the first displayed candidate instead of rolling
                // another independent random index behind the user's back.
                mode: _randomUpcoming ? PlaybackMode.random : PlaybackMode.list,
                random: _random,
              );
        final target = trackForId(candidates[targetIndex].id);
        if (target != null) {
          _explicitNextId = null;
          await playSingleTrack(
            target,
            autoplay: autoplay,
            preservePendingAdvance: true,
          );
          advanced = true;
          if (_preserveServerOrder) unawaited(_ensureRadioFallbackTracks());
          return;
        }
      }

      if (_playlistCycle case final cycle? when forward) {
        if (_order.repeat != PlaybackRepeat.all) {
          if (automatic) await _player.pause();
          return;
        }
        final tracks = cycle.where(_acceptsQueueTrack).toList();
        if (tracks.isEmpty) {
          if (automatic) await _player.pause();
          return;
        }
        final epoch = _transportIntentEpoch;
        final applied = await _loadQueue(
          tracks,
          initialIndex: _order.startIndex(tracks.length),
          requiredTransportIntentEpoch: epoch,
          ownerCurrent: ownsAdvance,
          roomAutoplay: autoplay,
        );
        if (!applied || !ownsAdvance() || epoch != _transportIntentEpoch) {
          return;
        }
        if (_order.shuffle) _shuffleInstalledUpcoming();
        await _applyPlaybackOrder();
        if (!ownsAdvance() || epoch != _transportIntentEpoch) return;
        advanced = true;
        if (autoplay) await _startPlayer();
        return;
      }

      if (forward &&
          _order.repeat == PlaybackRepeat.off &&
          _explicitPlaybackContext &&
          !_continueAfterExplicitQueue) {
        if (automatic) await _player.pause();
        return;
      }

      final fallback = _fallbackTrack(
        avoidRecent: automatic || _order.shuffle,
        forward: forward,
      );
      if (fallback != null) {
        _rememberAutoplaySelection(fallback);
        await playSingleTrack(
          fallback,
          autoplay: autoplay,
          preservePendingAdvance: true,
        );
        advanced = true;
        unawaited(_ensureRadioFallbackTracks());
        return;
      }

      if (_canDiscoverRadioFallback) {
        // Never hold the shared advance lock while online discovery runs. A
        // cold-restored session may contain only the current track, and the
        // discovery round can take several seconds. Holding the lock here
        // used to drop previous/next taps and the natural-completion request.
        _deferAdvance(request);
        deferred = true;
        if (_player.processingState == ProcessingState.completed) {
          await _player.pause();
        }
        unawaited(_ensureRadioFallbackTracks());
      } else {
        _trace(
          'advance-unavailable direction=${forward ? 'next' : 'previous'} '
          'mode=${_mode.name} upcoming=${_upcomingMediaItems.length} '
          'fallback=${_fallbackPool.length} misses=$_consecutiveRadioRefillMisses',
        );
      }
    } catch (error, stack) {
      if (!ownsAdvance()) return;
      if (completion != null && !completion.isCompleted) {
        completion.completeError(error, stack);
      } else if (automatic) {
        // Completion and recovery run without a UI awaiting their Future.
        // A failed network lookup here used to rethrow into the root isolate.
        // Manual commands still propagate errors to their initiating control.
        developer.log(
          'automatic-advance-failed',
          name: 'MestingAudio',
          error: error,
          stackTrace: stack,
        );
        _publishPlaybackState(
          playbackState.value.copyWith(
            processingState: AudioProcessingState.error,
            playing: false,
            errorMessage: error is PlaybackContinuationException
                ? error.message
                : '下一首音源解析失败，请重新选择歌曲',
          ),
        );
      } else if (!_continueAfterExplicitQueue) {
        rethrow;
      } else {
        _trace('advance-failed error=$error');
      }
    } finally {
      if (ownsAdvance()) _completionInFlight = false;
      if (!deferred && completion != null && !completion.isCompleted) {
        completion.complete();
      }
      // A failed/aborted source must not strand a newer deliberate tap.
      if (ownsAdvance() && (advanced || _pendingAdvanceRequest != null)) {
        _resumePendingAdvance();
      }
    }
  }

  void _deferAdvance(_PendingAdvanceRequest request) {
    final pending = _pendingAdvanceRequest;
    // A deliberate previous/next tap takes precedence over an automatic
    // completion that happened while another source was being loaded.
    if (!request.automatic || pending == null) {
      if (pending?.completion != request.completion &&
          pending?.completion?.isCompleted == false) {
        pending!.completion!.complete();
      }
      _pendingAdvanceRequest = request;
    }
  }

  void _resumePendingAdvance() {
    if (_completionInFlight) return;
    final pending = _pendingAdvanceRequest;
    if (pending == null) return;
    // A pending Next waiting for the network is not runnable yet. Resuming it
    // synchronously here caused a recursive defer/resume loop on empty queues.
    if (pending.forward &&
        _upcomingMediaItems.isEmpty &&
        _fallbackTrack(avoidRecent: pending.automatic, forward: true) == null) {
      return;
    }
    _pendingAdvanceRequest = null;
    unawaited(
      _advancePlayback(
        forward: pending.forward,
        automatic: pending.automatic,
        bypassSingleRepeat: pending.bypassSingleRepeat,
        completion: pending.completion,
      ),
    );
  }

  void _cancelPendingAdvance() {
    final pending = _pendingAdvanceRequest;
    _pendingAdvanceRequest = null;
    if (pending?.completion?.isCompleted == false) {
      pending!.completion!.complete();
    }
  }

  Track? _fallbackTrack({required bool avoidRecent, required bool forward}) {
    // Beta's radio loader is installed for the whole app. Ordinary search and
    // library playback still need their own ordered context when Up Next is
    // empty; a radio-only fallback previously made both skip buttons no-ops.
    if (_preserveServerOrder &&
        _explicitPlaybackContext &&
        !_continueAfterExplicitQueue) {
      final context = _playbackContextTracks
          .where(_acceptsQueueTrack)
          .toList(growable: false);
      if (context.isEmpty) return null;
      final current = context.indexWhere((t) => t.id == mediaItem.value?.id);
      if (context.length == 1) return null;
      if (_order.shuffle) {
        final candidates = context
            .where((t) => t.id != mediaItem.value?.id)
            .toList();
        return candidates.isEmpty
            ? null
            : candidates[_random.nextInt(candidates.length)];
      }
      final index = current < 0
          ? 0
          : (current + (forward ? 1 : -1)) % context.length;
      return context[index];
    }
    // An FM list loop still asks for fresh batches first. Only restart its
    // selected window once the recommendation service has no more to append.
    if (forward &&
        _orderedRecommendationContext &&
        !_explicitPlaybackContext &&
        _order.repeat == PlaybackRepeat.all &&
        _upcomingMediaItems.isEmpty &&
        _consecutiveRadioRefillMisses >= _radioRefillAttemptLimit) {
      final cycle = _playbackContextTracks.where(_acceptsQueueTrack).toList();
      if (cycle.isNotEmpty) {
        final currentIndex = cycle.indexWhere(
          (track) => track.id == mediaItem.value?.id,
        );
        if (!_order.shuffle || cycle.length == 1) {
          return cycle[(currentIndex + 1) % cycle.length];
        }
        final candidates = cycle
            .where((track) => track.id != mediaItem.value?.id)
            .toList();
        return candidates[_random.nextInt(candidates.length)];
      }
    }
    final pool = _fallbackPool;
    if (pool.isEmpty) return null;
    final currentId = mediaItem.value?.id;
    final currentTrack = currentId == null ? null : trackForId(currentId);
    final currentKey = currentTrack == null
        ? null
        : _semanticTrackKey(currentTrack);
    if (currentTrack != null) _rememberAutoplaySelection(currentTrack);
    final unplayedPool = pool
        .where(
          (track) =>
              _semanticTrackKey(track) != currentKey &&
              !_autoplaySessionTrackKeys.contains(_semanticTrackKey(track)),
        )
        .toList(growable: false);
    // Do not immediately recycle the first discovery batch. Give the online
    // loader several rotating query rounds to expand the session catalogue;
    // only fall back to an older song when those rounds found nothing new.
    if (unplayedPool.isEmpty &&
        _radioTrackLoader != null &&
        _consecutiveRadioRefillMisses < _radioRefillAttemptLimit) {
      return null;
    }
    if (_preserveServerOrder) {
      // Platform batches already carry recommendation order. Never shuffle or
      // mix in history/library tracks after the explicit queue is exhausted.
      return unplayedPool.firstOrNull;
    }
    final candidates = unplayedPool.isEmpty ? pool : unplayedPool;
    final recentIds = _playbackHistory.reversed
        .take(_recentFallbackWindow)
        .map((track) => track.id);
    final index = QueueEngine.resolveFallbackIndex(
      candidateIds: candidates.map((track) => track.id).toList(growable: false),
      recentIds: recentIds,
      currentId: currentId,
      avoidRecent: avoidRecent,
      mode: _order.shuffle ? PlaybackMode.random : PlaybackMode.list,
      forward: forward,
      // Reaching this branch means the explicit Up Next queue is empty.
      // Treat that state as Autoplay even when the visible mode is list:
      // hidden page context and a stable hot-ranking snapshot must not create
      // a deterministic sequence that always starts with the same song.
      randomize: true,
      random: _random,
    );
    return index < 0 ? null : candidates[index];
  }

  List<Track> get _fallbackPool {
    if (_preserveServerOrder) {
      return _radioFallbackTracks
          .where(_acceptsQueueTrack)
          .toList(growable: false);
    }
    final result = <Track>[];
    final seen = <String>{};
    final candidates = _order.shuffle
        ? <Track>[
            ..._radioFallbackTracks,
            ..._onlineFallbackTracks,
            ..._playbackContextTracks,
            ..._knownTracks.values,
            ..._libraryTracks,
          ]
        : <Track>[
            ..._playbackContextTracks,
            ..._onlineFallbackTracks,
            ..._radioFallbackTracks,
            ..._knownTracks.values,
            ..._libraryTracks,
          ];
    for (final track in candidates) {
      if (track.isPlayable &&
          _acceptsQueueTrack(track) &&
          seen.add(_semanticTrackKey(track))) {
        result.add(track);
      }
    }
    return result;
  }

  void _replacePlaybackContext(Iterable<Track> tracks) {
    final next = <Track>[];
    final seen = <String>{};
    for (final track in tracks) {
      if (!track.isPlayable || !seen.add(track.id)) continue;
      next.add(track);
      _knownTracks[track.id] = track;
    }
    _playbackContextTracks = List<Track>.unmodifiable(next);
    _trace('playback-context tracks=${next.length}');
  }

  void updateOnlineFallbackTracks(Iterable<Track> tracks) {
    final next = <Track>[];
    final seen = <String>{};
    for (final track in tracks) {
      if (!track.isRemote || !track.isPlayable || !seen.add(track.id)) continue;
      next.add(track);
      _knownTracks[track.id] = track;
    }
    _onlineFallbackTracks = List<Track>.unmodifiable(next);
    if (next.isNotEmpty) _resumePendingAdvance();
  }

  void configureRadioTrackLoader(
    RadioTrackLoader loader, {
    bool preserveServerOrder = false,
    void Function()? onExplicitPlayback,
    bool continueAfterExplicitQueue = false,
  }) {
    _continueAfterExplicitQueue = continueAfterExplicitQueue;
    _preserveServerOrder = preserveServerOrder;
    _onExplicitPlayback = onExplicitPlayback;
    _radioTrackLoader = loader;
    // Closures may hold the account and platform active at configuration time.
    // Retire any response issued by the loader they replaced.
    invalidateRadioRecommendations();
    unawaited(_ensureRadioFallbackTracks());
  }

  Future<void> prefetchRadioTracks({bool force = false}) =>
      _ensureRadioFallbackTracks(force: force);

  Future<void> refreshRadioRecommendations() async {
    invalidateRadioRecommendations();
    await _ensureRadioFallbackTracks(force: true);
  }

  void invalidateRadioRecommendations() {
    _radioFallbackTracks = const <Track>[];
    _consecutiveRadioRefillMisses = 0;
    _radioRecommendationGeneration += 1;
  }

  Future<void> _ensureRadioFallbackTracks({bool force = false}) async {
    // The room owner publishes this queue's recommendations to both devices.
    if (_canWarmInRoom(TrackSource.kugou)) return;
    if (_restoringPlaybackOwner || _playlistCycle != null) return;
    if (_continueAfterExplicitQueue && mediaItem.value == null) return;
    final loader = _radioTrackLoader;
    if (loader == null) return;
    final threshold = _preserveServerOrder ? 4 : _radioPrefetchThreshold;
    if (!force && _availableRadioTrackCount >= threshold) return;
    final active = _radioLoadInFlight;
    if (active != null) return active;

    final generation = _radioRecommendationGeneration;
    late final Future<void> request;
    request = () async {
      try {
        var attempts = 0;
        while (attempts < _radioRefillAttemptLimit &&
            _availableRadioTrackCount < threshold) {
          attempts += 1;
          final excluded = <String>{
            ..._autoplaySessionTrackKeys,
            for (final track in _radioFallbackTracks) _semanticTrackKey(track),
          };
          final currentId = mediaItem.value?.id;
          final currentTrack = currentId == null ? null : trackForId(currentId);
          if (currentTrack != null) {
            excluded.add(_semanticTrackKey(currentTrack));
          }
          final tracks = await loader(Set<String>.unmodifiable(excluded));
          if (generation != _radioRecommendationGeneration) {
            _trace('radio-refill-stale generation=$generation');
            break;
          }
          final added = _preserveServerOrder
              ? await _appendRecommendationBatch(tracks, generation)
              : _mergeRadioFallbackTracks(tracks);
          if (added == 0) {
            _consecutiveRadioRefillMisses += 1;
          } else {
            _consecutiveRadioRefillMisses = 0;
          }
        }
      } on Object catch (error) {
        _trace('radio-refill-failed error=$error');
      } finally {
        if (identical(_radioLoadInFlight, request)) {
          _radioLoadInFlight = null;
        }
        if (generation != _radioRecommendationGeneration &&
            (_pendingAdvanceRequest != null || _continueAfterExplicitQueue)) {
          unawaited(_ensureRadioFallbackTracks(force: true));
        }
        final pending = generation == _radioRecommendationGeneration
            ? _pendingAdvanceRequest
            : null;
        if (pending != null) {
          final fallback = _fallbackTrack(
            avoidRecent: pending.automatic || _order.shuffle,
            forward: pending.forward,
          );
          if (fallback == null && _upcomingMediaItems.isEmpty) {
            _pendingAdvanceRequest = null;
            if (pending.completion?.isCompleted == false) {
              pending.completion!.completeError(
                const PlaybackContinuationException('暂未获取到可播放的推荐歌曲，请稍后重试'),
              );
            }
            _trace(
              'radio-refill-exhausted direction='
              '${pending.forward ? 'next' : 'previous'} '
              'mode=${_mode.name} misses=$_consecutiveRadioRefillMisses',
            );
          } else {
            _resumePendingAdvance();
          }
        }
      }
    }();
    _radioLoadInFlight = request;
    return request;
  }

  /// Upstream FM/discover prefetch becomes the actual visible upcoming queue,
  /// preserving server order, rather than a hidden randomized fallback pool.
  Future<int> _appendRecommendationBatch(
    List<Track> tracks,
    int generation,
  ) async {
    if (_playlistCycle != null || _canWarmInRoom(TrackSource.kugou)) return 0;
    final ids = {
      mediaItem.value?.id,
      ..._upcomingMediaItems.map((item) => item.id),
    };
    final fresh = tracks
        .where(
          (track) =>
              track.isPlayable &&
              _acceptsQueueTrack(track) &&
              ids.add(track.id),
        )
        .toList();
    if (_orderedRecommendationContext &&
        !_explicitPlaybackContext &&
        _order.shuffle) {
      fresh.shuffle(_random);
    }
    final items = await Future.wait(fresh.map(_mediaItemFor));
    if (_playlistCycle != null ||
        _canWarmInRoom(TrackSource.kugou) ||
        generation != _radioRecommendationGeneration ||
        fresh.any((track) => !_acceptsQueueTrack(track))) {
      return 0;
    }
    for (final track in fresh) {
      _knownTracks[track.id] = track;
      _recommendedUpcomingIds.add(track.id);
    }
    _tracks = [..._tracks, ...fresh];
    queue.add([...queue.value, ...items]);
    _upcomingMediaItems = [..._upcomingMediaItems, ...items];
    _publishUpcomingQueue();
    _resumePendingAdvance();
    return fresh.length;
  }

  int get _availableRadioTrackCount => _preserveServerOrder
      ? _upcomingMediaItems.length
      : _radioFallbackTracks
            .where(
              (track) =>
                  !_autoplaySessionTrackKeys.contains(
                    _semanticTrackKey(track),
                  ) &&
                  track.id != mediaItem.value?.id,
            )
            .length;

  bool get _canDiscoverRadioFallback =>
      _radioTrackLoader != null &&
      mediaItem.value != null &&
      (_continueAfterExplicitQueue ||
          !(_preserveServerOrder && _explicitPlaybackContext));

  int _mergeRadioFallbackTracks(Iterable<Track> tracks) {
    final next = <Track>[];
    final seen = <String>{};
    final previous = <String>{
      for (final track in _radioFallbackTracks) _semanticTrackKey(track),
    };
    var added = 0;
    for (final track in <Track>[..._radioFallbackTracks, ...tracks]) {
      final key = _semanticTrackKey(track);
      if (!track.isRemote ||
          !track.isPlayable ||
          !_acceptsQueueTrack(track) ||
          _autoplaySessionTrackKeys.contains(key) ||
          !seen.add(key)) {
        continue;
      }
      next.add(track);
      if (!previous.contains(key)) added += 1;
      _knownTracks[track.id] = track;
    }
    if (next.length > _maximumRadioPoolSize) {
      next.removeRange(0, next.length - _maximumRadioPoolSize);
    }
    _radioFallbackTracks = List<Track>.unmodifiable(next);
    _trace(
      'radio-refill pool=${next.length} added=$added '
      'available=$_availableRadioTrackCount misses=$_consecutiveRadioRefillMisses',
    );
    if (next.isNotEmpty) _resumePendingAdvance();
    return added;
  }

  void _rememberAutoplaySelection(Track track) {
    final key = _semanticTrackKey(track);
    // Keep semantic keys for the full process session. This set contains only
    // short normalized title/artist strings, while the much heavier Track
    // objects remain bounded by the rolling radio pool. Evicting these keys
    // used to make a long-running Autoplay session repeat after a fixed count.
    _autoplaySessionTrackKeys.add(key);
  }

  String _semanticTrackKey(Track track) {
    if (_preserveServerOrder) return track.id;
    String normalize(String value) => value
        .toLowerCase()
        .replaceAll(RegExp(r'\([^)]*\)|（[^）]*）|\[[^]]*\]'), '')
        .replaceAll(RegExp(r'[^a-z0-9\u4e00-\u9fff]'), '');
    return '${normalize(track.title)}|${normalize(track.artist)}';
  }

  Future<void> playTrack(String id) async {
    await _ready;
    if (_restoringPlaybackOwner) return;
    final track = trackForId(id);
    if (track == null || id == mediaItem.value?.id) return;
    await playSingleTrack(track);
  }

  Future<void> playSingleTrack(
    Track track, {
    bool autoplay = true,
    bool Function()? isCurrent,
    bool fromHistory = false,
    Iterable<Track>? playbackContext,
    bool preservePendingAdvance = false,
    Track? returnToUpcoming,
    bool replaceUpcoming = false,
    bool discardRecommendations = false,
  }) async {
    if (isCurrent != null && !isCurrent()) return;
    // Publish an explicit room selection before opening a different recording.
    // Internal source recovery for the current song stays on the local player.
    if (!preservePendingAdvance &&
        track.source == TrackSource.kugou &&
        track.id != mediaItem.value?.id) {
      final selected = _togetherSelectSong?.call(track, autoplay, isCurrent);
      if (selected != null) {
        await selected;
        return;
      }
    }
    if (!preservePendingAdvance && track.source == TrackSource.netease) {
      autoplay = autoplay && _keepPlayingOnRoomSelection();
    }
    if (autoplay && !preservePendingAdvance) _awaitingRestoredPlayback = false;
    _markUserCommand('playSingleTrack');
    if (!preservePendingAdvance) _interruptAdvance();
    final transportEpoch = _transportIntentEpoch;
    if (!preservePendingAdvance) _cancelPendingAdvance();
    if (!preservePendingAdvance) _consecutiveLoadFailures = 0;
    if (_order.shuffle) _rememberAutoplaySelection(track);
    if (playbackContext != null) {
      _onExplicitPlayback?.call();
      _explicitPlaybackContext = true;
      _replacePlaybackContext(playbackContext);
    }
    _knownTracks[track.id] = track;
    await _ready;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    if (isCurrent?.call() == false) return;
    // Returning the current recording to the head makes Previous then Next
    // reversible without mutating the live queue before source resolution.
    final pending = <Track>[
      if (returnToUpcoming != null && returnToUpcoming.id != track.id)
        returnToUpcoming,
    ];
    for (final item in _upcomingMediaItems) {
      if (replaceUpcoming ||
          (discardRecommendations &&
              _recommendedUpcomingIds.contains(item.id))) {
        continue;
      }
      final candidate = trackForId(item.id);
      if (candidate != null &&
          candidate.id != track.id &&
          candidate.id != returnToUpcoming?.id) {
        pending.add(candidate);
      }
    }
    _historyNavigation = fromHistory;
    final applied = await _loadQueue(
      <Track>[track, ...pending],
      requiredTransportIntentEpoch: transportEpoch,
      ownerCurrent: isCurrent,
      allowFailureRecovery: autoplay,
      roomAutoplay: autoplay,
    );
    if (!applied) {
      _historyNavigation = false;
      return;
    }
    if (!preservePendingAdvance && playbackContext != null) {
      _playlistCycle = null;
    }
    await _applyPlaybackOrder();
    if (transportEpoch != _transportIntentEpoch || isCurrent?.call() == false) {
      return;
    }
    if (autoplay) await _startPlayer();
    if (_continueAfterExplicitQueue) unawaited(_ensureRadioFallbackTracks());
  }

  Future<bool> appendToUpcomingQueue(Track track) async {
    _markUserCommand('appendUpcoming');
    await _ready;
    if (!_acceptsQueueTrack(track)) return false;
    final intent = _transportIntentEpoch;
    final canAppend = QueueEngine.canAppendTrack(
      candidateId: track.id,
      currentId: mediaItem.value?.id,
      upcomingIds: _upcomingMediaItems.map((item) => item.id),
    );
    if (!canAppend) {
      if (_recommendedUpcomingIds.remove(track.id)) _publishUpcomingQueue();
      return false;
    }
    _recommendedUpcomingIds.remove(track.id);

    final item = await _mediaItemFor(track);
    if (intent != _transportIntentEpoch || !_acceptsQueueTrack(track)) {
      return false;
    }
    _knownTracks[track.id] = track;
    // Consumption de-duplicates the current queue into a fixed-length list.
    // Rebuild here instead of mutating it so adding from any UI remains valid
    // after the current track has played for more than one second.
    _tracks = <Track>[..._tracks, track];
    queue.add(<MediaItem>[...queue.value, item]);
    _upcomingMediaItems = <MediaItem>[..._upcomingMediaItems, item];
    _publishUpcomingQueue();
    _broadcastState(_player.playbackEvent);
    _trace(
      'append-upcoming id=${track.id} upcoming=${_upcomingMediaItems.length} '
      'sourceCount=${_player.sequence.length}',
    );
    _resumePendingAdvance();
    return true;
  }

  /// Queue next without replacing the playing recording, transport, progress
  /// or the remaining manual queue. Rebase by identity after asynchronous
  /// artwork resolution: playback may have advanced while appending.
  Future<bool> playNextInQueue(Track track) async {
    await appendToUpcomingQueue(track);
    final index = _upcomingMediaItems.indexWhere((item) => item.id == track.id);
    if (index < 0 || mediaItem.value?.id == track.id) return false;
    await reorderUpcoming(index, 0);
    _explicitNextId = track.id;
    return true;
  }

  Future<bool> removeFromUpcomingQueue(String id) async {
    _markUserCommand('removeUpcoming');
    await _ready;
    final pendingIndex = _upcomingMediaItems.indexWhere(
      (item) => item.id == id,
    );
    if (pendingIndex < 0 || id == mediaItem.value?.id) return false;

    _tracks = _tracks.where((track) => track.id != id).toList();
    queue.add(queue.value.where((item) => item.id != id).toList());
    _upcomingMediaItems = _upcomingMediaItems
        .where((item) => item.id != id)
        .toList(growable: false);
    if (_explicitNextId == id) _explicitNextId = null;
    _publishUpcomingQueue();
    _broadcastState(_player.playbackEvent);
    _trace(
      'remove-upcoming id=$id upcoming=${_upcomingMediaItems.length} '
      'sourceCount=${_player.sequence.length}',
    );
    return true;
  }

  /// Applies a remote "一起听" snapshot without marking it as a local user
  /// command. The current track must be the first item in [tracks].
  Future<void> applySynchronizedPlayback({
    required List<Track> tracks,
    required Duration position,
    required bool playing,
  }) async {
    if (tracks.isEmpty) return;
    _pendingAdvanceRequest = null;
    _replacePlaybackContext(tracks);
    await _ready;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    final current = tracks.first;
    final safePosition = Duration(
      milliseconds: position.inMilliseconds.clamp(
        0,
        current.duration.inMilliseconds,
      ),
    );
    final applied = await _loadQueue(
      List<Track>.unmodifiable(tracks),
      initialPosition: safePosition,
    );
    if (!applied) return;
    _playlistCycle = null;
    await _applyPlaybackOrder();
    if (playing) {
      await _startPlayer();
    } else {
      await _player.pause();
    }
    _trace(
      'together-snapshot id=${current.id} positionMs='
      '${safePosition.inMilliseconds} playing=$playing '
      'queue=${tracks.length}',
    );
  }

  Future<void> togglePlayPause() async {
    await _ready;
    if (_pauseFadeController.isFading) {
      _markUserCommand('cancelPauseFade');
      await _pauseFadeController.cancel();
      await _cancelTransition();
      return;
    }
    if (_player.playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> cyclePlaybackMode() => setPlaybackMode(_mode.next);

  Future<void> replaceQueue(
    List<Track> tracks, {
    int initialIndex = 0,
    Duration initialPosition = Duration.zero,
    bool autoplay = true,
    bool recommendationContext = false,
    bool resetSingleRepeat = false,
    PlaybackOrder? playbackOrder,
    bool Function()? togetherGuard,
    bool Function()? ownerCurrent,
    bool roomUpdate = false,
  }) async {
    if (togetherGuard?.call() == false || ownerCurrent?.call() == false) return;
    // Page-scoped selections and synchronized loads can both have a guard.
    // Only a load received from the room may bypass the shared queue write.
    final publishRoomQueue = _togetherReplaceQueue;
    if (!roomUpdate && publishRoomQueue != null && tracks.isNotEmpty) {
      final index = initialIndex.clamp(0, tracks.length - 1);
      if (tracks[index].source == TrackSource.kugou) {
        final pending = publishRoomQueue((
          tracks: List.unmodifiable(tracks),
          initialIndex: index,
          position: initialPosition,
          playing: autoplay,
          current: () =>
              togetherGuard?.call() != false && ownerCurrent?.call() != false,
        ));
        if (pending != null) {
          await pending;
          return;
        }
      }
    }
    if (togetherGuard == null &&
        tracks.isNotEmpty &&
        tracks[initialIndex.clamp(0, tracks.length - 1)].source ==
            TrackSource.netease) {
      autoplay = autoplay && _keepPlayingOnRoomSelection();
    }
    if (autoplay) _awaitingRestoredPlayback = false;
    _explicitNextId = null;
    if (!recommendationContext) _onExplicitPlayback?.call();
    _recommendedUpcomingIds
      ..clear()
      ..addAll(
        recommendationContext
            ? tracks.map((track) => track.id)
            : const <String>[],
      );
    _explicitPlaybackContext = !recommendationContext;
    _markUserCommand('replaceQueue', together: togetherGuard != null);
    final togetherRevision = transportRevision;
    final transportEpoch = _transportIntentEpoch;
    bool current() =>
        ownerCurrent?.call() != false &&
        _togetherCurrent(togetherGuard, togetherRevision);
    _consecutiveLoadFailures = 0;
    if (tracks.isNotEmpty) {
      _replacePlaybackContext(tracks);
    }
    await _ready;
    if (!current()) return;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    if (!current()) return;
    final applied = await _loadQueue(
      tracks,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      requiredTransportIntentEpoch: transportEpoch,
      // Local page ownership may cancel a playlist load without turning it
      // into a synchronized room queue, where a different track cannot start.
      ownerCurrent: ownerCurrent,
      allowFailureRecovery: autoplay && togetherGuard == null,
      roomAutoplay: togetherGuard == null ? autoplay : null,
      shareRoomQueue: true,
    );
    if (!applied || transportEpoch != _transportIntentEpoch || !current()) {
      return;
    }
    _orderedRecommendationContext =
        recommendationContext && playbackOrder != null;
    _playlistCycle =
        recommendationContext || playbackOrder == null || tracks.isEmpty
        ? null
        : List<Track>.unmodifiable(tracks);
    // A successful Play All starts the collection in order if the user was
    // looping a single track. A canceled/failed read or ordinary queue load
    // must leave the user's repeat and shuffle choices alone.
    if (playbackOrder != null && tracks.isNotEmpty) {
      await setRandomUpcoming(false);
      if (transportEpoch != _transportIntentEpoch || !current()) {
        return;
      }
      _order = playbackOrder;
      _unshuffledUpcomingIds = const [];
    } else if (resetSingleRepeat &&
        tracks.isNotEmpty &&
        _order.repeat == PlaybackRepeat.one) {
      _order = const PlaybackOrder(repeat: PlaybackRepeat.all);
      _unshuffledUpcomingIds = const [];
    }
    if (_order.shuffle && !_canWarmInRoom(TrackSource.kugou)) {
      // A newly selected album keeps the tapped recording active and shuffles
      // only its new pending recordings, without losing their original order.
      _shuffleInstalledUpcoming();
    }
    await _applyPlaybackOrder();
    if (transportEpoch != _transportIntentEpoch || !current()) {
      return;
    }
    if (autoplay && tracks.isNotEmpty) await _startPlayer();
  }

  void _shuffleInstalledUpcoming() {
    _unshuffledUpcomingIds = _upcomingMediaItems
        .map((item) => item.id)
        .toList();
    _upcomingMediaItems = [..._upcomingMediaItems]..shuffle(_random);
    _publishUpcomingQueue();
  }

  /// Retire the old URL before resolving the same recording under a new room
  /// policy. Retain the queue and let any newer transport command take over.
  Future<void> reloadSynchronizedSource({
    required bool Function() current,
  }) async {
    final trackId = mediaItem.value?.id;
    final selected = _tracks.indexWhere((track) => track.id == trackId);
    if (selected < 0 || !current()) return;
    final tracks = List<Track>.of(_tracks);
    final resumeAt = currentPosition;
    final wasPlaying = playbackState.value.playing;
    _markUserCommand('reloadRoomSource', together: true);
    final revision = transportRevision;
    final intent = _transportIntentEpoch;
    bool ownsPlayback() => current() && revision == transportRevision;

    // Clear the decoder's logical owner before the async pause so a concurrent
    // Play cannot restart the previous source under the new room policy. Keep
    // the checkpoint if a song has no shared source and can only play after exit.
    _loadedTrack = null;
    _deferredRestore = (id: tracks[selected].id, position: resumeAt);
    _deferredPositions.add(resumeAt);
    await _player.pause();
    if (!ownsPlayback()) return;
    final applied = await _loadQueue(
      tracks,
      initialIndex: selected,
      initialPosition: resumeAt,
      requiredUserCommandEpoch: revision,
      requiredTransportIntentEpoch: intent,
      ownerCurrent: current,
    );
    if (applied && ownsPlayback() && wasPlaying) await _startPlayer();
  }

  /// Update the shared upcoming list while keeping the bound audio source and
  /// position. Artwork preparation can finish late, so both room identity and
  /// the user's transport revision are rechecked before publishing metadata.
  Future<void> updateSynchronizedQueue(
    List<Track> tracks, {
    required bool Function() current,
  }) async {
    if (tracks.isEmpty || !current()) return;
    final revision = transportRevision;
    final currentId = mediaItem.value?.id;
    if (tracks.first.id != currentId) return;
    await _ready;
    // Keep the active recording's resolved URL, quality and audioOrigin. Queue
    // metadata must not relabel audio already being reported as listened to.
    final effective = [
      trackForId(currentId ?? '') ?? tracks.first,
      ...tracks.skip(1),
    ];
    final items = await Future.wait(effective.map(_mediaItemFor));
    if (!current() ||
        revision != transportRevision ||
        mediaItem.value?.id != currentId) {
      return;
    }
    _tracks = effective;
    _replacePlaybackContext(effective);
    _upcomingMediaItems = items.skip(1).toList(growable: false);
    _explicitNextId = null;
    _recommendedUpcomingIds.clear();
    queue.add(items);
    _publishUpcomingQueue();
    _broadcastState(_player.playbackEvent);
  }

  /// Restores a persisted queue only if no newer user command has arrived.
  Future<bool> restoreSession({
    required List<Track> tracks,
    List<Track> history = const [],
    List<Track> previousQueue = const [],
    List<Track> playlistCycle = const [],
    required int currentIndex,
    required Duration position,
    required PlaybackMode mode,
    PlaybackOrder? order,
    bool deferSource = false,
    bool prepareDeferredSource = true,
    bool Function()? isCurrent,
  }) async {
    final restoreEpoch = _userCommandEpoch;
    bool canRestore() =>
        restoreEpoch == _userCommandEpoch && isCurrent?.call() != false;
    await _ready;
    if (tracks.isEmpty || !canRestore()) return false;
    _resetSessionTransport();
    _explicitPlaybackContext = true;
    _replacePlaybackContext(tracks);
    final applied = await _loadQueue(
      tracks,
      initialIndex: currentIndex,
      initialPosition: position,
      preload: false,
      deferSource:
          deferSource ||
          tracks[currentIndex.clamp(0, tracks.length - 1)].source ==
              TrackSource.qishui,
      requiredUserCommandEpoch: restoreEpoch,
      ownerCurrent: isCurrent,
    );
    if (applied && canRestore()) {
      _playlistCycle = playlistCycle.isEmpty
          ? null
          : List<Track>.unmodifiable(playlistCycle);
      _awaitingRestoredPlayback = deferSource;
      final current = trackForId(mediaItem.value?.id ?? '');
      _playbackHistory
        ..clear()
        ..addAll(history.where(_acceptsQueueTrack));
      if (current != null) {
        _recordPlaybackHistory(current);
        // The snapshot's visible queue starts at the current item. Restore the
        // Previous cursor separately, including in legacy snapshots with history.
        final ids = tracks.map((track) => track.id).toSet();
        final previous =
            (previousQueue.isEmpty ? history.reversed : previousQueue)
                .where(
                  (track) => _acceptsQueueTrack(track) && ids.add(track.id),
                )
                .take(PlaybackSourceCache.recentLimit)
                .toList(growable: false);
        if (previous.isNotEmpty) {
          _replacePlaybackContext([...previous.reversed, ...tracks]);
        }
      }
      _order = order ?? PlaybackOrder.fromLegacy(mode);
      await _applyPlaybackOrder();
      if (deferSource &&
          prepareDeferredSource &&
          _playbackPreferences.prepareNext &&
          current != null &&
          _deferredRestore?.id == current.id &&
          canRestore()) {
        unawaited(_warmRestoredQueue(current, _deferredRestore!.position));
      }
      _trace('restore-applied id=${mediaItem.value?.id}');
      return canRestore();
    } else {
      _trace('restore-skipped-after-user-command');
      return false;
    }
  }

  Future<void> clearSession({bool Function()? isCurrent}) async {
    if (isCurrent?.call() == false) return;
    _explicitPlaybackContext = false;
    _markUserCommand('clearSession');
    final revision = _userCommandEpoch;
    bool canClear() =>
        revision == _userCommandEpoch && isCurrent?.call() != false;
    _sourceCache.clear(_cancelTrackResolution);
    _prefixCache.retire();
    _windowsPrefix.clear();
    _resetSessionTransport();
    _replacePlaybackContext(const <Track>[]);
    await _ready;
    await _pauseFadeController.cancel();
    await _cancelTransition();
    if (!canClear()) return;
    await _player.stop();
    if (!canClear()) return;
    await _loadQueue(
      const <Track>[],
      requiredUserCommandEpoch: revision,
      ownerCurrent: isCurrent,
    );
    if (canClear()) await setPlaybackMode(PlaybackMode.sequential);
    _trace('session-cleared');
  }

  /// Retire ephemeral state before the destination queue becomes visible.
  void _resetSessionTransport() {
    _playlistCycle = null;
    _orderedRecommendationContext = false;
    _interruptAdvance();
    _explicitNextId = null;
    _reservedRandomUpcoming.clear();
    _unshuffledUpcomingIds = const [];
    _playbackHistory.clear();
    _historyNavigation = false;
    _awaitingRestoredPlayback = false;
    _recommendedUpcomingIds.clear();
    _autoplaySessionTrackKeys.clear();
    invalidateRadioRecommendations();
  }

  Track? trackForId(String id) {
    return _knownTracks[id];
  }

  Future<void> setPlaybackMode(PlaybackMode mode) async {
    final next = PlaybackOrder.fromLegacy(mode);
    // One app mode owns the visible order; retire the old hidden random picker.
    await setRandomUpcoming(false);
    _changeShuffleOrder(next.shuffle);
    _order = next;
    await _applyPlaybackOrder();
  }

  Future<void> setShuffleEnabled(bool enabled) async {
    _changeShuffleOrder(enabled);
    _order = _order.copyWith(shuffle: enabled);
    await _applyPlaybackOrder();
  }

  /// Reordering touches logical pending items only: no active source reload.
  /// Switching shuffle off restores the prior ordering of remaining songs.
  void _changeShuffleOrder(bool enabled) {
    if (enabled == _order.shuffle) return;
    final next = [..._upcomingMediaItems];
    if (enabled) {
      _unshuffledUpcomingIds = next.map((item) => item.id).toList();
      next.shuffle(_random);
      if (next.length > 1 &&
          next.asMap().entries.every(
            (entry) => entry.value.id == _unshuffledUpcomingIds[entry.key],
          )) {
        next.add(next.removeAt(0));
      }
    } else {
      final rank = {
        for (var i = 0; i < _unshuffledUpcomingIds.length; i++)
          _unshuffledUpcomingIds[i]: i,
      };
      final added = {
        for (var i = 0; i < next.length; i++) next[i].id: i + rank.length,
      };
      next.sort(
        (a, b) =>
            (rank[a.id] ?? added[a.id]!).compareTo(rank[b.id] ?? added[b.id]!),
      );
      _unshuffledUpcomingIds = const [];
    }
    _upcomingMediaItems = next;
    _publishUpcomingQueue();
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    _order = _order.copyWith(
      repeat: switch (repeatMode) {
        AudioServiceRepeatMode.none => PlaybackRepeat.off,
        AudioServiceRepeatMode.one => PlaybackRepeat.one,
        _ => PlaybackRepeat.all,
      },
    );
    await _applyPlaybackOrder();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) =>
      setShuffleEnabled(shuffleMode != AudioServiceShuffleMode.none);

  Future<void> cycleRepeat() async {
    _order = _order.copyWith(
      repeat: PlaybackRepeat
          .values[(_order.repeat.index + 1) % PlaybackRepeat.values.length],
    );
    await _applyPlaybackOrder();
  }

  /// Reapply the decoder policy when joining an existing room or leaving it.
  Future<void> syncKugouRoomPlaybackOrder() async {
    await _ready;
    await _applyPlaybackOrder();
  }

  /// Logical Up Next owns ordering. ExoPlayer shuffle stays disabled so manual
  /// queue edits, consumed tracks and persisted snapshots share one authority.
  Future<void> _applyPlaybackOrder() async {
    await _readyIfAvailable();
    await _player.setShuffleModeEnabled(false);
    await _player.setLoopMode(
      _order.repeat == PlaybackRepeat.one &&
              !_canWarmInRoom(TrackSource.kugou) &&
              sleepTimer.mode != MusicSleepMode.endOfTrack
          ? LoopMode.one
          : LoopMode.off,
    );
    if (_order.shuffle) {
      final current = trackForId(mediaItem.value?.id ?? '');
      if (current != null) _rememberAutoplaySelection(current);
      unawaited(_ensureRadioFallbackTracks());
    }
    _modeController.add(_mode);
    _orderController.add(_order);
    _broadcastState(_player.playbackEvent);
  }

  /// Reorders only pending recordings; the playing source and position remain
  /// intact. Queue listeners also persist this authoritative order.
  Future<void> reorderUpcoming(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _upcomingMediaItems.length) return;
    final next = [..._upcomingMediaItems];
    if (newIndex > oldIndex) newIndex--;
    final item = next.removeAt(oldIndex);
    next.insert(newIndex.clamp(0, next.length), item);
    _markUserCommand('reorderQueue');
    _upcomingMediaItems = next;
    _publishUpcomingQueue();
  }

  Future<void> _readyIfAvailable() async {
    // During initialisation setPlaybackMode is called from inside _ready itself.
    // At that point the player already has its sources and can be configured
    // directly; later calls await the same completed future in their caller.
  }

  void _markUserCommand(String command, {bool together = false}) {
    _resumeTiming = null;
    final selecting = const {
      'skipNext',
      'skipPrevious',
      'playSingleTrack',
      'replaceQueue',
      'skipToQueueItem',
    }.contains(command);
    if (selecting || command == 'stop' || command == 'clearSession') {
      _windowsQualityBuffers.clear();
    }
    if (selecting) {
      // The actual target is decided after this command. Keep a speculative
      // lookup until that target is known so a matching tap can join it.
      _stopWarmup(cancelLookup: false);
      if (!_sourceCache.hasSpeculativeLookup) {
        _sourceCache.cancel();
        _cancelTrackResolution?.call();
      }
    } else if (const {
      'pause',
      'stop',
      'clearSession',
      'changeQuality',
      'seek',
    }.contains(command)) {
      _stopWarmup();
      _cancelTrackResolution?.call();
    }
    // Immediate invalidation prevents a late envelope from reversing a tap.
    _transition.invalidate();
    unawaited(_cancelTransition().catchError((Object _) {}));
    // A paused decoder for exactly this saved track and checkpoint can
    // transfer to Play. Other commands continue to retire it normally.
    final keepRestored =
        command == 'play' &&
        !together &&
        _transition.ready?.resumePosition != null &&
        _transition.ready?.resumePosition == _deferredPosition;
    final keepRoomPreparation =
        _roomWarmupActive &&
        const {
          'play',
          'pause',
          'seek',
          'replaceQueue',
          'skipToQueueItem',
          'skipPrevious',
        }.contains(command);
    if (!keepRestored &&
        !keepRoomPreparation &&
        command != 'skipNext' &&
        command != 'playSingleTrack' &&
        command != 'appendUpcoming') {
      _invalidatePreparation();
    }
    if (command == 'seek') {
      unawaited(
        _player
            .configureMusicLoudness(
              key: '',
              enabled: _playbackPreferences.balance,
              durationMs: 0,
              invalidate: true,
            )
            .catchError((Object _) {}),
      );
    }
    if (command != 'pause') _sleepStoppedAtCompletion = false;
    if (const {
      'play',
      'pause',
      'stop',
      'seek',
      'skipToQueueItem',
      'replaceQueue',
      'clearSession',
      'changeQuality',
      'cancelPauseFade',
    }.contains(command)) {
      _transportIntentEpoch++;
      _pendingQueueEpoch = null;
    }
    if (command != 'skipNext' &&
        command != 'skipPrevious' &&
        command != 'playSingleTrack') {
      _cancelPendingAdvance();
    }
    _userCommandEpoch += 1;
    if (!_userCommandController.isClosed) {
      _userCommandController.add(command);
    }
    if (!together && !_togetherUserCommandController.isClosed) {
      _togetherUserCommandController.add(command);
    }
    _trace('user-command=$command epoch=$_userCommandEpoch');
  }

  void _trace(String message) {
    developer.log(message, name: 'MestingAudio');
  }
}

class _PendingAdvanceRequest {
  const _PendingAdvanceRequest({
    required this.forward,
    required this.automatic,
    required this.bypassSingleRepeat,
    this.completion,
  });

  final bool forward;
  final bool automatic;
  final bool bypassSingleRepeat;
  final Completer<void>? completion;
}

class PlaybackContinuationException implements Exception {
  const PlaybackContinuationException(this.message);
  final String message;
  @override
  String toString() => message;
}
