import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:jni/jni.dart';

/// Uses the Android runtime's SHA-256 provider on the receive isolate.
final class AppUpgradeAndroidPieceHash {
  bool _unavailable = false;

  /// Leave the Dart verifier in charge for the rest of this store's lifetime
  /// if the host cannot use the provider.
  String? tryDigest(Uint8List bytes) {
    if (_unavailable) return null;
    try {
      return digest(bytes);
    } catch (error) {
      if (error is JThrowable) error.release();
      _unavailable = true;
      return null;
    }
  }

  static final _messageDigest = JClass.forName('java/security/MessageDigest');
  static final _getInstance = _messageDigest.staticMethodId(
    'getInstance',
    '(Ljava/lang/String;)Ljava/security/MessageDigest;',
  );
  static final _digest = _messageDigest.instanceMethodId('digest', '([B)[B');

  static String digest(Uint8List bytes) => using((arena) {
    // JByteArray checks for an attached VM before any JNI class lookup.
    final input = JByteArray(bytes.length)..releasedBy(arena);
    final algorithm = 'SHA-256'.toJString()..releasedBy(arena);
    final engine = _getInstance(_messageDigest, JObject.type, [algorithm])
      ..releasedBy(arena);
    if (bytes.isNotEmpty) {
      input.setRange(0, bytes.length, Int8List.sublistView(bytes));
    }
    final hash = _digest(engine, JByteArray.type, [input])..releasedBy(arena);
    if (hash.length != 32) throw StateError('Invalid SHA-256 digest length');
    final signed = hash.getRange(0, 32, allocator: arena);
    return Digest(Uint8List.sublistView(signed)).toString();
  });
}
