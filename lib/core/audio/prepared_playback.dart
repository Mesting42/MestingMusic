part of 'mesting_audio_handler.dart';

/// Private adapter between the logical queue and the isolated transition state.
/// Preparation cannot emit a media item, consume a queue row or record listening.
extension _PreparedPlayback on MestingAudioHandler {
  Future<bool> _prepareWindowsQualityHandoff(
    AudioPlayer staged,
    AudioPlayer previous,
    bool playing,
    bool Function() current,
  ) async {
    try {
      final targetSpeed = previous.speed;
      final streamedDeck = staged is _WindowsQualityPlayer && staged.isStreaming
          ? staged
          : null;
      if (staged.speed != targetSpeed) {
        await staged.setSpeed(targetSpeed).timeout(const Duration(seconds: 2));
      }
      if (staged.loopMode != previous.loopMode) {
        await staged
            .setLoopMode(previous.loopMode)
            .timeout(const Duration(seconds: 2));
      }
      if (!current()) return false;
      if (!playing) {
        return await _preparePausedWindowsQuality(
          staged,
          previous.position,
          current,
        );
      }
      final startClock = Stopwatch()..start();
      final started = await _verifyWindowsQualityOutput(staged, current);
      streamedDeck?.recordStreamTiming(
        MusicDiagnosticPhase.qualityStreamStart,
        startClock,
        started,
      );
      if (!started) return false;

      final duration = MestingAudioHandler._usableDuration(staged.duration);
      final checkpoint = previous.position;
      final resumeAt = duration != null && checkpoint > duration
          ? duration
          : checkpoint;
      // WinRT may fail to resume after a pause/seek/play cycle even though the
      // first clock check succeeded. Keep this deck running silently and
      // verify the native clock again if a live checkpoint needs a new seek.
      final activePosition = await staged.windowsPlayingPosition().timeout(
        const Duration(milliseconds: 500),
      );
      if (!current()) return false;
      if (activePosition != null &&
          (activePosition - resumeAt).abs() <
              const Duration(milliseconds: 350)) {
        return true;
      }
      if (streamedDeck != null) {
        return await _seekWindowsStream(
          streamedDeck,
          previous,
          resumeAt,
          current,
        );
      }
      await staged.seek(resumeAt).timeout(const Duration(seconds: 3));
      return await _verifyWindowsQualityOutput(
        staged,
        current,
        expectedPosition: resumeAt,
        alreadyPlaying: true,
      );
    } on Object {
      return false;
    }
  }

  Future<bool> _seekWindowsStream(
    _WindowsQualityPlayer staged,
    AudioPlayer previous,
    Duration checkpoint,
    bool Function() current,
  ) async {
    final clock = Stopwatch()..start();
    const tolerance = Duration(milliseconds: 500);
    var target = checkpoint;
    var synchronized = false;
    for (var attempt = 0; attempt < 2 && current(); attempt++) {
      await staged.seek(target).timeout(const Duration(seconds: 3));
      final progressed = await _verifyWindowsQualityOutput(
        staged,
        current,
        expectedPosition: target,
        alreadyPlaying: true,
      );
      if (!progressed || !current()) break;
      final position = await staged.windowsPlayingPosition().timeout(
        const Duration(milliseconds: 500),
      );
      if (position == null || !current()) break;
      final activePosition = previous.position;
      if ((position - activePosition).abs() < tolerance) {
        synchronized = true;
        break;
      }
      // WinRT can spend part of a second reopening a range after a seek.
      // Correct once using the measured lag while the original keeps playing.
      final lag = (activePosition - position).inMilliseconds;
      final correction = Duration(milliseconds: lag.clamp(-900, 900));
      final estimate = activePosition + correction;
      final duration = MestingAudioHandler._usableDuration(staged.duration);
      if (estimate < Duration.zero ||
          (duration != null && estimate >= duration)) {
        break;
      }
      target = estimate;
    }
    staged.recordStreamTiming(
      MusicDiagnosticPhase.qualityStreamSeek,
      clock,
      synchronized,
    );
    return synchronized;
  }

