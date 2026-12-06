import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// Decode only the mono 8 kHz PCM16 format requested from the recorder. RIFF
/// chunks are walked instead of assuming every WAV has a 44-byte header.
Float32List neteaseFingerprintPcm(Uint8List wav) {
  final data = ByteData.sublistView(wav);
  if (wav.length < 12 ||
      ascii.decode(wav.sublist(0, 4), allowInvalid: true) != 'RIFF') {
    throw const FormatException('录音格式不正确');
  }
  int? offset, length;
  bool format = false;
  for (var at = 12; at + 8 <= wav.length;) {
    final kind = ascii.decode(wav.sublist(at, at + 4), allowInvalid: true);
    final size = data.getUint32(at + 4, Endian.little);
    if (at + 8 + size > wav.length) throw const FormatException('录音数据不完整');
    if (kind == 'fmt ' && size >= 16) {
      format =
          data.getUint16(at + 8, Endian.little) == 1 &&
          data.getUint16(at + 10, Endian.little) == 1 &&
          data.getUint32(at + 12, Endian.little) == 8000 &&
          data.getUint16(at + 22, Endian.little) == 16;
    }
    if (kind == 'data') {
      offset = at + 8;
      length = size;
      break;
    }
    at += 8 + size + (size % 2);
  }
  if (!format || offset == null || length == null || length < 16000) {
    throw const FormatException('请至少录制一秒声音');
  }
  final count = (length ~/ 2).clamp(0, 8000 * 8);
  return Float32List.fromList([
    for (var i = 0; i < count; i++)
      data.getInt16(offset + i * 2, Endian.little) / 32768,
  ]);
}

/// Runs the pinned local AFP in an isolated WebView. The shared recognition
/// page owns recording and cancellation. Only a fingerprint leaves this view.
class NeteaseRecognitionFingerprint {
  final controller = WebViewController();
  Future<void>? _ready;
  Completer<String>? _result;

  Future<void> _initialize() async {
    final ready = Completer<void>();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.addJavaScriptChannel(
      'FingerprintResult',
      onMessageReceived: (message) {
        final result = _result;
        if (result != null && !result.isCompleted) {
          result.complete(message.message);
        }
      },
    );
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onNavigationRequest: (request) =>
            request.url.startsWith('about:') || request.url.startsWith('data:')
            ? NavigationDecision.navigate
            : NavigationDecision.prevent,
        onPageFinished: (_) {
          if (!ready.isCompleted) ready.complete();
        },
      ),
    );
    final wasm = await rootBundle.loadString(
      'third_party/netease_protocol/afp/afp.wasm.js',
    );
    final runtime = await rootBundle.loadString(
      'third_party/netease_protocol/afp/afp.js',
    );
    await controller.loadHtmlString(
      '<!doctype html><html><head><meta name="viewport" content="width=device-width">'
      '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; '
      'script-src \'unsafe-inline\' \'unsafe-eval\' \'wasm-unsafe-eval\'; '
      'connect-src \'none\'"></head>'
      '<body><script>$wasm</script><script>$runtime</script></body></html>',
    );
    await ready.future.timeout(const Duration(seconds: 20));
  }

  Future<({String fingerprint, int seconds})?> generate(
    Uint8List wav,
    Future<void> abort,
  ) async {
    final pcm = neteaseFingerprintPcm(wav);
    final initialization = _ready ??= _initialize();
    final ready = await Future.any([
      initialization.then((_) => true),
      abort.then((_) => false),
    ]);
    if (!ready) return null;

    final bytes = Uint8List(pcm.length * 4);
    final view = ByteData.sublistView(bytes);
    for (var i = 0; i < pcm.length; i++) {
      view.setFloat32(i * 4, pcm[i], Endian.little);
    }
    final result = _result = Completer<String>();
    try {
      await controller.runJavaScript(
        '(() => {const s=atob("${base64Encode(bytes)}");'
        'const b=Uint8Array.from(s,c=>c.charCodeAt(0));'
        'GenerateFP(new Float32Array(b.buffer))'
        '.then(fp=>FingerprintResult.postMessage(fp))'
        '.catch(()=>FingerprintResult.postMessage("error:fp"));})();',
      );
      final fingerprint = await Future.any<String?>([
        result.future,
        abort.then((_) => null),
      ]).timeout(const Duration(seconds: 30));
      if (fingerprint == null) return null;
      if (fingerprint.isEmpty || fingerprint.startsWith('error:')) {
        throw const FormatException('声音指纹处理失败，请重试');
      }
      return (fingerprint: fingerprint, seconds: pcm.length ~/ 8000);
    } finally {
      _result = null;
    }
  }
}
