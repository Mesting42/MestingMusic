import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../domain/platform_session.dart';

/// Native requests that read the current login token use the short token when
/// the server issued BI material. Older retained sessions keep their token.
String kugouNativeToken(PlatformSession owner, int seconds) {
  final auth = owner.kugouBiCredential;
  if (auth == null) return owner.kugouOfficialToken;
  return KugouShortToken.calculate(
    longToken: auth.longToken,
    totpKey: auth.totpKey,
    serverTimeSeconds: seconds,
  );
}

/// Cooldown and account ownership are enforced by the caller. This codec only
/// combines credentials issued by Kugou with an authenticated server clock.
abstract final class KugouShortToken {
  static const _base32Alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  static const _base62Alphabet =
      '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';

  static bool supports(String longToken, String totpKey) {
    // BI's one-byte token length leaves room for at most 160 raw token bytes.
    if (longToken.length > 320 ||
        longToken.length.isOdd ||
        !RegExp(r'^[0-9a-fA-F]+$').hasMatch(longToken)) {
      return false;
    }
    return _decodeKey(totpKey) != null;
  }

  static String calculate({
    required String longToken,
    required String totpKey,
    required int serverTimeSeconds,
  }) {
    if (!supports(longToken, totpKey) ||
        serverTimeSeconds <= 0 ||
        serverTimeSeconds > 0xffffffff) {
      throw const FormatException('Invalid Kugou short-token material');
    }

    final tokenBytes = Uint8List.fromList([
      for (var i = 0; i < longToken.length; i += 2)
        int.parse(longToken.substring(i, i + 2), radix: 16),
    ]);
    // The client uses a 30-second SHA-1 OTP, followed by SHA-256 keyed with
    // the original text key. Its Base32 normalization only applies to OTP.
    final otpKey = _decodeKey(totpKey)!;
    final counter = ByteData(8)..setUint64(0, serverTimeSeconds ~/ 30);
    final otpMac = Hmac(
      sha1,
      otpKey,
    ).convert(counter.buffer.asUint8List()).bytes;
    final offset = otpMac.last & 15;
    final otp =
        (ByteData.sublistView(Uint8List.fromList(otpMac)).getUint32(offset) &
            0x7fffffff) %
        1000000;

    final signedSuffix = ByteData(8)
      ..setUint32(0, otp)
      ..setUint32(4, serverTimeSeconds);
    final signature = Hmac(
      sha256,
      utf8.encode(totpKey),
    ).convert([...tokenBytes, ...signedSuffix.buffer.asUint8List()]).bytes;
    final framed = Uint8List(tokenBytes.length + 8);
    framed.setAll(0, tokenBytes);
    final suffix = ByteData.sublistView(framed, tokenBytes.length);
    suffix.setUint16(0, otp & 0xffff);
    suffix.setUint32(2, serverTimeSeconds);
    suffix.setUint8(6, signature.first);
    suffix.setUint8(7, signature.last);

    // Protocol version 2 encodes each 4-byte group as six base62 characters.
    // The final group is zero padded on the right before conversion.
    final encoded = StringBuffer('2');
    final digits = Uint8List(6);
    for (var start = 0; start < framed.length; start += 4) {
      var word = 0;
      for (var i = 0; i < 4; i++) {
        word =
            (word << 8) | (start + i < framed.length ? framed[start + i] : 0);
      }
      for (var index = digits.length - 1; index >= 0; index--) {
        digits[index] = _base62Alphabet.codeUnitAt(word % 62);
        word ~/= 62;
      }
      encoded.write(String.fromCharCodes(digits));
    }
    return encoded.toString();
  }

  static Uint8List? _decodeKey(String key) {
    if (key.isEmpty || key.length > 128) return null;
    final bytes = Uint8List(20);
    var written = 0;
    var buffer = 0;
    var bits = 0;
    for (final char in key.toUpperCase().codeUnits) {
      // The shipped Base32 decoder accepts the same common typing aliases.
      final normalized = switch (char) {
        48 => 79, // 0 → O
        49 => 76, // 1 → L
        56 => 66, // 8 → B
        _ => char,
      };
      if (const {9, 10, 13, 32, 45}.contains(normalized)) continue;
      final digit = _base32Alphabet.indexOf(String.fromCharCode(normalized));
      if (digit < 0) return null;
      buffer = (buffer << 5) | digit;
      bits += 5;
      if (bits >= 8) {
        bits -= 8;
        if (written < bytes.length) bytes[written++] = buffer >> bits;
        buffer &= (1 << bits) - 1;
      }
    }
    return written == 0 ? null : bytes;
  }
}