  // A paused selection must prepare the decoder and seek without starting
  // playback. WinRT's public load reply can precede the actual media open.
  Future<bool> _preparePausedWindowsQuality(
    AudioPlayer staged,
    Duration checkpoint,
    bool Function() current,
  ) async {
    final clock = Stopwatch()..start();
    Duration? requestedSeek;
    while (current() && clock.elapsed < const Duration(seconds: 3)) {
      final nativePosition = await staged.windowsPausedPosition().timeout(
        const Duration(milliseconds: 500),
      );
      if (!current()) return false;
      if (nativePosition != null) {
        final duration = MestingAudioHandler._usableDuration(staged.duration);
        final target =
            requestedSeek ??
            (duration != null && checkpoint > duration ? duration : checkpoint);
        if ((nativePosition - target).abs() <=
            const Duration(milliseconds: 120)) {
          return true;
        }
        // Wait for the native seek to land. Dart's estimated position changes
        // before the platform has necessarily moved the decoder.
        if (requestedSeek == null) {
          requestedSeek = target;
          await staged.seek(target).timeout(const Duration(milliseconds: 500));
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
    }
    return false;
  }

  Future<bool> _verifyWindowsQualityOutput(
    AudioPlayer decoder,
    bool Function() current, {
    Duration? expectedPosition,
    bool alreadyPlaying = false,
  }) async {
    // Keep the active deck playing during a short, muted clock check. A
    // stalled master can retry through a seekable file without waiting 30 s.
    const timeout = Duration(seconds: 4);
    const requiredProgress = Duration(milliseconds: 60);
    var failed = false;
    final failure = decoder.errorStream.listen((_) => failed = true);
    try {
      final duration = decoder.duration;
      if (expectedPosition == null &&
          duration != null &&
          duration - decoder.position < const Duration(seconds: 1)) {
        await decoder.seek(Duration.zero).timeout(timeout);
      }
      if (!current()) return false;
      // just_audio interpolates its public clock. Sample the native playback
      // session twice while this decoder is still muted and owns no queue.
      if (!alreadyPlaying) {
        unawaited(
          decoder.play().catchError((Object _) {
            failed = true;
          }),
        );
      }
      final clock = Stopwatch()..start();
      Duration? first;
      while (current() && !failed && clock.elapsed < timeout) {
        if (decoder.processingState == ProcessingState.completed) return false;
        final position = await decoder.windowsPlayingPosition().timeout(
          const Duration(milliseconds: 500),
        );
        if (position != null &&
            (expectedPosition == null ||
                position >=
                    expectedPosition - const Duration(milliseconds: 250))) {
          first ??= position;
          if (position - first >= requiredProgress) return true;
        }
        await Future<void>.delayed(const Duration(milliseconds: 80));
      }
      return false;
    } on Object {
      return false;
    } finally {
      await failure.cancel();
    }
  }

  void _setPlaybackPreferences(PlaybackPreferences value) {
    if (_playbackPreferences.toJson().toString() == value.toJson().toString()) {
      return;
    }
    _playbackPreferences = value;
    // A setting change can drop speculative work while a song selection
    // still owns the foreground resolver and its network request.
    _stopWarmup(
      cancelLookup:
          _pendingQueueEpoch == null && _sourceCache.hasSpeculativeLookup,
    );
    _invalidatePreparation();
    unawaited(_cancelTransition().catchError((Object _) {}));
    final current = trackForId(_loadedTrackId ?? '');
    if (current != null) unawaited(_configureLoudness(_player, current));
  }

  void _setSynchronizedPlayback(bool Function() active) =>
      _synchronizedPlayback = active;
  bool get _queueWarmupBlocked =>
      (_synchronizedPlayback?.call() ?? false) ||
      sleepTimer.mode != MusicSleepMode.off;

  bool get _transitionBlocked =>
      _queueWarmupBlocked || _order.repeat == PlaybackRepeat.one;

  String _loudnessKey(Track t) =>
      '${t.source.name}:${t.id}:${t.playbackQuality}:${t.audioBitrate}:${t.duration.inMilliseconds}';
  Future<void> _configureLoudness(AudioPlayer player, Track track) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await player.configureMusicLoudness(
        key: _loudnessKey(track),
        enabled: _playbackPreferences.balance,
        durationMs: track.duration.inMilliseconds,
      );
    } catch (_) {
      /* An unsupported effect must never interrupt ordinary audio. */
    }
  }

  Track? _nextCandidate({
    bool predictableOnly = false,
    bool manualWarmup = false,
  }) {
    if (manualWarmup ? _queueWarmupBlocked : _transitionBlocked) return null;
    final candidates = _advanceCandidates;
    if (candidates.isEmpty) return null;
    final forced = candidates.where((t) => t.id == _explicitNextId).firstOrNull;
    final reservedId = _nextReservedRandom(candidates);
    final prepared = candidates
        .where((t) => t.id == _transition.ready?.track.id)
        .firstOrNull;
    final reserved = candidates.where((t) => t.id == reservedId).firstOrNull;
    final known = forced ?? prepared ?? reserved;
    // A visual preview does not consume a random pick or reserve a source.
    if (known == null && _randomUpcoming && predictableOnly) return null;
    final item =
        known ??
        candidates[_randomUpcoming ? _random.nextInt(candidates.length) : 0];
    return item.id == mediaItem.value?.id ? null : trackForId(item.id);
  }

  String? _nextReservedRandom(List<MediaItem> candidates) {
    if (!_randomUpcoming || _reservedRandomUpcoming.isEmpty) return null;
    final ids = candidates.map((item) => item.id).toSet();
    return _reservedRandomUpcoming.where(ids.contains).firstOrNull;
  }

