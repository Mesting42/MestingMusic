part of 'mesting_audio_handler.dart';

typedef _FlacSeekPoint = ({int sample, int offset});
typedef _FlacAnchor = ({_FlacSeekPoint point, Uint8List? verifiedBytes});

/// Bounded compressed windows for a verified recording and account. Kept in
/// memory so a return to the same position can start without another CDN read.
class _FlacRangeCache {
  static const captureLimit = 6 * 1024 * 1024;
  final _ranges = <int, Uint8List>{};
  final _positions = <int, int>{};
  int? total;

  Uint8List? from(int start) {
    Uint8List? nearest;
    for (final entry in _ranges.entries) {
      final offset = start - entry.key;
      final length = entry.value.length - offset;
      if (offset >= 0 && length > (nearest?.length ?? 0)) {
        nearest = Uint8List.sublistView(entry.value, offset);
      }
    }
    return nearest;
  }

  void store(int start, Uint8List bytes) {
    if (bytes.isEmpty || bytes.length <= (from(start)?.length ?? 0)) return;
    _ranges.remove(start);
    _ranges[start] = bytes;
    if (_ranges.length > 5) _ranges.remove(_ranges.keys.first);
  }

  _FlacSeekPoint? nearest(int frame, int minimum) {
    int? first;
    for (final sample in _positions.keys) {
      if (sample <= frame &&
          sample >= minimum &&
          (first == null || sample > first)) {
        first = sample;
      }
    }
    return first == null ? null : (sample: first, offset: _positions[first]!);
  }

  Iterable<({int offset, Uint8List bytes})> get windows => _ranges.entries
      .toList(growable: false)
      .reversed
      .map((entry) => (offset: entry.key, bytes: entry.value));

  void remember(_FlacSeekPoint point) {
    _positions.remove(point.sample);
    _positions[point.sample] = point.offset;
    if (_positions.length > 12) _positions.remove(_positions.keys.first);
  }
}

/// Locates lossless FLAC frames using STREAMINFO and SEEKTABLE (RFC 9639).
/// The actual payload is always decoded by FFmpeg, including frame CRC checks.
class _WindowsFlacStream extends _WindowsStreamedPcm {
  _WindowsFlacStream._(
    File decoder,
    this._cdn,
    this._source,
    this._headers,
    this._sourceLength,
    this._sampleCount,
    this._blockSize,
    this._seekPoints,
    this._prefix,
    this._cache,
    int rate, {
    required MediaItem item,
  }) : super(
         decoder,
         rate,
         _sampleCount * _WindowsStreamedPcm._frameBytes,
         tag: item,
       );

  static const _metadataRead = 64 * 1024;
  static const _seekScan = 256 * 1024;
  final HttpClient _cdn;
  final Uri _source;
  final Map<String, String> _headers;
  final int _sourceLength;
  final int _sampleCount;
  final int _blockSize;
  final List<_FlacSeekPoint> _seekPoints;
  final Uint8List _prefix;
  final _FlacRangeCache? _cache;

  static Future<_WindowsFlacStream?> open(
    File decoder,
    Uri source,
    Track track,
    MediaItem item,
    bool Function() current, {
    _FlacRangeCache? cache,
  }) async {
    final client = HttpClient()..autoUncompress = false;
    final headers = publicAudioHeaders(track.audioHeaders);
    var transferred = false;
    try {
      var header = cache?.from(0);
      var length = cache?.total;
      if (header == null || header.length < _metadataRead || length == null) {
        final response = await _request(
          client,
          source,
          headers,
          0,
          _metadataRead - 1,
        );
        length = _rangeTotal(response, 0, _metadataRead - 1);
        header = await _loadRange(response, _metadataRead);
        cache?.total = length;
        cache?.store(0, header);
      }
      if (!current() ||
          header[0] != 102 ||
          header[1] != 76 ||
          header[2] != 97 ||
          header[3] != 67 ||
          (header[4] & 127) != 0) {
        return null;
      }
      final bytes = ByteData.sublistView(header);
      if (bytes.getUint32(4) & 0xffffff != 34) return null;
      final blockSize = bytes.getUint16(8);
      if (blockSize < 16 || blockSize != bytes.getUint16(10)) return null;
      final rate = bytes.getUint32(18) >> 12;
      final channels = ((header[20] >> 1) & 7) + 1;
      final depth = ((bytes.getUint16(20) >> 4) & 31) + 1;
      final sampleCount = (header[21] & 15) << 32 | bytes.getUint32(22);
      if (channels != 2 ||
          depth > 24 ||
          rate < 8000 ||
          rate > 192000 ||
          sampleCount <= 0 ||
          sampleCount * _WindowsStreamedPcm._frameBytes >=
              _WindowsQualityPlayer._pcmLimit) {
        return null;
      }
      var cursor = 4;
      final points = <_FlacSeekPoint>[];
      while (cursor + 4 <= header.length) {
        final metadata = bytes.getUint32(cursor);
        final type = (metadata >> 24) & 127;
        final end = cursor + 4 + (metadata & 0xffffff);
        if (end > header.length) return null;
        if (type == 3) {
          for (var point = cursor + 4; point + 18 <= end; point += 18) {
            final sample = bytes.getUint64(point);
            final offset = bytes.getUint64(point + 8);
            if (sample > 0 &&
                sample < sampleCount &&
                offset > 0 &&
                offset < length) {
              points.add((sample: sample, offset: offset));
            }
          }
        }
        cursor = end;
        if (metadata >> 31 != 0) break;
      }
      if (cursor >= header.length) return null;
      points.sort((a, b) => a.sample.compareTo(b.sample));
      final seekPoints = <_FlacSeekPoint>[(sample: 0, offset: cursor)];
      for (final point in points) {
        final offset = cursor + point.offset;
        if (offset > seekPoints.last.offset &&
            offset < length &&
            point.sample > seekPoints.last.sample) {
          seekPoints.add((sample: point.sample, offset: offset));
        }
      }

      // Emit just STREAMINFO for each partial input. Clear the complete-file
      // sample count and MD5, which cannot describe a suffix of the track.
      final prefix = Uint8List.fromList(header.sublist(0, 42));
      prefix[4] |= 128;
      prefix[21] &= 0xf0;
      prefix.fillRange(22, 42, 0);
      transferred = true;
      return _WindowsFlacStream._(
        decoder,
        client,
        source,
        headers,
        length,
        sampleCount,
        blockSize,
        seekPoints,
        prefix,
        cache,
        rate,
        item: item,
      );
    } on Object {
      return null;
    } finally {
      if (!transferred) client.close(force: true);
    }
  }

