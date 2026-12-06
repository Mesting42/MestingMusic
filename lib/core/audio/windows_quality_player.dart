part of 'mesting_audio_handler.dart';

typedef _WindowsQualityBuffer = ({Object key, Directory directory, File file});

/// Only retired, verified playback buffers are reusable. The key includes the
/// current account and requested tier, and a fresh tier response must identify
/// the same media before the previous buffer can be opened.
class _WindowsQualityBuffers {
  static const _lifetime = Duration(minutes: 2);
  static const _limit = 2;
  final _entries = <Object, (_WindowsQualityBuffer, Timer)>{};
  final _masterRanges = <Object, _FlacRangeCache>{};
  int generation = 0;

  _FlacRangeCache masterRanges(Object key) {
    final cache = _masterRanges.remove(key) ?? _FlacRangeCache();
    _masterRanges[key] = cache;
    if (_masterRanges.length > _limit) {
      _masterRanges.remove(_masterRanges.keys.first);
    }
    return cache;
  }

  _WindowsQualityBuffer? take(Object key) {
    final entry = _entries.remove(key);
    entry?.$2.cancel();
    return entry?.$1;
  }

  void retain(_WindowsQualityBuffer buffer, int ownerGeneration) {
    if (generation != ownerGeneration) {
      unawaited(_WindowsQualityPlayer._removeBuffer(buffer.directory));
      return;
    }
    _discard(buffer.key);
    while (_entries.length >= _limit) {
      _discard(_entries.keys.first);
    }
    _entries[buffer.key] = (
      buffer,
      Timer(_lifetime, () => _discard(buffer.key)),
    );
  }

  void clear() {
    generation++;
    _masterRanges.clear();
    for (final key in _entries.keys.toList()) {
      _discard(key);
    }
  }

  void _discard(Object key) {
    final buffer = take(key);
    if (buffer != null) {
      unawaited(_WindowsQualityPlayer._removeBuffer(buffer.directory));
    }
  }
}

/// Owns temporary seekable media for Windows quality switches. The track
/// still carries the original verified recording and official playback URL.
class _WindowsQualityPlayer extends AudioPlayer {
  _WindowsQualityPlayer(this._cache, this._sourceKey)
    : _cacheGeneration = _cache.generation,
      super(useProxyForRequestHeaders: true);

  static const _inputLimit = 256 * 1024 * 1024;
  static const _pcmLimit = 1024 * 1024 * 1024;
  static const _rangePrefix = 64 * 1024;
  static const _rangeWorkers = 4;
  static const _masterName = 'recording.flac';
  static const _spatialName = 'recording.mp4';
  static const _pcmName = 'recording.wav';
  static File get spatialDecoder => File.fromUri(
    File(Platform.resolvedExecutable).uri.resolve('ffmpeg-spatial/ffmpeg.exe'),
  );
  final _WindowsQualityBuffers _cache;
  final Object _sourceKey;
  final int _cacheGeneration;
  _WindowsQualityBuffer? _buffer;
  _WindowsStreamedPcm? _streaming;
  AudioSource? _streamPlaybackSource;
  _WindowsPcmBridge? _nativePcm;
  bool _closing = false;
  bool _verifiedBuffer = false;
  bool _bufferRejected = false;

  bool get isStreaming => _streaming != null;
  bool get isNativePcm => _nativePcm != null;

  void recordStreamTiming(
    MusicDiagnosticPhase phase,
    Stopwatch clock,
    bool successful,
  ) {
    MusicNetworkDiagnostics.shared.record(
      platform: 'netease',
      operation: MusicNetworkOperation.audio,
      phase: phase,
      outcome: successful
          ? MusicNetworkOutcome.success
          : MusicNetworkOutcome.timeout,
      elapsedMs: clock.elapsedMilliseconds,
      transport: isNativePcm ? 'nativePcm' : 'loopback',
    );
  }

  Object _bufferKey(Uri uri, Track track) {
    final digest = track.audioOrigin?.mediaHash ?? '';
    return (
      _sourceKey,
      track.audioOrigin,
      track.playbackQuality,
      digest.isEmpty ? uri : digest,
    );
  }

  void allowBufferReuse() => _verifiedBuffer = _buffer != null;