  String _nextQueueKey() {
    // Queue order plus exact quality is the validity boundary for preparation.
    // Random mode reserves a bounded sequence without reordering the list UI.
    final roomNext = _togetherNextTrack;
    final upcoming = _upcomingMediaItems
        .map((item) => '${item.id}:${item.extras?['playbackQuality']}')
        .join(',');
    return '${mediaItem.value?.id}|${_order.repeat}|$_randomUpcoming|'
        '$_explicitNextId|$upcoming|room=${roomNext?.id}:'
        '${roomNext?.playbackQuality}';
  }

  bool _usesWindowsPrefix(Track track) =>
      isWindowsDesktop && WindowsPlaybackPrefix.supports(track);

  bool _usesAndroidPrefix(Track track) =>
      DistributionChannel.isBeta && AndroidPlaybackPrefix.supports(track);

  void _stopWarmup({Object? keep, bool cancelLookup = true}) {
    ++_warmupRevision;
    _warmupQueueKey = null;
    _warmupRunning = false;
    _warmupComplete = false;
    _warmupRetryAt = null;
    _prefixAttempts.clear();
    if (cancelLookup) {
      _sourceCache.cancel(keep: keep, abort: _cancelTrackResolution);
    }
    if (_warmingPrefix) {
      _warmingPrefix = false;
      if (isWindowsDesktop) {
        _windowsPrefix.cancel();
      } else {
        unawaited(_prefixCache.cancel().catchError((Object _) {}));
      }
    }
  }

  bool _hasWarmupHeadroom() {
    final current = trackForId(_loadedTrackId ?? '');
    return _player.processingState == ProcessingState.ready &&
        (current == null ||
            !_usesAndroidPrefix(current) ||
            _player.bufferedPosition - _player.position >=
                const Duration(seconds: 2));
  }

  Iterable<Track> _warmupCandidates(Track first) sync* {
    yield first;
    final items = _upcomingMediaItems;
    final ids = {first.id, mediaItem.value?.id};
    if (_randomUpcoming) {
      final byId = {for (final item in items) item.id: item};
      final remaining =
          items
              .map((item) => item.id)
              .where(
                (id) =>
                    !ids.contains(id) && !_reservedRandomUpcoming.contains(id),
              )
              .toList()
            ..shuffle(_random);
      final previous = _reservedRandomUpcoming
          .where((id) => byId.containsKey(id) && !ids.contains(id))
          .toList();
      _reservedRandomUpcoming
        ..clear()
        ..addAll(
          [
            first.id,
            ...previous,
            ...remaining,
          ].take(PlaybackSourceCache.upcomingLimit),
        );
      for (final id in _reservedRandomUpcoming.skip(1)) {
        final track = trackForId(id);
        if (track != null) yield track;
      }
      return;
    }
    for (final item in items) {
      if (!ids.add(item.id)) continue;
      final track = trackForId(item.id);
      if (track != null && _acceptsQueueTrack(track)) yield track;
    }
  }

  Iterable<Track> _previousWarmupTracks() {
    final currentId = mediaItem.value?.id;
    final List<Track> previous;
    if (_explicitPlaybackContext && !_continueAfterExplicitQueue) {
      final index = _playbackContextTracks.indexWhere(
        (track) => track.id == currentId,
      );
      previous = index > 0
          ? _playbackContextTracks.sublist(0, index)
          : const [];
    } else {
      previous = _playbackHistory;
    }
    final seen = <String?>{currentId};
    return previous.reversed
        .where((track) => _acceptsQueueTrack(track) && seen.add(track.id))
        .take(PlaybackSourceCache.recentLimit);
  }

  /// The first item keeps the existing silent decoder. The rest use bounded
  /// native byte ranges, one at a time, so they do not compete with each other.
  Future<void> _warmUpcoming(
    Track? first,
    String key,
    List<Track> candidates, {
    required bool prepareDecoder,
  }) async {
    _warmupQueueKey = key;
    _warmupRunning = true;
    _warmupComplete = false;
    final revision = _warmupRevision;
    bool current() =>
        revision == _warmupRevision &&
        !_queueWarmupBlocked &&
        key == _nextQueueKey() &&
        _player.playing &&
        _pendingQueueEpoch == null;
    try {
      if (prepareDecoder && first != null && _transition.attemptedKey != key) {
        await _prepareNext(first, key);
      }
      if (current() && _playbackPreferences.prepareNext) {
        await _fillWarmupWindow(candidates, current, _hasWarmupHeadroom);
      }
    } finally {
      if (revision == _warmupRevision) {
        _warmingPrefix = false;
        _warmupRunning = false;
      }
    }
  }