  static Future<HttpClientResponse> _request(
    HttpClient client,
    Uri source,
    Map<String, String> headers,
    int start, [
    int? end,
  ]) async {
    final request = await client.getUrl(source);
    headers.forEach(request.headers.set);
    request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-${end ?? ''}');
    return request.close().timeout(_WindowsStreamedPcm.transferTimeout);
  }

  static int _rangeTotal(HttpClientResponse response, int start, int? end) {
    final range = _WindowsQualityPlayer._range(response);
    if (range == null ||
        range.first != start ||
        range.last != (end ?? range.total - 1)) {
      unawaited(response.listen(null).cancel());
      throw const FormatException('An exact FLAC byte range is unavailable');
    }
    return range.total;
  }

  static Future<Uint8List> _loadRange(
    HttpClientResponse stream,
    int length,
  ) async {
    final collector = BytesBuilder(copy: false);
    await for (final chunk in stream.timeout(
      _WindowsStreamedPcm.transferTimeout,
    )) {
      if (collector.length + chunk.length > length) {
        throw const FormatException('FLAC byte range exceeded its length');
      }
      collector.add(chunk);
    }
    if (collector.length != length) {
      throw const FormatException('FLAC byte range ended early');
    }
    return collector.takeBytes();
  }

  Future<_FlacAnchor> _anchorFor(int frame) async {
    var low = _seekPoints.first;
    var high = (sample: _sampleCount, offset: _sourceLength);
    Uint8List? verifiedBytes;
    for (final point in _seekPoints.skip(1)) {
      if (point.sample > frame) {
        high = point;
        break;
      }
      low = point;
    }
    final previousAnchor = _cache?.nearest(
      frame,
      max(low.sample, frame - _sampleRate),
    );
    if (previousAnchor != null) {
      return (
        point: previousAnchor,
        verifiedBytes: _cache?.from(previousAnchor.offset),
      );
    }
    // A return switch usually lands a few seconds past the first anchor.
    // Check validated cached windows before estimating another network offset.
    for (final cached
        in _cache?.windows ?? const <({int offset, Uint8List bytes})>[]) {
      final nearby = _scanCached(cached.bytes, cached.offset, frame);
      if (nearby != null) {
        _cache?.remember(nearby);
        return (point: nearby, verifiedBytes: _cache?.from(nearby.offset));
      }
    }
    // Many masters have coarse seek tables. Interpolate between adjacent
    // points and validate the real position in a small compressed window.
    for (var read = 0; read < 4 && frame - low.sample > _sampleRate; read++) {
      final fraction = (frame - low.sample) / (high.sample - low.sample);
      final estimate =
          low.offset + (fraction * (high.offset - low.offset)).round();
      final start = max(low.offset + 1, estimate - _metadataRead);
      final end = min(high.offset - 1, start + _seekScan - 1);
      if (start >= end) break;
      var slice = _cache?.from(start);
      final count = end - start + 1;
      if (slice == null || slice.length < count) {
        final response = await _request(_cdn, _source, _headers, start, end);
        if (_rangeTotal(response, start, end) != _sourceLength) {
          unawaited(response.listen(null).cancel());
          throw const FormatException('FLAC recording changed during a seek');
        }
        slice = await _loadRange(response, count);
        _cache?.store(start, slice);
      } else {
        slice = Uint8List.sublistView(slice, 0, count);
      }
      _FlacSeekPoint? previous;
      for (var offset = 0; offset + 20 < slice.length; offset++) {
        final sample = _frameSample(slice, offset);
        if (sample == null) continue;
        final next = (sample: sample, offset: start + offset);
        final preceding = previous;
        previous = next;
        // Require two consecutive frame headers before trusting a scan hit.
        if (preceding == null || sample - preceding.sample != _blockSize) {
          continue;
        }
        for (final point in [preceding, next]) {
          if (point.sample <= low.sample || point.sample >= high.sample) {
            continue;
          }
          if (point.sample > frame) {
            high = point;
          } else {
            low = point;
            verifiedBytes = Uint8List.sublistView(slice, point.offset - start);
          }
        }
      }
    }
    if (frame - low.sample > _sampleRate * 4) {
      throw const FormatException(
        'No FLAC frame close to the requested position',
      );
    }
    _cache?.remember(low);
    return (
      point: low,
      verifiedBytes: _cache?.from(low.offset) ?? verifiedBytes,
    );
  }