  void rejectBuffer() => _bufferRejected = true;

  Future<bool> openStreaming(
    Uri uri,
    Track track,
    MediaItem item,
    Duration Function() position,
    bool Function() current, {
    required PlatformAudioQuality quality,
    bool nativePcm = false,
    Duration nativeOutputLead = Duration.zero,
  }) async {
    if (_closing || !current()) return false;
    final clock = Stopwatch()..start();
    var opened = false;
    try {
      final decoder = spatialDecoder;
      if (!await decoder.exists()) return false;
      bool active() => current() && !_closing;
      final source = quality == PlatformAudioQuality.vivid
          ? await _WindowsVividStream.open(decoder, uri, track, item, active)
          : await _WindowsFlacStream.open(
              decoder,
              uri,
              track,
              item,
              active,
              cache: nativePcm
                  ? _cache.masterRanges(_bufferKey(uri, track))
                  : null,
            );
      if (source == null) return false;
      _streaming = source;
      if (_closing || !current()) return false;
      var checkpoint = position();
      if (nativePcm) {
        final bridge = _WindowsPcmBridge(source);
        _nativePcm = bridge;
        await bridge
            .prime(position, nativeOutputLead != Duration.zero)
            .timeout(const Duration(seconds: 5));
        if (!active()) return false;
        // Once the decoder has data, use the latest playhead. The short lead
        // covers opening WinRT itself. The decoder can advance without reopening.
        checkpoint = position() + nativeOutputLead;
      }
      final playbackSource = _nativePcm?.sourceAt(checkpoint) ?? source;
      _streamPlaybackSource = playbackSource;
      await setAudioSource(
        playbackSource,
        initialPosition: checkpoint,
      ).timeout(const Duration(seconds: 5));
      opened = !_closing && current();
      return opened;
    } on Object {
      return false;
    } finally {
      recordStreamTiming(MusicDiagnosticPhase.qualityStreamOpen, clock, opened);
    }
  }