  Future<void> _warmRestoredQueue(Track checkpoint, Duration position) async {
    final revision = _warmupRevision;
    final scope = _sourceKey(checkpoint);
    final key = _nextQueueKey();
    bool current() =>
        revision == _warmupRevision &&
        _playbackPreferences.prepareNext &&
        !_queueWarmupBlocked &&
        !_player.playing &&
        _pendingQueueEpoch == null &&
        _deferredRestore?.id == checkpoint.id &&
        _deferredPosition == position &&
        scope == _sourceKey(checkpoint) &&
        key == _nextQueueKey();
    if (!current()) return;
    _warmupQueueKey = key;
    _warmupRunning = true;
    try {
      // Resolve the saved song first. Its silent decoder can be handed off
      // directly to Play at the saved position.
      if (_restoreResolver != null && !checkpoint.isPreview) {
        await _prepareNext(
          checkpoint,
          'restore:${checkpoint.id}',
          resumePosition: position,
        );
      }
      if (!current()) return;
      final next = _nextCandidate(manualWarmup: true);
      await _fillWarmupWindow(
        next == null
            ? const []
            : _warmupCandidates(
                next,
              ).take(PlaybackSourceCache.upcomingLimit).toList(growable: false),
        current,
        () => true,
      );
    } finally {
      if (revision == _warmupRevision) {
        _warmingPrefix = false;
        _warmupRunning = false;
      }
    }
  }

  Future<void> _fillWarmupWindow(
    List<Track> upcoming,
    bool Function() current,
    bool Function() hasHeadroom,
  ) async {
    final previous = _previousWarmupTracks().toList(growable: false);
    final upcomingKeys = upcoming.map(_sourceKey).toSet();
    _sourceCache.retainWindow(upcomingKeys, previous.map(_sourceKey).toSet());
    var complete = true;
    // Upcoming is visited nearest-first, then Previous in navigation order.
    // Keep at most one lookup or byte-range request in flight.
    for (final (tracks, behind) in [(upcoming, false), (previous, true)]) {
      for (final candidate in tracks) {
        if (!current()) return;
        if (!hasHeadroom()) {
          _warmupRetryAt = DateTime.now().add(const Duration(seconds: 2));
          return;
        }
        final scope = _sourceKey(candidate);
        if ((behind && upcomingKeys.contains(scope)) ||
            _sourceCache.hasWarmPrefix(scope)) {
          continue;
        }
        try {
          final resolved = await _resolveForPlayback(
            candidate,
            speculative: true,
            previous: behind,
            warmupCurrent: current,
          ).timeout(const Duration(seconds: 15));
          if (!current() || scope != _sourceKey(candidate)) return;
          final track = resolved.track;
          if (!track.isPlayable || track.isPreview) {
            complete = false;
            continue;
          }
          if (!hasHeadroom()) {
            _warmupRetryAt = DateTime.now().add(const Duration(seconds: 2));
            return;
          }
          if (_usesWindowsPrefix(track) ||
              _usesAndroidPrefix(track) ||
              _prefixWarmer != null) {
            final uri = Uri.tryParse(track.audioAsset);
            if (track.isRemote &&
                uri != null &&
                await _cachedPlaybackFile(track, uri) != null) {
              if (current()) _sourceCache.markWarmPrefix(scope, track);
              continue;
            }
            if (!current() || !hasHeadroom()) return;
            _warmingPrefix = true;
            if (_prefixWarmer == null && _usesWindowsPrefix(track)) {
              await _windowsPrefix.warm(scope, track);
            } else {
              await (_prefixWarmer?.call(track) ?? _prefixCache.warm(track));
            }
            if (current()) _sourceCache.markWarmPrefix(scope, track);
          } else if (current() && _sourceCache.hasUsable(scope)) {
            // A local file or an audio source without support for byte ranges
            // can still reuse the validated recording or resolved address.
            _sourceCache.markWarmPrefix(scope, track);
          }
        } catch (_) {
          if (current()) _sourceCache.cancel(abort: _cancelTrackResolution);
          complete = false;
        } finally {
          if (current()) _warmingPrefix = false;
        }
      }
    }
    if (current()) {
      _warmupComplete = complete;
      _warmupRetryAt = DateTime.now().add(
        complete ? PlaybackSourceCache.lifetime : const Duration(seconds: 20),
      );
    }
  }

  void _invalidatePreparation() {
    _transition.invalidate();
    if (_transition.crossing) {
      unawaited(_cancelTransition().catchError((Object _) {}));
    }
    unawaited(_transition.clearPreparation().catchError((Object _) {}));
  }

  Future<File?> _cachedPlaybackFile(Track track, Uri uri) async {
    try {
      final cached = _remoteCachingSources[track.id];
      if (cached?.uri == uri) {
        final file = await cached!.cacheFile;
        if (await file.exists()) return file;
      }
      final stable = await _diskStorage?.stableFile(
        _diskOwner?.call(),
        track,
        uri,
      );
      if (stable != null && await stable.exists()) return stable;
    } on Object {
      // Storage is optional. The current recording can still open online.
    }
    return null;
  }

