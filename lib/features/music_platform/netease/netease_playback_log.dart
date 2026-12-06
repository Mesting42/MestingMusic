/// Playback-log fields established by the official Android core music path.
/// `time` follows playback speed; `realtime` measures audible wall time. Neither
/// includes seeking/buffering. Original dates must come from the saved event,
/// never from the retry date or a monthly aggregate.
Map<String, Object?> neteasePlaybackLog({
  required String id,
  required bool started,
  required int mediaSeconds,
  required int realSeconds,
  required DateTime startedAt,
  String sourceId = '0',
  String endReason = 'playend',
}) {
  if (!RegExp(r'^\d+$').hasMatch(id) || mediaSeconds < 0 || realSeconds < 0) {
    throw ArgumentError('Invalid measured playback event');
  }
  return {
    'action': started ? 'startplay' : 'play',
    'json': {
      'id': id,
      'type': 'song',
      'mainsite': '1',
      'mainsiteWeb': '1',
      'content': 'id=$sourceId',
      'startlogtime': startedAt.millisecondsSinceEpoch ~/ 1000,
      if (!started) ...{
        'time': mediaSeconds,
        'realtime': realSeconds,
        // The reporter owns the measured boundary; the transport builder must
        // not convert interruptions into completed plays. The default preserves
        // the contract of older queued rows that did not save a reason.
        'end': endReason,
        'wifi': 0,
        'download': 0,
        'source': 'list',
        'sourceId': sourceId,
      },
    },
  };
}

/// Desktop NCBL events follow the Enhanced PLV/PLD format. Keep measured
/// fields from the journal and omit navigation, quality and effect metadata
/// that the resolver did not establish for this play.
Map<String, Object?> neteaseDesktopPlaybackLog({
  required String id,
  required bool started,
  required int mediaSeconds,
  required int realSeconds,
  required int durationSeconds,
  required DateTime startedAt,
  required String sourceId,
  required bool downloaded,
  required String endReason,
}) {
  if (!RegExp(r'^[1-9]\d*$').hasMatch(id) ||
      mediaSeconds < 0 ||
      realSeconds < 0 ||
      durationSeconds < 0) {
    throw ArgumentError('Invalid measured desktop playback event');
  }
  return {
    'action': started ? '_plv' : '_pld',
    'json': {
      'id': id,
      'type': 'song',
      'source': 'list',
      'sourceId': sourceId == '0' || sourceId.isEmpty ? id : sourceId,
      'sourcetype': 'track',
      'download': downloaded ? 1 : 0,
      'startlogtime': startedAt.millisecondsSinceEpoch ~/ 1000,
      if (durationSeconds > 0) 'resource_time': durationSeconds,
      if (!started) ...{
        'time': mediaSeconds,
        'realtime': realSeconds,
        'end': endReason,
      },
    },
  };
}
