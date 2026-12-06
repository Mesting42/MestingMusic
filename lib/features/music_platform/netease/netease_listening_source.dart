import '../../../shared/models/track.dart';

// Separate journal kinds prevent an older app from sending desktop rows as
// weblog or Android BI after a rollback. Both pairs share the display totals.
const neteaseStartKind = 'netease-startplay';
const neteaseDurationKind = 'netease-scrobble';
const neteaseDesktopStartKind = 'netease-desktop-plv';
const neteaseDesktopDurationKind = 'netease-desktop-pld';
const neteaseStartKinds = {neteaseStartKind, neteaseDesktopStartKind};
const neteaseListeningKinds = {
  ...neteaseStartKinds,
  neteaseDurationKind,
  neteaseDesktopDurationKind,
};
const neteaseDesktopLogVersion = 4;
const neteaseDesktopLogTransport = 'desktop-ncbl-v3';

bool isNeteaseDesktopListeningKind(String kind) =>
    kind == neteaseDesktopStartKind || kind == neteaseDesktopDurationKind;

final _neteaseRecording = RegExp(r'^netease_[1-9]\d*$');

bool _matchesRecording(String id, AudioOrigin? origin) =>
    origin?.isNetease == true &&
    origin!.recordingId == id &&
    _neteaseRecording.hasMatch(id);

/// A catalogue ID also survives fallback resolution. The resolved adapter and
/// its recording ID are the evidence that this specific audio is official.
AudioOrigin? officialNeteaseListeningOrigin(Track? track) {
  if (track == null ||
      track.source != TrackSource.netease ||
      !track.isPlayable ||
      track.externalUrl.contains('/program?')) {
    return null;
  }
  final origin = track.audioOrigin;
  return _matchesRecording(track.id, origin) ? origin : null;
}

/// Recovery uses the origin captured during playback. The currently selected
/// adapter and cached metadata cannot establish where an old interval played.
bool hasOfficialNeteaseListeningOrigin(Map<String, Object?> payload) =>
    _matchesRecording(
      'netease_${payload['id']}',
      AudioOrigin.fromJson(payload['audioOrigin']),
    );

/// A disabled experimental transport must not drain its old rows through
/// either endpoint. Both those rows and rows without proof stay in the journal.
bool canSendNeteaseListeningRecord(
  Map<String, Object?> payload, {
  required bool nativeLogEnabled,
  bool desktopLogEnabled = false,
}) {
  final transportEnabled = switch (int.tryParse(
    '${payload['protocolVersion']}',
  )) {
    neteaseDesktopLogVersion => desktopLogEnabled,
    3 => nativeLogEnabled,
    _ => true,
  };
  return transportEnabled &&
      (hasOfficialNeteaseListeningOrigin(payload) ||
          hasMemberLocalListeningGrant(payload));
}

/// A grant describes permission for this new measured interval; it never
/// rewrites the real audioOrigin, nor upgrades pre-existing journal records.
bool hasMemberLocalListeningGrant(Map<String, Object?> payload) {
  final raw = payload['reportingEligibility'];
  final origin = AudioOrigin.fromJson(payload['audioOrigin']);
  if (raw is! Map ||
      raw['version'] != 1 ||
      raw['kind'] != 'member-local-recording' ||
      origin == null ||
      origin.isNetease ||
      origin.recordingId.isEmpty ||
      raw['sourceIdentity'] != origin.identity ||
      raw['catalogId'] != 'netease_${payload['id']}' ||
      !_neteaseRecording.hasMatch('${raw['catalogId']}')) {
    return false;
  }
  int number(Object? value) => int.tryParse('$value') ?? 0;
  final checked = number(raw['checkedAtMs']),
      until = number(raw['validUntilMs']);
  final start = number(payload['startlogtime']) * 1000;
  final heard = number(payload['heardMs']);
  return checked > 0 &&
      until > checked &&
      until - checked <= 86400000 &&
      start + 999 >= checked &&
      start < until &&
      heard >= 0 &&
      start + heard <= until + 999;
}
