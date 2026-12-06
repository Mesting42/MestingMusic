part of 'mesting_audio_handler.dart';

/// Account policy stays with the platform. The audio handler owns the actual
/// player, queue, cancellation checks and the total recovery budget.
class PlaybackCandidatePolicy {
  const PlaybackCandidatePolicy({
    required this.refresh,
    this.next,
    this.manualLabel,
    this.verifiedQuality = false,
    this.allowRecoveredPreview = true,
  });

  final Future<Track?> Function(Track failed, bool Function() current) refresh;
  final Future<Track?> Function(Set<String> excluded, bool Function() current)?
  next;
  final String? manualLabel;

  /// A tier choice may only retry the same provider, recording and quality.
  final bool verifiedQuality;
  // In a room an open failure is inconclusive, so it cannot unlock a trial.
  final bool allowRecoveredPreview;
}

extension _PlaybackCandidateRecovery on MestingAudioHandler {
  Future<({Track track, MediaItem item})?> _openPlaybackCandidates({
    required Track initial,
    required Object sourceKey,
    required PlaybackCandidatePolicy policy,
    required bool Function() isCurrent,
    required Duration position,
    Duration Function()? latestPosition,
    Duration streamLead = Duration.zero,
    bool seekAfterOpen = false,
    AudioPlayer? stagingPlayer,
    Future<bool> Function(bool Function() current)? verifyOutput,
  }) async {
    final decoder = stagingPlayer ?? _player;
    final clock = Stopwatch()..start();
    final windowsQualityPlayer = stagingPlayer is _WindowsQualityPlayer
        ? stagingPlayer
        : null;
    final maximum = Duration(seconds: windowsQualityPlayer == null ? 36 : 52);
    final excluded = <String>{};
    final attemptedUrls = <String>{};
    Track? officialPreview;
    bool current() => isCurrent() && clock.elapsed < maximum;
    Duration budget(int seconds) => Duration(
      milliseconds: min(
        seconds * 1000,
        max(1, (maximum - clock.elapsed).inMilliseconds),
      ),
    );

    void record(
      MusicNetworkOutcome outcome,
      int candidate, {
      String transport = 'nativeAudio',
    }) {
      MusicNetworkDiagnostics.shared.record(
        platform: initial.source.name,
        operation: MusicNetworkOperation.audio,
        phase: MusicDiagnosticPhase.playbackRecovery,
        outcome: outcome,
        elapsedMs: clock.elapsedMilliseconds,
        mediaCandidateAttempt: candidate,
        transport: transport,
      );
    }

    Future<void> openNative(
      Track track,
      MediaItem item,
      Uri uri, {
      required bool direct,
      required bool skipPrefix,
      required Duration loadTimeout,
      required Duration initialPosition,
    }) async {
      // A staged quality probe cannot take ownership of the active cache.
      final source = stagingPlayer != null
          ? AudioSource.uri(
              uri,
              headers: track.audioHeaders.isEmpty
                  ? null
                  : publicAudioHeaders(track.audioHeaders),
              tag: item,
            )
          : await _audioSourceFor(
              track,
              item,
              direct: direct,
              skipPrefix: skipPrefix,
            );
      if (!current()) return;
      await _configureLoudness(decoder, track);
      if (!current()) return;
      if (stagingPlayer == null &&
          _refreshingSource &&
          _pendingQueueEpoch == null) {
        _beginListeningSourceSwitch();
      }
      await decoder
          .setAudioSources(
            [source],
            initialIndex: 0,
            initialPosition: initialPosition,
          )
          .timeout(loadTimeout);
    }

    Future<({Track track, MediaItem item})?> open(
      Track track,
      int candidate, {
      bool direct = false,
      bool skipPrefix = false,
    }) async {
      if (!current() || track.id != initial.id || !track.isPlayable) {
        return null;
      }
      if (policy.verifiedQuality &&
          (track.source != initial.source ||
              track.audioOrigin != initial.audioOrigin ||
              track.playbackQuality != initial.playbackQuality ||
              track.isPreview)) {
        return null;
      }
      final uri = Uri.tryParse(track.audioAsset);
      if (uri == null ||
          !{'https', 'http'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        return null;
      }
      final item = await _mediaItemFor(track);
      if (!current()) return null;
      final quality = PlatformAudioQuality.fromCode(track.playbackQuality);
      final master =
          windowsQualityPlayer != null &&
          quality == PlatformAudioQuality.jyMaster;
      final canBufferFlac =
          windowsQualityPlayer != null &&
          (master || uri.path.toLowerCase().endsWith('.flac'));
      final spatial =
          windowsQualityPlayer != null &&
          (quality == PlatformAudioQuality.dolby ||
              quality == PlatformAudioQuality.vivid);
      final useSpatialDecoder =
          spatial && await _WindowsQualityPlayer.spatialDecoder.exists();
      if (!current()) return null;
      if (spatial &&
          !useSpatialDecoder &&
          quality == PlatformAudioQuality.vivid) {
        throw const PlaybackContinuationException(
          '此 Windows 安装缺少 Audio Vivid（AV3A）解码器',
        );
      }

      final checkpoint = latestPosition ?? () => position;
      if (windowsQualityPlayer != null &&
          await windowsQualityPlayer.openCached(
            uri,
            track,
            item,
            checkpoint,
            current,
          ) &&
          verifyOutput != null &&
          await verifyOutput(current) &&
          current()) {
        record(MusicNetworkOutcome.success, candidate, transport: 'local');
        return (track: track, item: item);
      }
      if (!current()) return null;

      windowsQualityPlayer?.rejectBuffer();

      // Keep the streamed PCM prototype available for same-device tests
      // while its cold starts and repeated switches are being validated.
      const trialStreaming = bool.fromEnvironment(
        'MESTING_WINDOWS_TRIAL_STREAMED_QUALITY',
      );
      const nativeTrial = String.fromEnvironment(
        'MESTING_WINDOWS_TRIAL_NATIVE_QUALITY',
      );
      final vivid = useSpatialDecoder && quality == PlatformAudioQuality.vivid;
      final nativePcm =
          master && nativeTrial == 'master' ||
          (master || vivid) && nativeTrial == 'both';
      if ((nativePcm || trialStreaming && (master || vivid)) &&
          verifyOutput != null) {
        // Hand off the incrementally decoded PCM only after WinRT confirms
        // that it is playing or has reached the paused checkpoint.
        final opened = await windowsQualityPlayer.openStreaming(
          uri,
          track,
          item,
          () {
            final currentPosition = checkpoint();
            if (nativePcm) return currentPosition;
            final predicted = currentPosition + streamLead;
            return predicted + const Duration(seconds: 2) < track.duration
                ? predicted
                : currentPosition;
          },
          current,
          quality: quality!,
          nativePcm: nativePcm,
          nativeOutputLead: streamLead == Duration.zero
              ? Duration.zero
              : const Duration(milliseconds: 220),
        );
        if (opened && await verifyOutput(current) && current()) {
          record(
            MusicNetworkOutcome.success,
            candidate,
            transport: windowsQualityPlayer.isNativePcm
                ? 'nativePcm'
                : 'loopback',
          );
          return (track: track, item: item);
        }
        await windowsQualityPlayer.closeStream();
        if (!current()) return null;
        if (nativePcm) {
          throw const PlaybackContinuationException(
            '所选音质未能在 Windows 开始播放，已保留原音源',
          );
        }
      }

      // Reuse network time spent on the native open. An unfinished fallback
      // stays isolated and is cancelled as soon as the native decoder wins.
      var prepareMaster = true;
      var masterPreparation = master
          ? windowsQualityPlayer.prepareBuffer(
              uri,
              track,
              () => prepareMaster && current(),
              quality: quality!,
            )
          : null;
      try {
        var transport = 'nativeAudio';
        try {
          if (useSpatialDecoder && quality != null) {
            // Software decoding sends real PCM to the same Windows renderer
            // even where Media Foundation has no E-AC-3 or AV3A decoder.
            final loaded = await windowsQualityPlayer.openBuffered(
              uri,
              track,
              item,
              checkpoint,
              current,
              quality: quality,
            );
            if (!loaded) return null;
            transport = 'local';
          } else {
            await openNative(
              track,
              item,
              uri,
              direct: direct,
              skipPrefix: skipPrefix,
              loadTimeout: budget(master ? 5 : 10),
              // WinRT can stall when a new remote deck receives a nonzero
              // offset before the stream opens. Establish the stream first
              // when returning from a different account's playback session.
              initialPosition: master || seekAfterOpen
                  ? Duration.zero
                  : position,
            );
            if (seekAfterOpen && position > Duration.zero && current()) {
              await decoder.seek(position).timeout(budget(3));
            }
          }
        } on Object catch (error) {
          if (!isCurrent()) return null;
          record(classifyMusicNetworkError(error), candidate);
          if (!canBufferFlac &&
              !MestingAudioHandler._recoverableNetworkLoad(error)) {
            // A renderer or app error is not an upstream URL failure.
            throw PlaybackContinuationException(_openFailureMessage(policy));
          }
          if (!canBufferFlac) return null;
          transport = '';
        }
        if (!current()) return null;
        if (verifyOutput != null &&
            (transport.isEmpty || !await verifyOutput(current))) {
          if (!current()) return null;
          final bool loaded;
          final preparation = masterPreparation;
          if (preparation != null) {
            final prepared = await preparation;
            masterPreparation = null; // Ownership transfers to the staged deck.
            loaded =
                prepared != null &&
                await windowsQualityPlayer!.openPrepared(
                  prepared,
                  item,
                  checkpoint,
                  current,
                );
          } else {
            loaded =
                canBufferFlac &&
                quality != null &&
                await windowsQualityPlayer.openBuffered(
                  uri,
                  track,
                  item,
                  checkpoint,
                  current,
                  quality: quality,
                );
          }
          if (!loaded || !await verifyOutput(current)) {
            if (!isCurrent()) return null;
            throw const PlaybackContinuationException(
              '所选音质未能在 Windows 开始播放，已保留原音源',
            );
          }
          transport = 'local';
        }
        if (!current()) return null;
        record(MusicNetworkOutcome.success, candidate, transport: transport);
        return (track: track, item: item);
      } finally {
        prepareMaster = false;
        final unused = masterPreparation;
        if (unused != null) {
          unawaited(
            unused.then(
              (buffer) =>
                  _WindowsQualityPlayer._removeBuffer(buffer?.directory),
            ),
          );
        }
      }
    }

    Future<Track?> lookup(
      Future<Track?> Function(bool Function() current) resolve,
      int candidate,
    ) async {
      if (!current()) return null;
      var active = true;
      try {
        return await resolve(() => active && current()).timeout(budget(12));
      } on TimeoutException {
        if (isCurrent()) {
          if (!policy.verifiedQuality) _cancelTrackResolution?.call();
          record(MusicNetworkOutcome.timeout, candidate);
        }
        return null;
      } on Object catch (error) {
        if (isCurrent()) record(classifyMusicNetworkError(error), candidate);
        return null;
      } finally {
        active = false;
      }
    }

    Track? candidate = initial;
    for (var index = 1; index <= 3 && candidate != null && current(); index++) {
      final failed = candidate;
      if (failed.id != initial.id) break;
      final adapter = failed.audioOrigin?.adapter;
      if (adapter != null && excluded.contains(adapter)) break;
      if (attemptedUrls.add(failed.audioAsset)) {
        final loaded = await open(failed, index);
        if (loaded != null) return loaded;
        // A cache-specific range failure can succeed through the direct path.
        if (stagingPlayer == null &&
            current() &&
            !_directRemoteSourceIds.contains(failed.id)) {
          if (_usesAndroidPrefix(failed)) {
            // Keep the original streaming path available when the new
            // prefix cache cannot open an otherwise valid recording.
            final legacy = await open(failed, index, skipPrefix: true);
            if (legacy != null) return legacy;
          }
          final direct = await open(failed, index, direct: true);
          if (direct != null) return direct;
        }
      }
      if (!current()) break;
      if (!policy.verifiedQuality) {
        _sourceCache.forget(sourceKey);
        _rejectCachedSource?.call(failed);
      }
      final refreshed = await lookup(
        (valid) => policy.refresh(failed, valid),
        index,
      );
      if (refreshed != null &&
          !failed.isPreview &&
          refreshed.isPreview &&
          refreshed.audioOrigin?.isNetease == true &&
          policy.next != null) {
        officialPreview = refreshed;
      }
      if (refreshed != null &&
          (failed.isPreview || !refreshed.isPreview) &&
          refreshed.audioOrigin?.adapter == adapter &&
          refreshed.audioOrigin?.recordingId ==
              failed.audioOrigin?.recordingId &&
          attemptedUrls.add(refreshed.audioAsset)) {
        final loaded = await open(refreshed, index, direct: true);
        if (loaded != null) return loaded;
        if (!current()) break;
        if (!policy.verifiedQuality) _rejectCachedSource?.call(refreshed);
      }
      for (final address in publicAudioAlternatives(
        failed.audioAlternatives,
      ).take(2)) {
        if (!current()) break;
        if (!attemptedUrls.add(address)) continue;
        final loaded = await open(
          failed.copyWith(audioAsset: address),
          index,
          direct: true,
        );
        if (loaded != null) return loaded;
      }
      final next = policy.next;
      if (adapter == null || next == null || index == 3 || !current()) break;
      excluded.add(adapter);
      candidate = await lookup(
        (valid) => next(Set.unmodifiable(excluded), valid),
        index,
      );
    }
    final preview = officialPreview;
    if (policy.allowRecoveredPreview &&
        preview != null &&
        current() &&
        attemptedUrls.add(preview.audioAsset)) {
      final loaded = await open(preview, 4, direct: true);
      if (loaded != null) return loaded;
    }
    if (!isCurrent()) return null;
    throw PlaybackContinuationException(_openFailureMessage(policy));
  }

  String _openFailureMessage(PlaybackCandidatePolicy policy) =>
      policy.verifiedQuality
      ? '所选音质的音频暂时无法打开，请重试'
      : !policy.allowRecoveredPreview
      ? '已找到同曲音源，但播放器暂时打不开，请重试或在房间内切换音源'
      : policy.manualLabel == null
      ? '已找到同一录音的音源，但音频无法打开，请稍后重试'
      : '${policy.manualLabel}的音频无法打开，请重试或改选「自动」';
}