  AudioPlayer _newPreparedPlayer() =>
      _preparedPlayerFactory?.call() ??
      AudioPlayer(
        useProxyForRequestHeaders: !kIsWeb && Platform.isWindows,
        androidAudioOutputOwner: DistributionChannel.isBeta
            ? 'mesting-prepared'
            : null,
        audioLoadConfiguration: const AudioLoadConfiguration(
          androidLoadControl: AndroidLoadControl(
            minBufferDuration: Duration(seconds: 4),
            maxBufferDuration: Duration(seconds: 8),
            bufferForPlaybackDuration: Duration(milliseconds: 500),
            bufferForPlaybackAfterRebufferDuration: Duration(seconds: 2),
            targetBufferBytes: 2 * 1024 * 1024,
          ),
        ),
      );
  Future<void> _prepareNext(
    Track candidate,
    String key, {
    Duration? resumePosition,
    Track? roomReadyTrack,
  }) async {
    _transition.attemptedKey = key;
    _transition.roomPreparation = roomReadyTrack != null;
    final epoch = _transition.epoch;
    final sourceKey = _sourceKey(candidate);
    AudioPlayer? decoder;
    final timing = Stopwatch()..start();
    bool valid() =>
        epoch == _transition.epoch &&
        (resumePosition == null
            ? key == _nextQueueKey()
            : _deferredRestore?.id == candidate.id &&
                  _deferredPosition == resumePosition) &&
        sourceKey == _sourceKey(candidate) &&
        (roomReadyTrack == null
            ? (resumePosition == null
                  ? !_transitionBlocked
                  : !_queueWarmupBlocked)
            : _canWarmInRoom(candidate.source) &&
                  sleepTimer.mode == MusicSleepMode.off);
    try {
      // Room resolution already verified and cached this same URL. Opening a
      // muted decoder leaves the ten-track resolver free to prepare the rest.
      final resolved =
          roomReadyTrack ??
          (await _resolveForPlayback(
            candidate,
            speculative: true,
            restoring: resumePosition != null,
            warmupCurrent: valid,
          ).timeout(const Duration(seconds: 30))).track;
      if (!valid() ||
          !resolved.isPlayable ||
          // These tiers open through the Windows spatial playback path.
          (roomReadyTrack != null &&
              isWindowsDesktop &&
              const {
                PlatformAudioQuality.jyMaster,
                PlatformAudioQuality.dolby,
                PlatformAudioQuality.vivid,
              }.contains(
                PlatformAudioQuality.fromCode(resolved.playbackQuality),
              )) ||
          (resumePosition != null && resolved.isPreview)) {
        return;
      }
      if (resumePosition != null) {
        _trace('restore-resolve elapsedMs=${timing.elapsedMilliseconds}');
        timing.reset();
      }
      decoder = _newPreparedPlayer();
      _transition.loading = decoder;
      await decoder.setVolume(0);
      await _configureLoudness(decoder, resolved);
      // Preparation uses a bounded native buffer, not a whole-file Dart cache
      // download. Reuse an already complete cache without changing active flags.
      final uri = Uri.tryParse(resolved.audioAsset);
      AudioSource source;
      if (resolved.isRemote && uri != null) {
        final file = await _cachedPlaybackFile(resolved, uri);
        final prefix = _directRemoteSourceIds.contains(resolved.id)
            ? null
            : _windowsPrefix.source(
                sourceKey,
                resolved,
                resolved.toMediaItem(),
              );
        source = file != null
            ? AudioSource.uri(file.uri, tag: resolved.toMediaItem())
            : prefix ??
                  (_usesAndroidPrefix(resolved) &&
                          !_directRemoteSourceIds.contains(resolved.id)
                      ? _prefixCache.source(resolved, resolved.toMediaItem())
                      : AudioSource.uri(
                          uri,
                          headers: publicAudioHeaders(resolved.audioHeaders),
                          tag: resolved.toMediaItem(),
                        ));
      } else if (uri != null &&
          (uri.scheme == 'file' || uri.scheme == 'content')) {
        source = AudioSource.uri(uri, tag: resolved.toMediaItem());
      } else {
        source = AudioSource.asset(
          resolved.audioAsset,
          tag: resolved.toMediaItem(),
        );
      }
      await decoder
          .setAudioSource(source, initialPosition: resumePosition)
          .timeout(const Duration(seconds: 12));
      if (resumePosition != null && valid()) {
        _trace(
          'restore-open-and-position elapsedMs=${timing.elapsedMilliseconds}',
        );
      }
      if (_effectConfig != null) {
        await decoder.setSodaAudioEffect(_effectConfig);
      }
      if (_kugouEffectId != null) {
        await decoder.setKugouAudioEffect(
          _kugouEffectId,
          validUntil: _kugouEffectValidUntil,
        );
      }
      if (!valid() || decoder.processingState != ProcessingState.ready) return;
      _transition.ready = PreparedTrack(
        resolved,
        decoder,
        key,
        sourceKey,
        resumePosition: resumePosition,
      );
      _transition.loading = null;
      decoder = null; // ownership is now held only by ready
    } catch (_) {
      if (roomReadyTrack == null && valid()) {
        _sourceCache.cancel(abort: _cancelTrackResolution);
      }
      /* Speculative failure is silent; normal Next owns retries. */
    } finally {
      if (decoder != null) {
        if (identical(_transition.loading, decoder)) _transition.loading = null;
        await _transition.retireDecoder(decoder);
      }
    }
  }

