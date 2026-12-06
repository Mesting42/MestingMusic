import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

import 'qishui_api.dart';

/// Windows implementation of the existing Android CENC playback adapter.
/// It accepts the current request's PlayAuth and complete, unfragmented audio
/// only. The caller owns account checks, cancellation, and temporary storage.
/// Attribution and license are in third_party/qishui_official_media/NOTICE.md.
abstract final class QishuiWindowsAudioDecoder {
  static const _maxBytes = 128 * 1024 * 1024;
  static const _maxSamples = 1000000;

  static Future<Uint8List> prepare(
    File source,
    String playAuth,
    Future<void> abort,
  ) async {
    final messages = ReceivePort();
    Isolate? worker;
    try {
      worker = await Isolate.spawn(
        _decodeFile,
        (reply: messages.sendPort, path: source.path, playAuth: playAuth),
        onError: messages.sendPort,
        onExit: messages.sendPort,
      );
      final reply = await Future.any<Object?>([
        messages.first,
        abort.then((_) => false),
      ]);
      if (reply == false) {
        throw const QishuiException('操作已取消', kind: QishuiFailureKind.cancelled);
      }
      if (reply is TransferableTypedData) {
        return reply.materialize().asUint8List();
      }
      throw const QishuiException(
        '汽水授权音轨的格式或完整性核验未通过',
        kind: QishuiFailureKind.format,
      );
    } finally {
      worker?.kill(priority: Isolate.immediate);
      messages.close();
    }
  }

  static void _decodeFile(
    ({SendPort reply, String path, String playAuth}) request,
  ) {
    final source = File(request.path);
    _require(source.lengthSync() <= _maxBytes);
    final bytes = decode(source.readAsBytesSync(), request.playAuth);
    Isolate.exit(request.reply, TransferableTypedData.fromList([bytes]));
  }

