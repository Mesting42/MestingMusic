part of 'mesting_audio_handler.dart';

/// Connects consecutive PCM reads to the native MediaStreamSource. Windows
/// asks for the next block itself, so this queue does not grow with the track.
class _WindowsPcmBridge {
  _WindowsPcmBridge(this._pcm) {
    final random = Random.secure();
    _endpoint = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    _channel = MethodChannel('com.mesting.music/pcm/$_endpoint');
    _channel.setMethodCallHandler(_handle);
  }

  final _WindowsStreamedPcm _pcm;
  late final String _endpoint;
  late final MethodChannel _channel;
  Future<void> _tail = Future.value();
  final _recent = <({int frame, Uint8List bytes})>[];
  StreamIterator<List<int>>? _decoder;
  List<int> _remainder = const [];
  var _cursor = -1;
  var _closed = false;

  int get _frameCount => _pcm._dataLength ~/ _WindowsStreamedPcm._frameBytes;

  int _frameAt(Duration checkpoint) =>
      (checkpoint.inMicroseconds * _pcm._sampleRate ~/ 1000000).clamp(
        0,
        _frameCount - 1,
      );

  /// Start the decoder while the old source keeps its position. The first
  /// Windows request can then share this decoder even if playback has moved.
  Future<void> prime(Duration Function() checkpoint, bool playing) async {
    final block = _pcm._sampleRate ~/ 10;
    final first = _frameAt(checkpoint());
    await _read(first, min(block, _frameCount - first));
    while (playing &&
        _cursor < _frameCount &&
        _cursor < _frameAt(checkpoint() + const Duration(milliseconds: 750))) {
      // Queue frames beyond the live playhead before opening the native item,
      // so its first requests do not wait on the CDN or on a second seek.
      await _read(_cursor, min(block, _frameCount - _cursor));
    }
  }

  AudioSource sourceAt(Duration checkpoint) {
    final first = _frameAt(checkpoint);
    return AudioSource.uri(
      Uri(
        scheme: 'mest-pcm',
        host: _endpoint,
        queryParameters: {
          'rate': '${_pcm._sampleRate}',
          'frames': '$_frameCount',
          'first': '$first',
        },
      ),
      tag: _pcm.tag,
    );
  }

  Future<Object?> _handle(MethodCall call) {
    if (call.method != 'read') throw MissingPluginException(call.method);
    final values = call.arguments as List<Object?>;
    final frame = values[0] as int;
    final count = values[1] as int;
    if (frame < 0 || count <= 0 || frame + count > _frameCount) {
      throw PlatformException(code: 'invalid_pcm_range');
    }
    final read = _tail.then((_) => _read(frame, count));
    _tail = read.then<void>((_) {}, onError: (Object _) {});
    return read;
  }

  Future<Uint8List> _read(int frame, int count) async {
    if (_closed) throw StateError('The PCM source was retired');
    const frameBytes = _WindowsStreamedPcm._frameBytes;
    final pcm = Uint8List(count * frameBytes);
    final filled = _copyRecent(frame, pcm);
    if (filled == pcm.length) return pcm;

    final next = frame + filled ~/ frameBytes;
    // Windows can correct a short drift near the handoff. Serve that seek
    // from already decoded frames or advance the current decoder in place.
    if (_decoder == null ||
        next < _cursor ||
        next - _cursor > _pcm._sampleRate * 5) {
      await _decoder?.cancel();
      if (_closed) throw StateError('The PCM source was retired');
      _remainder = const [];
      _decoder = StreamIterator(
        _pcm._decode(next, 0, (_frameCount - next) * frameBytes),
      );
    } else if (next > _cursor) {
      await _consume((next - _cursor) * frameBytes);
    }

    await _consume(pcm.length - filled, pcm, filled);
    _cursor = frame + count;
    _recent.add((frame: frame, bytes: pcm));
    if (_recent.length > 20) _recent.removeAt(0);
    return pcm;
  }

  int _copyRecent(int frame, Uint8List target) {
    if (_cursor < 0 || frame >= _cursor) return 0;
    const frameBytes = _WindowsStreamedPcm._frameBytes;
    var copied = 0;
    for (final block in _recent) {
      final local = (frame - block.frame) * frameBytes + copied;
      if (local < 0 || local >= block.bytes.length) continue;
      final count = min(block.bytes.length - local, target.length - copied);
      target.setRange(copied, copied + count, block.bytes, local);
      copied += count;
      if (copied == target.length) break;
    }
    return copied;
  }

  Future<void> _consume(
    int byteCount, [
    Uint8List? target,
    int offset = 0,
  ]) async {
    final decoder = _decoder!;
    var filled = 0;
    while (filled < byteCount) {
      if (_remainder.isEmpty) {
        if (!await decoder.moveNext().timeout(
              _WindowsStreamedPcm.transferTimeout,
            ) ||
            _closed) {
          throw const FormatException(
            'The PCM stream ended before the requested frame',
          );
        }
        _remainder = decoder.current;
        if (_remainder.isEmpty) continue;
      }
      final copied = min(_remainder.length, byteCount - filled);
      target?.setRange(offset + filled, offset + filled + copied, _remainder);
      filled += copied;
      _remainder = copied == _remainder.length
          ? const []
          : _remainder.sublist(copied);
    }
  }

  Future<void> close() async {
    _closed = true;
    _channel.setMethodCallHandler(null);
    await _pcm.close();
    await _decoder?.cancel();
  }
}