  void _tickPreparation(Duration position) {
    final source = _loadedTrack?.source;
    final roomWarmup = source != null && _canWarmInRoom(source);
    if (_transitionBlocked) {
      final keepRestore =
          !_queueWarmupBlocked &&
          (_transition.ready?.resumePosition != null ||
              _awaitingRestoredPlayback);
      if (!keepRestore &&
          (_transition.ready != null || _transition.loading != null) &&
          (!roomWarmup ||
              !_transition.roomPreparation ||
              sleepTimer.mode != MusicSleepMode.off)) {
        _invalidatePreparation();
      }
      if (_transition.crossing) {
        unawaited(_cancelTransition().catchError((Object _) {}));
      }
      if (roomWarmup) {
        _tickSynchronizedWarmup(source);
      } else if (!_queueWarmupBlocked && _order.repeat == PlaybackRepeat.one) {
        _tickOrdinaryWarmup(position, allowDecoder: false);
      } else if (_warmupRunning || _warmupQueueKey != null) {
        _stopWarmup();
      }
      return;
    }
    if (_transition.roomPreparation) {
      _invalidatePreparation();
      _stopWarmup(cancelLookup: _pendingQueueEpoch == null);
    }
    _tickOrdinaryWarmup(position, allowDecoder: true);
  }

  void _tickOrdinaryWarmup(Duration position, {required bool allowDecoder}) {
    if (!_player.playing ||
        _refreshingSource ||
        _pendingQueueEpoch != null ||
        _transition.crossing ||
        _isSeeking) {
      return;
    }
    final duration =
        _player.duration ?? mediaItem.value?.duration ?? Duration.zero;
    final remaining = duration - position;
    final preferences = _playbackPreferences;
    if (!preferences.prepareNext &&
        (duration < const Duration(seconds: 10) ||
            remaining <= Duration.zero)) {
      return;
    }
    if (!preferences.prepareNext && (!preferences.crossfade || !allowDecoder)) {
      return;
    }
    final threshold = preferences.prepareNext
        ? const Duration(seconds: 30)
        : Duration(seconds: preferences.seconds + 8);
    final candidate = _nextCandidate(manualWarmup: !allowDecoder);
    final key = _nextQueueKey();
    if (_transition.attemptedKey != key &&
        (_transition.ready != null || _transition.loading != null)) {
      _invalidatePreparation();
    }
    // Wait for real playback progress before filling the upcoming window.
    // Crossfade-only users retain their near-end preparation policy.
    final shouldPrepare = preferences.prepareNext
        ? position >= const Duration(seconds: 1)
        : remaining <= threshold;
    final retryAt = _warmupRetryAt;
    final windowDue =
        preferences.prepareNext &&
        (_warmupQueueKey != key ||
            retryAt == null ||
            !retryAt.isAfter(DateTime.now()));
    final openNext =
        allowDecoder && candidate != null && _transition.attemptedKey != key;
    final needsWarmup = windowDue || openNext;
    if (shouldPrepare &&
        needsWarmup &&
        !_warmupRunning &&
        _hasWarmupHeadroom()) {
      final candidates = candidate == null || !preferences.prepareNext
          ? const <Track>[]
          : _warmupCandidates(
              candidate,
            ).take(PlaybackSourceCache.upcomingLimit).toList(growable: false);
      unawaited(
        MusicPlaybackTrace.run(
          MusicPlaybackRole.prebuffer,
          () => _warmUpcoming(
            candidate,
            key,
            candidates,
            prepareDecoder: openNext,
          ),
        ),
      );
    }
    final ready = _transition.ready;
    if (allowDecoder &&
        preferences.crossfade &&
        ready != null &&
        ready.queueKey == key &&
        candidate != null &&
        ready.sourceKey == _sourceKey(candidate) &&
        DateTime.now().difference(ready.created) <
            PlaybackSourceCache.lifetime &&
        (ready.player.duration ?? Duration.zero) >
            Duration(seconds: preferences.seconds + 2) &&
        remaining <= Duration(seconds: preferences.seconds) &&
        remaining > const Duration(milliseconds: 700)) {
      unawaited(_crossfade(ready, remaining));
    }
  }