  Future<void> closeStream() async {
    final retired = _streaming;
    final bridge = _nativePcm;
    _streaming = null;
    _streamPlaybackSource = null;
    _nativePcm = null;
    if (bridge != null) {
      try {
        await cancelWindowsPcm().timeout(const Duration(milliseconds: 500));
      } on Object {
        // Disposal also releases native requests if the player is closing.
      }
      await bridge.close();
    } else {
      await retired?.close();
    }
  }

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final stream = _streamPlaybackSource;
    final duration = await super.setAudioSources(
      audioSources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      shuffleOrder: shuffleOrder,
    );
    // Playback can reuse this WinRT player for the next song. Close the old
    // relay only after the replacement load wins, including race checks.
    if (stream != null &&
        identical(_streamPlaybackSource, stream) &&
        !audioSources.contains(stream)) {
      await closeStream();
    }
    return duration;
  }

  Future<bool> openCached(
    Uri uri,
    Track track,
    MediaItem item,
    Duration Function() position,
    bool Function() current,
  ) async {
    if (_closing || !current() || _cache.generation != _cacheGeneration) {
      return false;
    }
    final buffer = _cache.take(_bufferKey(uri, track));
    if (buffer == null) return false;
    try {
      return await openPrepared(buffer, item, position, current);
    } on Object {
      return false;
    }
  }

  Future<bool> openPrepared(
    _WindowsQualityBuffer buffer,
    MediaItem item,
    Duration Function() position,
    bool Function() current,
  ) async {
    // WinRT might hold the file even after a failed load. Leave deletion to
    // the current decoder until a replacement is bound or it is disposed.
    final old = _buffer;
    _buffer = buffer;
    _bufferRejected = false;
    try {
      if (_closing || !current()) return false;
      await pause().timeout(const Duration(seconds: 2));
      if (_closing || !current()) return false;
      await setAudioSource(
        AudioSource.uri(buffer.file.uri, tag: item),
        initialPosition: position(),
      ).timeout(const Duration(seconds: 7));
      return !_closing && current();
    } finally {
      await _removeBuffer(old?.directory);
    }
  }

  Future<bool> openBuffered(
    Uri uri,
    Track track,
    MediaItem item,
    Duration Function() position,
    bool Function() current, {
    required PlatformAudioQuality quality,
  }) async {
    final buffer = await prepareBuffer(uri, track, current, quality: quality);
    return buffer != null &&
        await openPrepared(buffer, item, position, current);
  }

  /// Transfer and decode without touching the player. Master can prepare
  /// this fallback while Media Foundation tries the original stream.
  Future<_WindowsQualityBuffer?> prepareBuffer(
    Uri uri,
    Track track,
    bool Function() current, {
    required PlatformAudioQuality quality,
  }) async {
    final spatial =
        quality == PlatformAudioQuality.dolby ||
        quality == PlatformAudioQuality.vivid;
    final master = quality == PlatformAudioQuality.jyMaster;
    final vivid = quality == PlatformAudioQuality.vivid;
    var expired = false;
    bool active() => !expired && !_closing && current();
    if (!active() ||
        (!spatial && !master && !uri.path.toLowerCase().endsWith('.flac'))) {
      return null;
    }
    final decoder = spatialDecoder;
    final useDecoder = (spatial || master) && await decoder.exists();
    if (spatial && !useDecoder) return null;

    final client = HttpClient()..autoUncompress = false;
    void measure(
      MusicDiagnosticPhase phase,
      bool successful,
      Stopwatch timing,
    ) {
      MusicNetworkDiagnostics.shared.record(
        platform: track.source.name,
        operation: MusicNetworkOperation.audio,
        phase: phase,
        outcome: successful
            ? MusicNetworkOutcome.success
            : expired
            ? MusicNetworkOutcome.timeout
            : active()
            ? MusicNetworkOutcome.format
            : MusicNetworkOutcome.cancelled,
        elapsedMs: timing.elapsedMilliseconds,
        transport: 'local',
      );
    }

    Process? conversion;
    void cancel() {
      client.close(force: true);
      conversion?.kill();
    }

    final deadline = Timer(
      Duration(
        seconds: vivid
            ? 38
            : spatial
            ? 24
            : 35,
      ),
      () {
        expired = true;
        cancel();
      },
    );
    final cancellation = Timer.periodic(const Duration(milliseconds: 120), (_) {
      if (!active()) cancel();
    });
    Directory? pending;
    Future<bool> decode(
      File output, {
      File? file,
      HttpClientResponse? stream,
    }) async {
      final timing = Stopwatch()..start();
      // The bundled process receives local files or stdin. Signed URLs and
      // account headers are owned only by Dart's HTTP request.
      final child = await Process.start(decoder.path, [
        '-nostdin', '-hide_banner', '-loglevel', 'error', '-xerror', '-y',
        '-f', master ? 'flac' : 'mov',
        if (vivid) ...['-c:a', 'avs3a'],
        '-i', file?.path ?? 'pipe:0',
        '-map', '0:a:0',
        // Dolby keeps its channel bed. Audio Vivid downmixes its decoded
        // channels for Windows endpoints without an object renderer.
        if (vivid) ...['-ac', '2'],
        '-c:a', 'pcm_s24le', '-fs', '$_pcmLimit',
        '-f', 'wav', output.path,
      ]);
      conversion = child;
      final drain = Future.wait([
        child.stdout.drain<void>(),
        child.stderr.drain<void>(),
      ]);
      Future<bool> feed() async {
        if (stream == null) return true;
        final transferTime = Stopwatch()..start();
        final sent = await _feedDecoder(child, stream, active);
        measure(MusicDiagnosticPhase.audioRead, sent, transferTime);
        return sent;
      }

      final transfer = feed();
      if (!active()) child.kill();
      final exitCode = await child.exitCode;
      final sent = await transfer;
      await drain;
      conversion = null;
      final decoded =
          sent && active() && exitCode == 0 && await output.exists();
      measure(MusicDiagnosticPhase.audioDecode, decoded, timing);
      return decoded;
    }

    try {
      if (!active()) return null;
      pending = await Directory.systemTemp.createTemp('mesting-quality-');
      final input = File.fromUri(
        pending.uri.resolve(spatial ? _spatialName : _masterName),
      );
      var playable = input;
      if (useDecoder) {
        playable = File.fromUri(pending.uri.resolve(_pcmName));
        final response = await _request(client, uri, track);
        if (!_canReadWhole(response) || !active()) {
          await response.listen(null).cancel();
          return null;
        }
        // Decode as bytes arrive. A non-streamable container can retry using
        // a local input. FLAC-to-PCM retains the master's rate and depth and
        // avoids WinRT's unreliable seeks in high-rate FLAC recordings.
        if (!await decode(playable, stream: response)) {
          if (!active()) return null;
          final transferTime = Stopwatch()..start();
          final downloaded = master
              ? await _downloadMaster(client, uri, track, input, active)
              : await _download(client, uri, track, input, active);
          measure(MusicDiagnosticPhase.audioRead, downloaded, transferTime);
          if (!downloaded || !await decode(playable, file: input)) return null;
          await input.delete();
        }
        final size = await playable.length();
        if (size <= 44 || size >= _pcmLimit) return null;
      } else {
        final transferTime = Stopwatch()..start();
        final downloaded = await _downloadMaster(
          client,
          uri,
          track,
          input,
          active,
        );
        measure(MusicDiagnosticPhase.audioRead, downloaded, transferTime);
        if (!downloaded) return null;
      }
      if (!active()) return null;
      final buffer = (
        key: _bufferKey(uri, track),
        directory: pending,
        file: playable,
      );
      pending = null;
      return buffer;
    } on Object {
      return null;
    } finally {
      cancellation.cancel();
      deadline.cancel();
      cancel();
      await _removeBuffer(pending);
    }
  }

  static bool _canReadWhole(HttpClientResponse response) {
    final total = response.contentLength;
    return response.statusCode == HttpStatus.ok &&
        (total < 0 || (total >= 8 && total <= _inputLimit));
  }

  static Future<bool> _feedDecoder(
    Process child,
    HttpClientResponse response,
    bool Function() active,
  ) async {
    var received = 0;
    try {
      // Observe early errors separately from pipe(), for example when ffmpeg
      // closes stdin because the container requires seeking.
      unawaited(child.stdin.done.then<void>((_) {}, onError: (Object _) {}));
      await response
          .map((chunk) {
            received += chunk.length;
            if (!active() || received > _inputLimit) {
              throw const FormatException(
                'Audio input exceeds the active transfer',
              );
            }
            return chunk;
          })
          .pipe(child.stdin);
      final total = response.contentLength;
      return active() && received >= 8 && (total < 0 || received == total);
    } on Object {
      child.kill();
      return false;
    }
  }

  static Future<bool> _download(
    HttpClient client,
    Uri uri,
    Track track,
    File input,
    bool Function() active,
  ) async {
    final response = await _request(client, uri, track);
    return _writeWhole(response, input, active);
  }

  static Future<HttpClientResponse> _request(
    HttpClient client,
    Uri uri,
    Track track, {
    String? range,
    String? etag,
  }) async {
    final request = await client.getUrl(uri);
    publicAudioHeaders(track.audioHeaders).forEach(request.headers.set);
    if (range != null) request.headers.set(HttpHeaders.rangeHeader, range);
    if (etag != null) request.headers.set('If-Range', etag);
    return request.close();
  }

  static Future<bool> _downloadMaster(
    HttpClient client,
    Uri uri,
    Track track,
    File input,
    bool Function() active,
  ) async {
    try {
      final response = await _request(
        client,
        uri,
        track,
        range: 'bytes=0-${_rangePrefix - 1}',
      );
      if (response.statusCode == HttpStatus.ok) {
        // Servers without range support already returned the whole recording.
        return _masterHeader(input, await _writeWhole(response, input, active));
      }
      final prefix = _range(response);
      if (prefix != null &&
          prefix.first == 0 &&
          prefix.last == min(prefix.total, _rangePrefix) - 1 &&
          active()) {
        final header = await input.open(mode: FileMode.write);
        var prefixComplete = false;
        try {
          prefixComplete = await _copy(
            response,
            header,
            prefix.last + 1,
            active,
          );
          if (prefixComplete) await header.truncate(prefix.total);
        } finally {
          await header.close();
        }
        if (prefixComplete && await _masterHeader(input, true)) {
          final start = prefix.last + 1;
          if (start == prefix.total) return true;
          final length = prefix.total - start;
          final chunkSize = max(
            _rangePrefix,
            (length + _rangeWorkers - 1) ~/ _rangeWorkers,
          );
          final etag = response.headers.value(HttpHeaders.etagHeader);
          final complete = await Future.wait([
            for (var first = start; first < prefix.total; first += chunkSize)
              _downloadRange(
                client,
                uri,
                track,
                input,
                first: first,
                last: min(first + chunkSize, prefix.total) - 1,
                total: prefix.total,
                etag: etag?.startsWith('W/') == false ? etag : null,
                active: active,
              ),
          ]);
          if (complete.every((range) => range)) return true;
        }
      } else {
        await response.listen(null).cancel();
      }
    } on Object {
      // A CDN may refuse a queued range or change how it serves a recording.
      // The bounded whole response remains available as a compatibility path.
    }
    return active() &&
        await _masterHeader(
          input,
          await _download(client, uri, track, input, active),
        );
  }

  static ({int first, int last, int total})? _range(
    HttpClientResponse response,
  ) {
    if (response.statusCode != HttpStatus.partialContent) return null;
    final value = response.headers.value(HttpHeaders.contentRangeHeader) ?? '';
    final match = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$').firstMatch(value);
    if (match == null) return null;
    final first = int.parse(match[1]!);
    final last = int.parse(match[2]!);
    final total = int.parse(match[3]!);
    if (last < first || total <= last || total > _inputLimit) return null;
    return (first: first, last: last, total: total);
  }

  static Future<bool> _downloadRange(
    HttpClient client,
    Uri uri,
    Track track,
    File input, {
    required int first,
    required int last,
    required int total,
    required String? etag,
    required bool Function() active,
  }) async {
    if (!active()) return false;
    final response = await _request(
      client,
      uri,
      track,
      range: 'bytes=$first-$last',
      etag: etag,
    );
    final range = _range(response);
    if (!active() || range != (first: first, last: last, total: total)) {
      await response.listen(null).cancel();
      return false;
    }
    // Each worker uses an independent handle and a non-overlapping byte
    // interval, so out-of-order responses cannot move another worker's cursor.
    final sink = await input.open(mode: FileMode.writeOnlyAppend);
    try {
      await sink.setPosition(first);
      return await _copy(response, sink, last - first + 1, active);
    } finally {
      await sink.close();
    }
  }

  static Future<bool> _masterHeader(File input, bool complete) async {
    if (!complete) return false;
    final file = await input.open();
    try {
      return String.fromCharCodes(await file.read(4)) == 'fLaC';
    } finally {
      await file.close();
    }
  }

  static Future<bool> _writeWhole(
    HttpClientResponse response,
    File input,
    bool Function() active,
  ) async {
    final total = response.contentLength;
    if (!active() || !_canReadWhole(response)) {
      await response.listen(null).cancel();
      return false;
    }
    final sink = await input.open(mode: FileMode.write);
    try {
      return await _copy(response, sink, total, active);
    } finally {
      await sink.close();
    }
  }

  static Future<bool> _copy(
    HttpClientResponse response,
    RandomAccessFile output,
    int expected,
    bool Function() active,
  ) async {
    var received = 0;
    await for (final chunk in response) {
      received += chunk.length;
      if (!active() || received > (expected < 0 ? _inputLimit : expected)) {
        return false;
      }
      await output.writeFrom(chunk);
    }
    return active() && (expected < 0 ? received >= 8 : received == expected);
  }

  @override
  Future<void> dispose() async {
    _closing = true;
    try {
      await super.dispose();
    } finally {
      await closeStream();
      final buffer = _buffer;
      _buffer = null;
      if (buffer != null && _verifiedBuffer && !_bufferRejected) {
        _cache.retain(buffer, _cacheGeneration);
      } else {
        await _removeBuffer(buffer?.directory);
      }
    }
  }

  static Future<void> _removeBuffer(Directory? buffer) async {
    if (buffer == null) return;
    for (final name in [_masterName, _spatialName, _pcmName]) {
      final file = File.fromUri(buffer.uri.resolve(name));
      try {
        if (await file.exists()) await file.delete();
      } on FileSystemException {
        // The native decoder may still be releasing its file handle.
      }
    }
    try {
      await buffer.delete();
    } on FileSystemException {
      // This private directory can be reclaimed with other temporary files.
    }
  }
}