  _FlacSeekPoint? _scanCached(Uint8List slice, int start, int frame) {
    _FlacSeekPoint? previous;
    for (var offset = 0; offset + 20 < slice.length; offset++) {
      final sample = _frameSample(slice, offset);
      if (sample == null) continue;
      final candidate = (sample: sample, offset: start + offset);
      final preceding = previous;
      previous = candidate;
      if (preceding != null &&
          sample - preceding.sample == _blockSize &&
          sample > frame) {
        return preceding.sample <= frame &&
                frame - preceding.sample <= _sampleRate
            ? preceding
            : null;
      }
    }
    return null;
  }

  int? _frameSample(Uint8List data, int start) {
    if (data[start] != 255 || (data[start + 1] & 254) != 248) return null;
    final sizeCode = data[start + 2] >> 4;
    final rateCode = data[start + 2] & 15;
    if (sizeCode == 0 ||
        rateCode == 15 ||
        data[start + 3] >> 4 > 10 ||
        (data[start + 3] & 1) != 0) {
      return null;
    }
    var cursor = start + 4;
    final first = data[cursor++];
    var count = 0;
    if (first >= 128) {
      for (var mask = 128; (mask & first) != 0; mask >>= 1) {
        count++;
      }
      if (count < 2 || count > 7) return null;
    }
    var number = count == 0 ? first : first & (127 >> count);
    for (var next = 1; next < count; next++) {
      final byte = data[cursor++];
      if ((byte & 192) != 128) return null;
      number = (number << 6) | (byte & 63);
    }
    if (sizeCode == 6 || sizeCode == 7) cursor += sizeCode - 5;
    if (rateCode >= 12) cursor += rateCode == 12 ? 1 : 2;
    var crc = 0;
    for (var i = start; i < cursor; i++) {
      crc ^= data[i];
      for (var bit = 0; bit < 8; bit++) {
        crc = ((crc << 1) ^ ((crc & 128) == 0 ? 0 : 7)) & 255;
      }
    }
    if (crc != data[cursor]) return null;
    return data[start + 1] == 248 ? number * _blockSize : number;
  }

  @override
  Future<_WindowsPcmInput> inputAt(int frame) async {
    final anchor = await _anchorFor(frame);
    final bytes = anchor.verifiedBytes;
    return (
      arguments: [
        '-protocol_whitelist',
        'pipe',
        '-readrate',
        '3',
        '-readrate_initial_burst',
        '8',
        '-err_detect',
        'crccheck',
        '-analyzeduration',
        '1',
        '-probesize',
        '32768',
        '-f',
        'flac',
        '-i',
        'pipe:0',
      ],
      discardBytes:
          (frame - anchor.point.sample) * _WindowsStreamedPcm._frameBytes,
      feed: (process) async {
        final input = process.stdin;
        unawaited(input.done.then<void>((_) {}, onError: (Object _) {}));
        final capture = _cache == null ? null : BytesBuilder(copy: false);
        var continuation = anchor.point.offset;
        try {
          // Give the decoder the bytes already read by the seek scan, and
          // resume the CDN read at the first missing byte of the same frame stream.
          input.add(_prefix);
          for (
            var cached = bytes;
            cached != null;
            cached = _cache?.from(continuation)
          ) {
            input.add(cached);
            continuation += cached.length;
          }
          if (continuation >= _sourceLength) return;
          final response = await _request(
            _cdn,
            _source,
            _headers,
            continuation,
          );
          if (_rangeTotal(response, continuation, null) != _sourceLength) {
            unawaited(response.listen(null).cancel());
            throw const FormatException(
              'FLAC recording changed during playback',
            );
          }
          await input.addStream(
            response.map((chunk) {
              if (capture != null &&
                  capture.length < _FlacRangeCache.captureLimit) {
                final room = _FlacRangeCache.captureLimit - capture.length;
                capture.add(
                  chunk.length <= room ? chunk : chunk.sublist(0, room),
                );
              }
              return chunk;
            }),
          );
        } finally {
          if (capture != null) _cache?.store(continuation, capture.takeBytes());
          await input.close().then<void>((_) {}, onError: (Object _) {});
        }
      },
    );
  }

  @override
  Future<void> closeInput() async {
    _cdn.close(force: true);
  }
}