  /// Roll the next ten addresses forward and open one muted decoder.
  /// Playback and room commands still own which recording is heard.
  void _tickSynchronizedWarmup(TrackSource source) {
    if (!_player.playing ||
        _pendingQueueEpoch != null ||
        _isSeeking ||
        _refreshingSource ||
        !_hasWarmupHeadroom()) {
      return;
    }
    final key = _nextQueueKey();
    if (_warmupQueueKey == key && (_warmupRunning || _warmupComplete)) return;
    final inKugouRoom =
        source == TrackSource.kugou &&
        _togetherPreparationAnchor == mediaItem.value?.id;
    final upcoming = _upcomingMediaItems
        .map((item) => trackForId(item.id))
        .nonNulls
        .where(
          (track) => track.source == source && track.id != mediaItem.value?.id,
        );
    final next =
        (inKugouRoom ? _togetherNextTrack : null) ?? upcoming.firstOrNull;
    final ids = <String?>{mediaItem.value?.id, next?.id};
    final tracks = <Track>[
      ?next,
      // Keep room for ordinary upcoming songs even when the reserve is full.
      if (inKugouRoom)
        ..._togetherWarmTracks.where((track) => ids.add(track.id)).take(3),
      ...upcoming.where((track) => ids.add(track.id)),
    ].take(PlaybackSourceCache.upcomingLimit).toList(growable: false);
    if (tracks.isEmpty) return;

    if (_warmupQueueKey != null) _stopWarmup();
    final revision = _warmupRevision;
    _warmupQueueKey = key;
    _warmupRunning = true;
    bool current() =>
        revision == _warmupRevision &&
        _canWarmInRoom(source) &&
        key == _nextQueueKey();
    Future<void> warm() async {
      try {
        final scopes = tracks.map(_sourceKey).toSet();
        _sourceCache.retainUpcoming(scopes);
        var resolvedCount = 0;
        for (final (index, track) in tracks.indexed) {
          if (!current() || !_hasWarmupHeadroom()) return;
          final scope = _sourceKey(track);
          final prepareDecoder =
              index == 0 &&
              sleepTimer.mode == MusicSleepMode.off &&
              _transition.attemptedKey != key &&
              _transition.loading == null &&
              _transition.ready == null;
          final warmPrefix =
              index < 2 &&
              !prepareDecoder &&
              !_sourceCache.hasWarmPrefix(scope) &&
              !_prefixAttempts.contains(scope) &&
              (Platform.isAndroid || _prefixWarmer != null);
          if (!prepareDecoder && !warmPrefix && _sourceCache.hasUsable(scope)) {
            resolvedCount++;
            continue;
          }
          try {
            final result = await _resolveForPlayback(
              track,
              speculative: true,
            ).timeout(const Duration(seconds: 30));
            final resolved = result.track;
            if (!current() || scope != _sourceKey(track)) return;
            if (resolved.isPreview || !resolved.isPlayable) continue;
            resolvedCount++;
            if (prepareDecoder) {
              unawaited(_prepareNext(track, key, roomReadyTrack: resolved));
            } else if (warmPrefix &&
                (_usesAndroidPrefix(resolved) || _prefixWarmer != null)) {
              _warmingPrefix = true;
              try {
                await (_prefixWarmer?.call(resolved) ??
                    _prefixCache.warm(resolved));
                if (current()) _sourceCache.markWarmPrefix(scope, resolved);
              } finally {
                if (current()) {
                  _warmingPrefix = false;
                  _prefixAttempts.add(scope);
                }
              }
            }
          } on TimeoutException {
            if (current()) _sourceCache.cancel(abort: _cancelTrackResolution);
          } on Exception {
            // A failed speculation still leaves the foreground lookup free.
          }
        }
        if (current()) {
          _trace('room-preload total=${tracks.length} ready=$resolvedCount');
          _warmupComplete = true;
        }
      } finally {
        if (revision == _warmupRevision) _warmupRunning = false;
      }
    }

    unawaited(MusicPlaybackTrace.run(MusicPlaybackRole.prebuffer, warm));
  }

  Future<bool> _publishPrepared(
    List<Track> tracks,
    bool Function() valid,
  ) async {
    final items = tracks.map((t) => t.toMediaItem()).toList();
    if (!valid()) return false;
    _tracks = tracks;
    for (final t in tracks) {
      _knownTracks[t.id] = t;
    }
    queue.add(items);
    _upcomingMediaItems = items.skip(1).toList();
    _loadedTrack = tracks.first;
    _sourceCache.rememberPlayed(_sourceKey(tracks.first), tracks.first);
    _pendingQueueEpoch = null;
    _deferredRestore = null;
    _resolutionError = null;
    mediaItem.add(items.first);
    _completionGate.reset();
    _completionGate.onPlay(_player.position);
    _resetConsumptionConfirmation();
    _recordPlaybackHistory(tracks.first);
    _publishUpcomingQueue();
    _positions.add(_player.position);
    _durations.add(_player.duration);
    _sessions.add(_player.androidAudioSessionId);
    _handleDuration(_player.duration);
    _broadcastState(_player.playbackEvent);
    await _applyPlaybackOrder();
    if (!valid()) return false;
    _scheduleConsumptionConfirmation();
    return true;
  }

