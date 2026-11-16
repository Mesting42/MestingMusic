part of 'mesting_audio_handler.dart';

/// Account policy stays with the platform. The audio handler owns the actual
/// player, queue, cancellation checks and the total recovery budget.
class PlaybackCandidatePolicy {
  const PlaybackCandidatePolicy({
    required this.refresh,
    this.next,
    this.manualLabel,
  });

  final Future<Track?> Function(Track failed, bool Function() current) refresh;
  final Future<Track?> Function(Set<String> excluded, bool Function() current)?
  next;
  final String? manualLabel;
}

extension _PlaybackCandidateRecovery on MestingAudioHandler {
  Future<({Track track, MediaItem item})?> _openPlaybackCandidates({
    required Track initial,
    required Object sourceKey,
    required PlaybackCandidatePolicy policy,
    required bool Function() isCurrent,
    required Duration position,
  }) async {
    final clock = Stopwatch()..start();
    const maximum = Duration(seconds: 36);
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

    void record(MusicNetworkOutcome outcome, int candidate) {
      MusicNetworkDiagnostics.shared.record(
        platform: 'netease',
        operation: MusicNetworkOperation.audio,
        phase: MusicDiagnosticPhase.playbackRecovery,
        outcome: outcome,
        elapsedMs: clock.elapsedMilliseconds,
        mediaCandidateAttempt: candidate,
        transport: 'nativeAudio',
      );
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
      final uri = Uri.tryParse(track.audioAsset);
      if (uri == null ||
          !{'https', 'http'}.contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        return null;
      }
      final item = await _mediaItemFor(track);
      if (!current()) return null;
      try {
        final source = await _audioSourceFor(
          track,
          item,
          direct: direct,
          skipPrefix: skipPrefix,
        );
        if (!current()) return null;
        await _configureLoudness(_player, track);
        if (!current()) return null;
        if (_refreshingSource && _pendingQueueEpoch == null) {
          _beginListeningSourceSwitch();
        }
        await _player
            .setAudioSources(
              [source],
              initialIndex: 0,
              initialPosition: position,
            )
            .timeout(budget(10));
      } on Object catch (error) {
        if (!isCurrent()) return null;
        record(classifyMusicNetworkError(error), candidate);
        if (!MestingAudioHandler._recoverableNetworkLoad(error)) {
          // A renderer or app error is not an upstream URL failure.
          throw PlaybackContinuationException(_openFailureMessage(policy));
        }
        return null;
      }
      if (!current()) return null;
      record(MusicNetworkOutcome.success, candidate);
      return (track: track, item: item);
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
          _cancelTrackResolution?.call();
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
        if (current() && !_directRemoteSourceIds.contains(failed.id)) {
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
      _sourceCache.forget(sourceKey);
      _rejectCachedSource?.call(failed);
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
        _rejectCachedSource?.call(refreshed);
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
    if (preview != null && current() && attemptedUrls.add(preview.audioAsset)) {
      final loaded = await open(preview, 4, direct: true);
      if (loaded != null) return loaded;
    }
    if (!isCurrent()) return null;
    throw PlaybackContinuationException(_openFailureMessage(policy));
  }

  String _openFailureMessage(PlaybackCandidatePolicy policy) =>
      policy.manualLabel == null
      ? '已找到同一录音的音源，但音频无法打开，请稍后重试'
      : '${policy.manualLabel}的音频无法打开，请重试或改选「自动」';
}
