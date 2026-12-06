/// Public transport identity, independent from the library's recording ID.
/// No signed URL or credential belongs here: this value travels with history.
class AudioOrigin {
  const AudioOrigin(
    this.adapter,
    this.recordingId, {
    this.mediaHash = '',
    this.albumRecordingId = '',
    this.encoding = '',
  });
  final String adapter;
  final String recordingId;
  // Public identifiers returned by the resolved transport. An alternate
  // encoding can have a different hash while belonging to the same song.
  final String mediaHash;
  final String albumRecordingId;
  final String encoding;
  static const av3a = 'av3a';
  static const qishui = '汽水官方';
  static const netease = '网易云官方';
  static const kugou = '酷狗概念版';
  bool get isNetease => adapter == netease;
  bool get isKugou =>
      adapter == kugou || adapter == '酷狗概念版账号' || adapter == '酷狗公开音源';
  String get identity => '$adapter|$recordingId';
  Map<String, String> toJson() => {
    'adapter': adapter,
    'recordingId': recordingId,
    if (mediaHash.isNotEmpty) 'mediaHash': mediaHash,
    if (albumRecordingId.isNotEmpty) 'albumRecordingId': albumRecordingId,
    if (encoding.isNotEmpty) 'encoding': encoding,
  };
  static AudioOrigin? fromJson(Object? value) {
    if (value is! Map ||
        value['adapter'] is! String ||
        (value['adapter'] as String).isEmpty) {
      return null;
    }
    return AudioOrigin(
      value['adapter'] as String,
      '${value['recordingId'] ?? ''}',
      mediaHash: '${value['mediaHash'] ?? ''}',
      albumRecordingId: '${value['albumRecordingId'] ?? ''}',
      encoding: '${value['encoding'] ?? ''}',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is AudioOrigin && identity == other.identity;
  @override
  int get hashCode => identity.hashCode;
}
