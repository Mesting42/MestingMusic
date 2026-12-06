// The streaming proxy is pinned to the version of just_audio in third_party.
// ignore_for_file: experimental_member_use

part of 'mesting_audio_handler.dart';

typedef _WindowsPcmInput = ({
  List<String> arguments,
  int discardBytes,
  Future<void> Function(Process)? feed,
});

/// Exposes a seekable stereo PCM recording to the Windows media engine.
/// Subclasses locate and decode the original compressed data on demand.
abstract class _WindowsStreamedPcm extends StreamAudioSource {
  _WindowsStreamedPcm(
    this._decoder,
    this._sampleRate,
    this._dataLength, {
    required super.tag,
  });

  static const _headerLength = 44;
  static const _frameBytes = 6; // Packed stereo PCM at 24 bits per sample.
  static const transferTimeout = Duration(seconds: 6);
  final File _decoder;
  final int _sampleRate;
  final int _dataLength;
  final _conversions = <Process>{};
  var _closed = false;

  Future<_WindowsPcmInput> inputAt(int frame);
  Future<void> closeInput();

  @override
  Future<StreamAudioResponse> request([int? first, int? last]) async {
    final length = _headerLength + _dataLength;
    final start = (first ?? 0).clamp(0, length);
    final end = (last ?? length).clamp(start, length);
    return StreamAudioResponse(
      sourceLength: length,
      contentLength: end - start,
      offset: start,
      stream: _read(start, end),
      contentType: 'audio/wav',
    );
  }

  Uint8List _waveHeader() {
    final data = ByteData(_headerLength);
    // RIFF, WAVE, fmt and data identifiers are little-endian FourCC values.
    data
      ..setUint32(0, 0x46464952, Endian.little)
      ..setUint32(4, _dataLength + 36, Endian.little)
      ..setUint32(8, 0x45564157, Endian.little)
      ..setUint32(12, 0x20746d66, Endian.little)
      ..setUint32(16, 16, Endian.little)
      ..setUint16(20, 1, Endian.little)
      ..setUint16(22, 2, Endian.little)
      ..setUint32(24, _sampleRate, Endian.little)
      ..setUint32(28, _sampleRate * _frameBytes, Endian.little)
      ..setUint16(32, _frameBytes, Endian.little)
      ..setUint16(34, 24, Endian.little)
      ..setUint32(36, 0x61746164, Endian.little)
      ..setUint32(40, _dataLength, Endian.little);
    return data.buffer.asUint8List();
  }

  static int? _waveDataOffset(List<int> header) {
    final bytes = ByteData.sublistView(Uint8List.fromList(header));
    var cursor = 12;
    while (cursor + 8 <= header.length) {
      if (bytes.getUint32(cursor, Endian.little) == 0x61746164) {
        return cursor + 8;
      }
      final length = bytes.getUint32(cursor + 4, Endian.little);
      cursor += 8 + length + (length.isOdd ? 1 : 0);
    }
    return null;
  }

  Stream<List<int>> _read(int start, int end) async* {
    if (_closed || end <= start) return;
    if (start < _headerLength) {
      yield _waveHeader().sublist(start, min(end, _headerLength));
      start = _headerLength;
    }
    if (_closed || end <= start) return;

    final relative = start - _headerLength;
    final frame = relative ~/ _frameBytes;
    yield* _decode(frame, relative % _frameBytes, end - start);
  }

  Stream<List<int>> _decode(int frame, int leadingBytes, int byteCount) async* {
    if (_closed || byteCount <= 0) return;
    final input = await inputAt(frame);
    if (_closed) return;
    var skip = input.discardBytes + leadingBytes;
    var remaining = byteCount;
    final process = await Process.start(_decoder.path, [
      '-nostdin',
      '-hide_banner',
      '-loglevel',
      'error',
      '-xerror',
      ...input.arguments,
      '-map',
      '0:a:0',
      '-ac',
      '2',
      '-ar',
      '$_sampleRate',
      '-c:a',
      'pcm_s24le',
      '-f',
      'wav',
      'pipe:1',
    ]);
    _conversions.add(process);
    final diagnostics = process.stderr.drain<void>();
    final consume = input.feed
        ?.call(process)
        .then<void>(
          (_) {},
          onError: (Object _) {
            process.kill();
          },
        );
    try {
      if (_closed) return;
      final header = <int>[];
      var opened = false;
      await for (var chunk in process.stdout.timeout(transferTimeout)) {
        if (_closed) return;
        if (!opened) {
          header.addAll(chunk);
          final offset = _waveDataOffset(header);
          if (offset == null) {
            if (header.length > 4096) {
              throw const FormatException('Unexpected decoder PCM header');
            }
            continue;
          }
          opened = true;
          chunk = header.sublist(offset);
          header.clear();
        }
        if (skip >= chunk.length) {
          skip -= chunk.length;
          continue;
        }
        final count = min(chunk.length - skip, remaining);
        yield chunk.sublist(skip, skip + count);
        skip = 0;
        remaining -= count;
        if (remaining == 0) break;
      }
    } finally {
      process.kill();
      _conversions.remove(process);
      await diagnostics;
      await consume;
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final process in _conversions.toList()) {
      process.kill();
    }
    await closeInput();
  }
}