  Future<void> _crossfade(PreparedTrack ready, Duration remaining) async {
    if (_transition.crossing) return;
    _transition.crossing = true;
    _transition.ready = null;
    final epoch = _transition.epoch;
    final previous = _player;
    final incoming = ready.player;
    final completed = trackForId(_loadedTrackId ?? '');
    bool adopted = false;
    bool valid() => epoch == _transition.epoch && !_transitionBlocked;
    try {
      // Start silently and confirm actual decoded progress before touching the
      // current recording or its metadata. Failed preparation cannot cut it off.
      unawaited(incoming.play().catchError((Object _) {}));
      await incoming.positionStream
          .firstWhere((p) => p > Duration.zero)
          .timeout(const Duration(milliseconds: 650));
      if (!valid() ||
          !_player.playing ||
          incoming.processingState != ProcessingState.ready) {
        return;
      }
      final from = previous.duration == null
          ? remaining
          : previous.duration! - previous.position;
      if (from <= Duration.zero) return;
      final qualifies = _completionGate.takeCompletion();
      _stopWarmup();
      _transition.tail = previous;
      _pendingQueueEpoch = ++_queueLoadEpoch;
      _resetConsumptionConfirmation();
      _player = incoming;
      adopted = true;
      _bindPlayer(incoming);
      _transition.tailCompletion = previous.processingStateStream
          .where((s) => s == ProcessingState.completed)
          .take(1)
          .listen((_) {
            if (qualifies && completed != null && valid()) {
              _completedTrackController.add(completed);
            }
          });
      // Publish the active identity synchronously with decoder adoption. A
      // Pause/Seek during a slow native route handoff must see the incoming
      // song, never an old media item bound to a different decoder.
      final publication = _publishPrepared([
        ready.track,
        ..._upcomingMediaItems
            .where((i) => i.id != ready.track.id)
            .map((i) => trackForId(i.id))
            .whereType<Track>(),
      ], valid).catchError((Object _) => false);
      await previous.setMusicOutputOwner('mesting-tail');
      if (identical(_player, incoming)) {
        await incoming.setMusicOutputOwner('mesting-music');
      }
      await publication;
      if (!valid()) return;
      // Stopwatch time avoids stretching the fade when a platform volume call
      // is slow. Manual controls invalidate the generation before their awaits.
      final length = Duration(
        milliseconds: min(from.inMilliseconds, remaining.inMilliseconds),
      );
      final fade = () async {
        final clock = Stopwatch()..start();
        while (valid() &&
            incoming.playing &&
            incoming.processingState == ProcessingState.ready) {
          final t = (clock.elapsedMicroseconds / length.inMicroseconds).clamp(
            0.0,
            1.0,
          );
          final gains = crossfadeGains(t);
          await previous.setVolume(gains.$1 * _activePlaybackGain);
          if (!valid()) break;
          await incoming.setVolume(gains.$2 * _activePlaybackGain);
          if (t >= 1) break;
          await Future<void>.delayed(const Duration(milliseconds: 40));
        }
      }();
      _transition.fading = fade;
      await fade;
    } catch (_) {
      /* Preserve the selected active stream; release only the tail. */
    } finally {
      if (!adopted) await incoming.dispose().catchError((Object _) {});
      if (adopted && identical(_transition.tail, previous)) {
        await previous.stop().catchError((Object _) {});
        await previous.dispose().catchError((Object _) {});
        _transition.tail = null;
      }
      if (identical(_player, incoming) && epoch == _transition.epoch) {
        await incoming.setVolume(_activePlaybackGain).catchError((Object _) {});
      }
      await _transition.tailCompletion?.cancel();
      _transition.tailCompletion = null;
      _transition.fading = null;
      _transition.crossing = false;
    }
  }

  Future<void> _cancelTransition() async {
    final active = _player;
    final tail = _transition.tail;
    if (_transition.crossing) _transition.invalidate();
    // Stop immediately; wait for the last in-flight gain before restoration.
    if (tail != null) unawaited(tail.stop().catchError((Object _) {}));
    final fading = _transition.fading;
    if (fading != null) {
      try {
        await fading;
      } catch (_) {}
    }
    if (identical(active, _player) && (tail != null || fading != null)) {
      await active.setVolume(_activePlaybackGain);
    }
  }
}