  static Uint8List decode(Uint8List bytes, String playAuth) {
    _require(bytes.isNotEmpty && bytes.length <= _maxBytes);
    final key = _authorizedKey(playAuth);
    try {
      final original = _Mp4(bytes);
      final top = original.boxes(0, bytes.length);
      _require(!top.any((box) => box.type == 'moof'));
      final audio = _single(top, 'mdat');
      final metadata = _single(top, 'moov');
      final table = _single(original.descendants(metadata), 'stbl');
      final sizes = original.sampleSizes(
        _single(original.children(table), 'stsz'),
      );
      _require(
        sizes.fold<int>(0, (sum, size) => sum + size) == audio.end - audio.data,
      );

      final sampleEntry = _single(original.descendants(table), 'enca');
      final protection = _single(original.children(sampleEntry), 'sinf');
      final schemes = original
          .children(protection)
          .where((box) => box.type == 'schm')
          .toList();
      _require(schemes.length <= 1);
      if (schemes case [final scheme]) {
        _require(
          scheme.data + 8 <= scheme.end &&
              original.text(scheme.data + 4) == 'cenc',
        );
      }
      final encryption = _single(original.descendants(protection), 'tenc');
      final tenc = encryption.data;
      // Version-zero CENC layout shared with the Android adapter.
      _require(
        tenc + 24 == encryption.end &&
            bytes[tenc] == 0 &&
            bytes[tenc + 4] == 0 &&
            bytes[tenc + 5] == 0 &&
            bytes[tenc + 6] == 1,
      );
      final ivSize = bytes[tenc + 7];
      _require(ivSize == 8 || ivSize == 16);
      final codec = _single(original.children(protection), 'frma');
      _require(
        codec.data + 4 <= codec.end &&
            const {'mp4a', 'fLaC', 'alac'}.contains(original.text(codec.data)),
      );

      final samples = _single(original.descendants(metadata), 'senc');
      final codecName = original.text(codec.data);
      if (codecName == 'fLaC') {
        return original.decodeFlac(
          sampleEntry,
          audio,
          samples,
          sizes,
          ivSize,
          key,
        );
      }
      final result = Uint8List.fromList(bytes);
      original.decodeSamples(
        result,
        samples,
        audio.data,
        audio.data,
        sizes,
        ivSize,
        key,
      );
      result.setRange(
        sampleEntry.start + 4,
        sampleEntry.start + 8,
        bytes,
        codec.data,
      );
      return result;
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  static Uint8List _authorizedKey(String playAuth) {
    _require(playAuth.isNotEmpty && playAuth.length <= 8192);
    final envelope = base64.decode(
      base64.normalize(playAuth.replaceAll(RegExp(r'\s'), '')),
    );
    final decoded = Uint8List(envelope.length);
    try {
      _require(envelope.length >= 3);
      final padding = (envelope[0] ^ envelope[1] ^ envelope[2]) - 48;
      _require(padding >= 0 && padding < envelope.length - 2);
      final length = envelope.length - padding - 1;
      for (var i = 0; i < length; i++) {
        final previous = switch (i) {
          0 => 0xfa,
          1 => 0x55,
          _ => envelope[i - 1],
        };
        var bits = 0;
        for (var n = i; n != 0; n &= n - 1) {
          bits++;
        }
        final value = (envelope[i + 1] ^ previous) - bits - 21;
        decoded[i] = value < 0 ? value % 255 : value;
      }
      final skip = int.tryParse(String.fromCharCode(decoded.first), radix: 36);
      _require(skip != null && length - skip == 33);
      final hex = String.fromCharCodes(decoded.getRange(1, 33));
      _require(RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(hex));
      return Uint8List.fromList([
        for (var at = 0; at < hex.length; at += 2)
          int.parse(hex.substring(at, at + 2), radix: 16),
      ]);
    } finally {
      envelope.fillRange(0, envelope.length, 0);
      decoded.fillRange(0, decoded.length, 0);
    }
  }
}

typedef _Box = ({int start, int data, int end, String type});

void _require(bool valid) {
  if (!valid) throw const FormatException('Invalid authorized CENC audio');
}

_Box _single(Iterable<_Box> boxes, String type) {
  final matches = boxes.where((box) => box.type == type).take(2).toList();
  _require(matches.length == 1);
  return matches.single;
}

/// Reads just the MP4 boxes needed by the pinned single-track audio layout.
class _Mp4 {
  _Mp4(this.bytes) : numbers = ByteData.sublistView(bytes);

  final Uint8List bytes;
  final ByteData numbers;

  int _u32(int at) => numbers.getUint32(at);
  String text(int at) => String.fromCharCodes(bytes.getRange(at, at + 4));

  List<_Box> boxes(int start, int end) {
    _require(start <= end && start >= 0 && end <= bytes.length);
    final result = <_Box>[];
    for (var at = start; at < end;) {
      _require(
        at + 8 <= end && result.length < QishuiWindowsAudioDecoder._maxSamples,
      );
      var size = _u32(at);
      var header = 8;
      if (size == 1) {
        _require(at + 16 <= end && _u32(at + 8) == 0);
        size = _u32(at + 12);
        header = 16;
      } else if (size == 0) {
        size = end - at;
      }
      _require(size >= header && size <= end - at);
      result.add((
        start: at,
        data: at + header,
        end: at + size,
        type: text(at + 4),
      ));
      at += size;
    }
    return result;
  }

  List<_Box> children(_Box box) => switch (box.type) {
    'moov' ||
    'trak' ||
    'mdia' ||
    'minf' ||
    'stbl' ||
    'sinf' ||
    'schi' => boxes(box.data, box.end),
    'stsd' => boxes(box.data + 8, box.end),
    'enca' => boxes(box.data + 28, box.end),
    _ => const [],
  };

  Iterable<_Box> descendants(_Box box, [int depth = 0]) sync* {
    _require(depth <= 12);
    for (final child in children(box)) {
      yield child;
      yield* descendants(child, depth + 1);
    }
  }

  List<int> sampleSizes(_Box box) {
    final at = box.data;
    _require(at + 12 <= box.end);
    final fixed = _u32(at + 4);
    final count = _u32(at + 8);
    _require(count > 0 && count <= QishuiWindowsAudioDecoder._maxSamples);
    _require(fixed != 0 || at + 12 + count * 4 <= box.end);
    return List.generate(count, (i) {
      final size = fixed == 0 ? _u32(at + 12 + i * 4) : fixed;
      _require(size > 0 && size <= bytes.length);
      return size;
    }, growable: false);
  }

  Uint8List decodeFlac(
    _Box entry,
    _Box audio,
    _Box samples,
    List<int> sizes,
    int ivSize,
    Uint8List key,
  ) {
    // Windows Media Foundation accepts native FLAC. The same FLAC frames in
    // the official MP4 cannot be opened by its M4A reader. Preserve the codec's
    // STREAMINFO and frames byte for byte while removing the MP4 wrapper.
    final dfla = _single(children(entry), 'dfLa');
    final metadata = dfla.data + 4;
    _require(metadata + 38 <= dfla.end && _u32(dfla.data) == 0);
    _require(
      (bytes[metadata] & 0x7f) == 0 && (_u32(metadata) & 0xffffff) == 34,
    );
    for (var cursor = metadata; ;) {
      _require(cursor + 4 <= dfla.end);
      final header = _u32(cursor);
      cursor += 4 + (header & 0xffffff);
      if ((header & 0x80000000) != 0) {
        _require(cursor == dfla.end);
        break;
      }
    }
    final firstFrame = 4 + dfla.end - metadata;
    final result = Uint8List(firstFrame + audio.end - audio.data);
    result.setRange(0, 4, const [0x66, 0x4c, 0x61, 0x43]);
    result.setRange(4, firstFrame, bytes, metadata);
    result.setRange(firstFrame, result.length, bytes, audio.data);
    decodeSamples(result, samples, audio.data, firstFrame, sizes, ivSize, key);
    return result;
  }

  void decodeSamples(
    Uint8List output,
    _Box table,
    int audio,
    int destination,
    List<int> sizes,
    int ivSize,
    Uint8List key,
  ) {
    var at = table.data;
    _require(at + 8 <= table.end);
    final flags = _u32(at);
    _require((flags == 0 || flags == 2) && _u32(at + 4) == sizes.length);
    at += 8;
    final cipher = SICStreamCipher(AESEngine());
    final iv = Uint8List(16);
    final parameters = ParametersWithIV(KeyParameter(key), iv);
    for (final size in sizes) {
      _require(at + ivSize <= table.end);
      iv.setRange(0, ivSize, bytes, at);
      cipher.init(false, parameters);
      at += ivSize;
      var ranges = 0;
      if (flags == 2) {
        _require(at + 2 <= table.end);
        ranges = numbers.getUint16(at);
        at += 2;
      }
      if (ranges == 0) {
        cipher.processBytes(bytes, audio, size, output, destination);
      } else {
        _require(at + ranges * 6 <= table.end);
        var offset = 0;
        for (var i = 0; i < ranges; i++) {
          offset += numbers.getUint16(at);
          final length = _u32(at + 2);
          at += 6;
          _require(offset + length <= size);
          // Clear bytes do not advance the sample's CTR state.
          cipher.processBytes(
            bytes,
            audio + offset,
            length,
            output,
            destination + offset,
          );
          offset += length;
        }
        _require(offset == size);
      }
      audio += size;
      destination += size;
    }
    _require(at == table.end);
  }
}
