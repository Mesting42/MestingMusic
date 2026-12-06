/// Ordinary 203 and older Uikit 803 messages use a voice file on Kugou BSS.
class KugouVoiceMessage {
  const KugouVoiceMessage._(this.uri, this.seconds);

  final Uri uri;
  final int seconds;

  static const type = 203;
  static const uikitType = 803;
  static const maxSeconds = 60;
  static bool isVoiceType(int? value) => value == type || value == uikitType;

  static KugouVoiceMessage? fromPayload(Object? url, Object? duration) {
    final seconds = int.tryParse('${duration ?? ''}');
    final uri = url is String && url.length <= 1024 ? Uri.tryParse(url) : null;
    if (seconds == null ||
        seconds < 1 ||
        seconds > maxSeconds ||
        uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        !const {
          'voicemsg.bssdlbig.kugou.com',
          'voicemsgbssdlbig.kugou.com',
        }.contains(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasPort ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.pathSegments.length != 1 ||
        !RegExp(
          r'^[A-Za-z0-9_-]+(?:\.[A-Za-z0-9]+)?$',
        ).hasMatch(uri.pathSegments.single)) {
      return null;
    }
    // The legacy dotted host is issued in messages. The corresponding CDN
    // host with a valid HTTPS certificate uses the bucket as a prefix.
    return KugouVoiceMessage._(
      uri.replace(scheme: 'https', host: 'voicemsgbssdlbig.kugou.com'),
      seconds,
    );
  }
}
