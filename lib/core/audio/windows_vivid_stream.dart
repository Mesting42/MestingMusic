part of 'mesting_audio_handler.dart';

/// Hosts the exact official stream on loopback for the decoder process.
/// Signed addresses and account headers stay in the Dart HTTP client.
class _WindowsVividStream extends _WindowsStreamedPcm {
  _WindowsVividStream._(
    File decoder,
    this._relay,
    this._upstream,
    this._address,
    int rate,
    int length, {
    required MediaItem tag,
  }) : super(decoder, rate, length, tag: tag);

  static const _probeTimeout = Duration(seconds: 4);
  final HttpServer _relay;
  final HttpClient _upstream;
  final Uri _address;

  static Future<_WindowsVividStream?> open(
    File decoder,
    Uri source,
    Track track,
    MediaItem item,
    bool Function() current,
  ) async {
    final probe = File.fromUri(decoder.uri.resolve('ffprobe.exe'));
    if (!await probe.exists() || !current()) return null;

    final relay = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient()..autoUncompress = false;
    final headers = publicAudioHeaders(track.audioHeaders);
    final nonce = Random.secure();
    final path =
        '/${List.generate(4, (_) => nonce.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')).join()}.av3a';
    final address = Uri.http('127.0.0.1:${relay.port}', path);
    relay.listen((request) {
      unawaited(_forward(request, client, source, headers, path));
    });
    var transferred = false;
    Process? inspector;
    try {
      final child = await Process.start(probe.path, [
        '-v',
        'error',
        '-protocol_whitelist',
        'http,tcp',
        '-rw_timeout',
        '${_probeTimeout.inMicroseconds}',
        '-f',
        'mov',
        '-analyzeduration',
        '1',
        '-probesize',
        '32',
        // MOV already provides the exact AV3A rate and duration.
        '-nofind_stream_info',
        '-select_streams',
        'a:0',
        '-show_entries',
        'stream=codec_name,sample_rate,time_base,duration_ts',
        '-of',
        'json',
        address.toString(),
      ]);
      inspector = child;
      final diagnostics = child.stderr.drain<void>();
      final output = child.stdout.transform(utf8.decoder).join();
      final result = await child.exitCode.timeout(_probeTimeout);
      await diagnostics;
      final value = jsonDecode(await output);
      if (!current() || result != 0 || value is! Map) return null;
      final streams = value['streams'];
      if (streams is! List || streams.length != 1) return null;
      final stream = streams.single;
      if (stream is! Map || stream['codec_name'] != 'avs3a') return null;
      final rate = int.tryParse('${stream['sample_rate']}');
      final ticks = int.tryParse('${stream['duration_ts']}');
      final timeBase = '${stream['time_base']}'.split('/');
      if (rate == null ||
          rate < 8000 ||
          rate > 192000 ||
          ticks == null ||
          ticks <= 0 ||
          timeBase.length != 2) {
        return null;
      }
      final multiplier = int.tryParse(timeBase.first);
      final divisor = int.tryParse(timeBase.last);
      if (multiplier == null ||
          multiplier <= 0 ||
          divisor == null ||
          divisor <= 0) {
        return null;
      }
      final frames =
          BigInt.from(ticks) *
          BigInt.from(multiplier) *
          BigInt.from(rate) ~/
          BigInt.from(divisor);
      final length = frames * BigInt.from(_WindowsStreamedPcm._frameBytes);
      if (length <= BigInt.zero ||
          length >= BigInt.from(_WindowsQualityPlayer._pcmLimit)) {
        return null;
      }
      transferred = true;
      return _WindowsVividStream._(
        decoder,
        relay,
        client,
        address,
        rate,
        length.toInt(),
        tag: item,
      );
    } on Object {
      return null;
    } finally {
      inspector?.kill();
      if (!transferred) {
        client.close(force: true);
        await relay.close(force: true);
      }
    }
  }

  static Future<void> _forward(
    HttpRequest request,
    HttpClient client,
    Uri source,
    Map<String, String> headers,
    String path,
  ) async {
    final response = request.response;
    try {
      if (request.method != 'GET' || request.uri.path != path) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final forwarded = await client.getUrl(source);
      headers.forEach(forwarded.headers.set);
      final range = request.headers.value(HttpHeaders.rangeHeader);
      if (range != null) forwarded.headers.set(HttpHeaders.rangeHeader, range);
      final upstream = await forwarded.close();
      if (upstream.statusCode != HttpStatus.partialContent) {
        // A sequential response can take the existing buffered code path.
        await upstream.listen(null).cancel();
        response.statusCode = HttpStatus.badGateway;
        return;
      }
      response.statusCode = upstream.statusCode;
      response.contentLength = upstream.contentLength;
      for (final name in [
        HttpHeaders.contentRangeHeader,
        HttpHeaders.contentTypeHeader,
      ]) {
        final value = upstream.headers.value(name);
        if (value != null) response.headers.set(name, value);
      }
      await response.addStream(upstream);
    } on Object {
      // A decoder can retire its previous range at any time during a seek.
    } finally {
      await response.close().then<void>((_) {}, onError: (Object _) {});
    }
  }

  @override
  Future<_WindowsPcmInput> inputAt(int frame) async {
    // A short decode overlap restores the codec state before returning PCM.
    final preRoll = min(frame, _sampleRate ~/ 5);
    return (
      arguments: [
        '-protocol_whitelist', 'http,tcp',
        '-rw_timeout', '${_WindowsStreamedPcm.transferTimeout.inMicroseconds}',
        '-seekable', '1',
        // Limit lookahead while a different quality prepares in parallel.
        '-readrate', '3', '-readrate_initial_burst', '8',
        // The container already supplies the audio stream and seek table.
        '-analyzeduration', '1', '-probesize', '32768',
        '-ss', ((frame - preRoll) / _sampleRate).toStringAsFixed(8),
        '-f', 'mov', '-c:a', 'avs3a', '-i', _address.toString(),
      ],
      discardBytes: preRoll * _WindowsStreamedPcm._frameBytes,
      feed: null,
    );
  }

  @override
  Future<void> closeInput() async {
    _upstream.close(force: true);
    await _relay.close(force: true);
  }
}
