/// Compatibility settings for the three advanced Android streaming tiers.
/// The signed NetEase 9.6.15 client builds this route in vk0.a.c. Account
/// authorization stays with the server and the existing authenticated session.
abstract final class NeteaseAndroidPlaybackProtocol {
  static const urlPath = '/api/song/enhance/player/url/v1';
  static const appVersion = '9.6.15';
  static const versionCode = '9006015';
  static const userAgent =
      'NeteaseMusic/9.6.15.261027102340(9006015); Dalvik/2.1.0';

  static const masterPrivilege = 0x10000;
  static const immersivePrivilege = 0x40000;
  static const vividPrivilege = 0x200000;

  static bool handlesLevel(Object? level) =>
      const {'jymaster', 'sky', 'vivid'}.contains(level);

  static Map<String, Object?> qualityParameters(String level) => {
    'level': level,
    // The official ordinary streaming path negotiates AAC. The service can
    // still return another actual format for a requested lossless tier.
    'encodeType': handlesLevel(level) ? 'aac' : 'flac',
    if (handlesLevel(level)) ...{'trialMode': 1, 'faql': 0},
    if (level == 'sky') ...{'immerseType': 'c51', 'degradeImmerseType': 'ste'},
  };

  /// Audio Vivid's AVS3-P3 bitstream needs its own decoder and renderer.
  static bool requiresAv3aDecoder(Object? type, Uri uri) {
    final format = '${type ?? ''}'.trim().toLowerCase();
    return const {'av3a', 'audio/av3a', 'avs3a', 'avs3-p3'}.contains(format) ||
        uri.path.toLowerCase().endsWith('.av3a');
  }
}
