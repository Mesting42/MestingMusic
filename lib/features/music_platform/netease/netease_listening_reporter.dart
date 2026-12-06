import 'dart:async';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/audio/actual_listening_counter.dart';
import '../../../core/audio/playback_providers.dart';
import '../../../core/diagnostics/local_music_diagnostics.dart';
import '../../../core/persistence/app_preferences.dart';
import '../../../shared/models/track.dart';
import '../../downloads/audio_downloads.dart';
import 'netease_fallback.dart';
import 'netease_preview.dart';
import '../data/music_platform_api.dart';
import '../listening_sync/listening_sync_coordinator.dart';
import '../listening_sync/listening_sync_models.dart';
import '../listening_sync/listening_sync_store.dart';
import '../listening_sync/listening_sync_providers.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import 'netease_music_repository.dart';
import '../domain/membership_badge.dart';
import 'netease_footprint.dart';
import 'netease_listening_source.dart';
import 'netease_native_journal.dart';
import 'netease_recent_readback.dart';
import 'footprint/official_footprint.dart';

final neteaseFootprintProvider = FutureProvider.autoDispose<NeteaseFootprint?>((
  ref,
) async {
  if (!ref.watch(usesNeteaseProvider)) return null;
  return ref.watch(neteaseMusicRepositoryProvider).footprint();
}, retry: (_, _) => null);

/// Limit the monotonic counter at the verified entitlement deadline. A late
/// timer/state edge cannot charge time or speed changes after rights expired.
class _EntitledListeningClock implements ListeningClock {
  _EntitledListeningClock(this.source, int remainingMilliseconds)
    : deadline = source.elapsedMicroseconds + remainingMilliseconds * 1000;
  final ListeningClock source;
  final int deadline;
  @override
  int get elapsedMicroseconds => source.elapsedMicroseconds.clamp(0, deadline);
  @override
  DateTime get now => source.now;
}

/// A platform-specific reporter shares the monotonic counter and durable
/// journal, never Kugou's endpoints. Every playback instance sends at most one
/// scrobble; a process/network interruption becomes uncertain, not a blind retry.
class NeteaseListeningReporter with WidgetsBindingObserver {
  NeteaseListeningReporter({
    required this.feed,
    required this.music,
    required this.store,
    required this.current,
    ListeningClock? clock,
    this.observeLifecycle = true,
    this.automaticTimers = true,
    this.verifyLocalRecording,
  }) : clock = clock ?? MonotonicListeningClock(),
       owner = music.api.session?.identity.ownerId ?? '' {
    _subscriptions.add(feed.tracks.listen(_track));
    _subscriptions.add(
      feed.states.listen((state) {
        if (state.completed) {
          // A later ready/playing state can open a new instance for this song.
          _finish(endReason: 'playend');
          return;
        }
        _observePlayback(state);
      }),
    );
    _subscriptions.add(
      feed.seeks.listen((seeking) {
        // Decoder readiness can arrive before an awaited seek finishes. The
        // seek-end edge must retry opening, without counting the seek itself.
        if (seeking) {
          _counter?.update(seeking: true);
        } else if (!_awaitingState) {
          _observePlayback(feed.currentState);
        }
      }),
    );
    _subscriptions.add(
      feed.repeatBoundaries.listen((_) {
        _finish(endReason: 'playend');
        _track(feed.currentTrack, repeat: true);
        _observePlayback(feed.currentState);
      }),
    );
    if (observeLifecycle) WidgetsBinding.instance.addObserver(this);
    if (automaticTimers) {
      _timer = Timer.periodic(const Duration(seconds: 5), (_) => checkpoint());
    }
    _track(feed.currentTrack);
    _observePlayback(feed.currentState);
    _scheduleRecovery(verify: observeLifecycle);
  }
  final Future<bool> Function(Track)? verifyLocalRecording;
  final ListeningAudioFeed feed;
  final NeteaseMusicRepository music;
  final ListeningSyncStore store;
  final bool Function() current;
  final ListeningClock clock;
  final bool observeLifecycle, automaticTimers;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  Track? _song;
  ActualListeningCounter? _counter;
  String? _event;
  DateTime? _startedAt;
  Future<void> _writes = Future.value();
  Future<void>? _network;
  bool _uploadRequested = false, _readbackRequested = false;
  String? _readbackDay;
  bool _disposed = false;
  bool _awaitingState = false;
  int _serial = 0;
  int _trackGeneration = 0;
  String? _trackId;
  String? _trackOriginIdentity;
  String? _trackAudioAsset;
  Map<String, Object?>? _reportingGrant;
  DateTime? _lastEligibilityCheck;
  bool _grantCheckInFlight = false;
  final String owner;
  late final _recentReadback = NeteaseRecentReadback(
    music: music,
    store: store,
    owner: owner,
    clock: clock,
    current: () => !_disposed && current(),
  );

  Map<String, Object?> _transportFields(Track song, DateTime capturedAt) => {
    'protocolVersion': music.desktopLogEnabled
        ? neteaseDesktopLogVersion
        : music.nativeLogEnabled
        ? 3
        : 2,
    if (music.desktopLogEnabled || music.nativeLogEnabled)
      'eventlogtime': capturedAt.millisecondsSinceEpoch ~/ 1000,
    if (music.desktopLogEnabled) ...{
      'resourceTimeSeconds': song.duration.inSeconds,
      'downloaded': song.hasLocalAudio,
    },
  };

  /// Playback writes must survive a slow server response. Only local journal
  /// operations run in this lane. A committed row can then wake the sender.
  void _schedule(
    Future<void> Function() action, {
    bool upload = false,
    bool verify = false,
  }) {
    _writes = store
        .serializeNeteaseWrite(owner, () async {
          await action();
          _requestNetwork(upload: upload, verify: verify);
        })
        .catchError((Object _) {});
  }

  void _requestNetwork({bool upload = false, bool verify = false}) {
    if (!upload && !verify || !current()) return;
    _uploadRequested |= upload;
    _readbackRequested |= verify && !_disposed;
    if (_network != null) return;
    if (!_uploadRequested && !_readbackRequested) return;
    _network = store.serializeNeteaseNetwork(owner, _drainNetwork).whenComplete(
      () {
        _network = null;
        // A commit can arrive while the previous drain is completing.
        _requestNetwork(upload: _uploadRequested, verify: _readbackRequested);
      },
    );
  }

  Future<void> _drainNetwork() async {
    while (current() && (_uploadRequested || _readbackRequested)) {
      final upload = _uploadRequested, verify = _readbackRequested;
      _uploadRequested = _readbackRequested = false;
      try {
        if (upload) await _sendQueued();
        if (verify && !_disposed && current()) await _recentReadback.observe();
      } on Object {
        // The journal retains the last durable state. A later playback edge
        // can wake the sender without reissuing any uncertain write.
      }
    }
  }

  void _track(Track? track, {bool repeat = false}) {
    final official = officialNeteaseListeningOrigin(track);
    final incomingOrigin = official ?? track?.audioOrigin;
    if (_disposed ||
        (!repeat &&
            _trackId == track?.id &&
            _trackOriginIdentity == incomingOrigin?.identity &&
            _trackAudioAsset == track?.audioAsset)) {
      return;
    }
    _finish();
    ++_trackGeneration;
    _trackId = track?.id;
    _trackOriginIdentity = incomingOrigin?.identity;
    _trackAudioAsset = track?.audioAsset;
    _song = null;
    _reportingGrant = null;
    _lastEligibilityCheck = null;
    _grantCheckInFlight = false;
    _awaitingState = false;
    if (track == null) return;
    if (official != null) {
      _song = track;
      _awaitingState = true;
    } else {
      _requestLocalGrant(track);
    }
  }

  bool _eligibleThirdPartyTrack(Track track) =>
      track.source == TrackSource.netease &&
      track.hasLocalAudio &&
      track.isPlayable &&
      !track.isPreview &&
      !track.externalUrl.contains('/program?') &&
      RegExp(r'^netease_[1-9]\d*$').hasMatch(track.id) &&
      track.audioOrigin != null &&
      track.audioOrigin!.recordingId.isNotEmpty &&
      !track.audioOrigin!.isNetease;

  void _requestLocalGrant(Track track) {
    if (!_eligibleThirdPartyTrack(track) ||
        verifyLocalRecording == null ||
        _grantCheckInFlight ||
        !feed.currentState.playing ||
        !feed.currentState.ready ||
        (_lastEligibilityCheck != null &&
            clock.now.difference(_lastEligibilityCheck!) <
                const Duration(seconds: 30))) {
      return;
    }
    final generation = _trackGeneration;
    _lastEligibilityCheck = clock.now;
    _grantCheckInFlight = true;
    _schedule(() async {
      try {
        final membership = await music.currentMembership();
        if (neteaseMembershipTier(membership, clock.now) == null ||
            !await verifyLocalRecording!(track)) {
          return;
        }
        final response = await music.call('/song/url', {
          'id': NeteaseMusicRepository.songId(track.id),
          'level': 'standard',
        });
        final rows = NeteaseMusicRepository.rows(response['data']);
        final expectedId = NeteaseMusicRepository.songId(track.id);
        final row = rows
            .where((row) => '${row['id']}' == expectedId)
            .firstOrNull;
        if (row == null ||
            (row['code'] != null && '${row['code']}' != '200') ||
            neteaseResponseIsPreview(row, track.duration) ||
            neteaseMilliseconds(row['time']) <= 0 ||
            track.duration <= Duration.zero ||
            (neteaseMilliseconds(row['time']) - track.duration.inMilliseconds)
                    .abs() >
                3000) {
          return;
        }
        final uri = Uri.tryParse('${row['url'] ?? ''}');
        if (uri == null ||
            !{'http', 'https'}.contains(uri.scheme) ||
            uri.host.isEmpty) {
          return;
        }
        if (_disposed ||
            generation != _trackGeneration ||
            !current() ||
            neteaseMembershipTier(membership, clock.now) == null) {
          return;
        }
        final checked = clock.now.millisecondsSinceEpoch;
        final verified = NeteaseMembershipInfo.parse(membership, clock.now);
        final memberUntil = verified?.expiresAt?.millisecondsSinceEpoch ?? 0;
        // One current play keeps one start/play pair. A dated subscription and
        // exact full-song permission authorize this play; never manufacture an
        // extra startplay every minute merely to refresh a permission lease.
        // Unknown expiry is held; a new song/repeat re-reads all permissions.
        if (memberUntil <= checked) return;
        final until = memberUntil.clamp(checked + 1, checked + 86400000);
        _song = track;
        _reportingGrant = Map.unmodifiable({
          'version': 1,
          'kind': 'member-local-recording',
          'catalogId': track.id,
          'sourceIdentity': track.audioOrigin!.identity,
          'checkedAtMs': checked,
          'validUntilMs': until,
        });
        // The counter begins after all checks, excluding every earlier second.
        _observePlayback(feed.currentState);
      } on Object {
        // Membership, recording or copyright uncertainty holds this interval.
      } finally {
        if (generation == _trackGeneration) _grantCheckInFlight = false;
      }
    });
  }

  bool get _grantExpired =>
      _reportingGrant != null &&
      clock.now.millisecondsSinceEpoch >=
          (_reportingGrant!['validUntilMs'] as int);

  void _observePlayback(ListeningPlaybackSnapshot state) {
    if (_grantExpired) {
      _finish();
      _song = null;
      _reportingGrant = null;
    }
    final track = feed.currentTrack;
    if (_song == null && track != null) _requestLocalGrant(track);
    _awaitingState = false;
    _counter?.update(
      playing: state.playing,
      ready: state.ready,
      seeking: feed.isSeeking,
      speed: state.speed,
    );
    _startWhenReady(state);
  }

  void _startWhenReady(ListeningPlaybackSnapshot state) {
    final song = _song;
    if (_disposed ||
        _counter != null ||
        song == null ||
        state.completed ||
        !state.playing ||
        !state.ready ||
        !state.speed.isFinite ||
        state.speed <= 0 ||
        feed.isSeeking ||
        owner.isEmpty ||
        !current()) {
      return;
    }
    // Open only at the first audible observation, including when a completed
    // song resumes with identical metadata. No counter can charge pre-roll.
    final startedAt = clock.now;
    final songId = NeteaseMusicRepository.songId(song.id);
    final event =
        'netease-play:${startedAt.microsecondsSinceEpoch}:$songId:${(++_serial).toString().padLeft(10, '0')}';
    _startedAt = startedAt;
    _event = event;
    final grant = _reportingGrant;
    final measuredClock = grant == null
        ? clock
        : _EntitledListeningClock(
            clock,
            (grant['validUntilMs'] as int) - startedAt.millisecondsSinceEpoch,
          );
    _counter = ActualListeningCounter(measuredClock)
      ..update(playing: true, ready: true, speed: state.speed);
    final origin = song.audioOrigin;
    _schedule(() async {
      if (!current()) return;
      if (origin == null) return;
      await store.put(
        owner: owner,
        id: '$event:start',
        kind: music.desktopLogEnabled
            ? neteaseDesktopStartKind
            : neteaseStartKind,
        payload: {
          'id': songId,
          'audioOrigin': origin.toJson(),
          'reportingEligibility': ?grant,
          'title': song.title,
          'startlogtime': startedAt.millisecondsSinceEpoch ~/ 1000,
          'startedAtMs': startedAt.millisecondsSinceEpoch,
          ..._transportFields(song, startedAt),
        },
        now: startedAt,
        state: ListeningSyncState.queued,
      );
    }, upload: true);
  }

  void checkpoint() {
    if (_grantExpired || _song == null) _observePlayback(feed.currentState);
    final song = _song, event = _event, counter = _counter;
    final day = footprintDay(clock.now);
    final changedDay = _readbackDay != day;
    _readbackDay = day;
    if (song == null || event == null || counter == null) {
      if (changedDay && observeLifecycle) _requestNetwork(verify: true);
      return;
    }
    final heard = counter.sample();
    final mediaMs = counter.sampleMediaMilliseconds();
    final startedAt = _startedAt;
    final grant = _reportingGrant;
    final measuredAt = clock.now;
    _schedule(() async {
      await _save(
        event,
        song,
        heard,
        mediaMs,
        startedAt,
        reportingGrant: grant,
        measuredAt: measuredAt,
        close: false,
      );
    }, verify: true);
  }

  void _finish({String endReason = 'interrupt'}) {
    final song = _song, event = _event, counter = _counter;
    _counter = null;
    _event = null;
    if (song == null || event == null || counter == null) return;
    final heard = counter.sample();
    final mediaMs = counter.sampleMediaMilliseconds();
    final startedAt = _startedAt;
    final grant = _reportingGrant;
    _startedAt = null;
    final measuredAt = clock.now;
    _schedule(() async {
      await _save(
        event,
        song,
        heard,
        mediaMs,
        startedAt,
        reportingGrant: grant,
        measuredAt: measuredAt,
        endReason: endReason,
        close: true,
      );
    }, upload: true);
  }

  Future<void> _save(
    String event,
    Track song,
    int heard,
    int mediaMs,
    DateTime? startedAt, {
    // Kept positional in the call sites so each queued save captures the
    // timestamp and durations before a later track changes controller state.
    required bool close,
    required DateTime measuredAt,
    Map<String, Object?>? reportingGrant,
    String endReason = 'interrupt',
  }) async {
    if (heard < 1000 || startedAt == null) return;
    final origin = song.audioOrigin;
    if (origin == null) return;
    if (reportingGrant != null) {
      final maximum =
          (reportingGrant['validUntilMs'] as int) -
          startedAt.millisecondsSinceEpoch;
      if (maximum <= 0) return;
      if (heard > maximum) {
        mediaMs = (mediaMs * maximum / heard).floor();
        heard = maximum;
      }
    }
    final payload = <String, Object?>{
      'id': NeteaseMusicRepository.songId(song.id),
      'audioOrigin': origin.toJson(),
      'reportingEligibility': ?reportingGrant,
      'time': mediaMs ~/ 1000,
      'realtime': heard ~/ 1000,
      'startlogtime': startedAt.millisecondsSinceEpoch ~/ 1000,
      'startedAtMs': startedAt.millisecondsSinceEpoch,
      'measuredAtMs': measuredAt.millisecondsSinceEpoch,
      if (close) 'closedAtMs': measuredAt.millisecondsSinceEpoch,
      'mediaHeardMs': mediaMs,
      ..._transportFields(song, measuredAt),
      // New checkpoints retain an interruption fallback if the process ends.
      // A measured close replaces it with the actual completion reason. Old
      // rows are never rewritten merely to introduce this field.
      'endReason': endReason,
      'heardMs': heard,
      'sourceid': 0,
      'title': song.title,
    };
    final state = close ? ListeningSyncState.queued : ListeningSyncState.open;
    // A close must reach disk with its final duration and queue state together.
    // Never change an already closed or dispatched row with a late checkpoint.
    await store.database.transaction(() async {
      final row = await store.entry(owner, event);
      if (row == null) {
        await store.put(
          owner: owner,
          id: event,
          kind: music.desktopLogEnabled
              ? neteaseDesktopDurationKind
              : neteaseDurationKind,
          payload: payload,
          now: measuredAt,
          state: state,
        );
      } else if (row.state == ListeningSyncState.open) {
        await store.change(
          row,
          state,
          measuredAt,
          expected: ListeningSyncState.open,
          payload: payload,
        );
      }
    });
  }

  void _scheduleRecovery({bool verify = false}) {
    final active = _event;
    _schedule(() => _recover(active), upload: true, verify: verify);
  }

  Future<void> _recover(String? active) async {
    if (!current()) return;
    final rows = await store.entries(
      owner,
      kinds: neteaseListeningKinds,
      states: {ListeningSyncState.open},
    );
    for (final row in rows) {
      if (!current()) return;
      if (!canSendNeteaseListeningRecord(
        row.payload,
        nativeLogEnabled: music.nativeLogEnabled,
        desktopLogEnabled: music.desktopLogEnabled,
      )) {
        continue;
      }
      if (row.id != active) {
        await store.change(
          row,
          ListeningSyncState.queued,
          clock.now,
          expected: ListeningSyncState.open,
        );
      }
    }
  }

  Future<void> _sendQueued() async {
    final rows = await store.entries(
      owner,
      kinds: neteaseListeningKinds,
      states: {ListeningSyncState.queued},
    );
    int queuedAt(ListeningSyncEntry row) {
      final captured = row.number(
        neteaseStartKinds.contains(row.kind) ? 'startedAtMs' : 'measuredAtMs',
      );
      return captured > 0 ? captured : row.createdAt.millisecondsSinceEpoch;
    }

    // The database date column has second resolution. Keep starts before
    // duration events on a tie, including old rows with no capture timestamp.
    rows.sort((a, b) {
      final byTime = queuedAt(a).compareTo(queuedAt(b));
      if (byTime != 0) return byTime;
      final byKind = (neteaseStartKinds.contains(b.kind) ? 1 : 0).compareTo(
        neteaseStartKinds.contains(a.kind) ? 1 : 0,
      );
      return byKind != 0 ? byKind : a.id.compareTo(b.id);
    });
    for (final pending in rows) {
      if (!current()) return;
      var row = pending;
      if (!canSendNeteaseListeningRecord(
        row.payload,
        nativeLogEnabled: music.nativeLogEnabled,
        desktopLogEnabled: music.desktopLogEnabled,
      )) {
        continue;
      }
      final started = neteaseStartKinds.contains(row.kind);
      final desktop = isNeteaseDesktopListeningKind(row.kind);
      if (desktop && !started) {
        // PLD can follow only a confirmed PLV from the same play. A failed
        // or uncertain start cannot be replayed just to unlock the duration.
        final start = await store.entry(owner, '${row.id}:start');
        if (start?.kind != neteaseDesktopStartKind ||
            start?.state != ListeningSyncState.accepted) {
          if (start?.state != ListeningSyncState.queued) {
            await store.change(
              row,
              ListeningSyncState.interrupted,
              clock.now,
              expected: ListeningSyncState.queued,
              payload: {
                ...row.payload,
                'reportTransport': neteaseDesktopLogTransport,
                'blockedByStartReceipt': true,
              },
            );
          }
          continue;
        }
      }
      final native = row.number('protocolVersion') == 3;
      final useLogFile = desktop || native;
      final transport = desktop
          ? neteaseDesktopLogTransport
          : native
          ? 'android-bi-v3'
          : 'weblog';
      final dispatchedAt = clock.now;
      final dispatchMetadata = {
        'dispatchedAtMs': dispatchedAt.millisecondsSinceEpoch,
        'reportTransport': transport,
      };
      final sentPayload = {...row.payload, ...dispatchMetadata};
      if (useLogFile) {
        final claimed = await claimNeteaseNativeLog(
          store,
          row,
          dispatchedAt,
          dispatchMetadata: dispatchMetadata,
        );
        if (claimed == null) continue;
        row = claimed;
      } else if (!await store.change(
        row,
        ListeningSyncState.dispatched,
        dispatchedAt,
        expected: ListeningSyncState.queued,
        payload: sentPayload,
      )) {
        continue;
      }
      if (!current()) {
        // No transport was invoked after this claim, so a later session may
        // safely send the row under the original owner.
        await store.change(
          row,
          ListeningSyncState.queued,
          clock.now,
          expected: ListeningSyncState.dispatched,
          payload: pending.payload,
        );
        return;
      }
      final mediaSeconds = row.number('time');
      final realSeconds = row.payload.containsKey('realtime')
          ? row.number('realtime')
          : row.number('heardMs') > 0
          ? row.number('heardMs') ~/ 1000
          : mediaSeconds;
      var outcome = ListeningSyncState.accepted;
      int? businessCode;
      try {
        final epoch = RegExp(r'^netease-play:(\d+):').firstMatch(row.id);
        final originalStart = row.number('startlogtime') > 0
            ? DateTime.fromMillisecondsSinceEpoch(
                row.number('startlogtime') * 1000,
              )
            : epoch != null
            ? DateTime.fromMicrosecondsSinceEpoch(int.parse(epoch[1]!))
            : row.createdAt;
        final response = await music.reportPlayback(
          id: '${row.payload['id']}',
          started: started,
          seconds: mediaSeconds,
          sourceId: '${row.payload['sourceid'] ?? 0}',
          realSeconds: realSeconds,
          startedAt: originalStart,
          nativeSequence: useLogFile ? row.number('nativeSequence') : null,
          eventTime: useLogFile
              ? DateTime.fromMillisecondsSinceEpoch(
                  row.number('eventlogtime') * 1000,
                )
              : null,
          // Legacy weblog rows were sent as playend. Preserve their old wire
          // contract rather than inventing a previously unrecorded reason.
          endReason: row.text('endReason').isNotEmpty
              ? row.text('endReason')
              : useLogFile
              ? 'interrupt'
              : 'playend',
          desktop: desktop,
          durationSeconds: row.number('resourceTimeSeconds'),
          downloaded: row.payload['downloaded'] == true,
        );
        businessCode = int.tryParse('${response['code']}');
      } catch (e) {
        outcome = e is MusicPlatformException && e.code.isNotEmpty
            ? ListeningSyncState.rejected
            : ListeningSyncState.unknown;
        businessCode = e is MusicPlatformException
            ? int.tryParse(e.code)
            : null;
      }
      final outcomeAt = clock.now;
      await store.change(
        row,
        outcome,
        outcomeAt,
        expected: ListeningSyncState.dispatched,
        payload: {
          ...(useLogFile ? row.payload : sentPayload),
          'outcomeAtMs': outcomeAt.millisecondsSinceEpoch,
          'reportBusinessCode': ?businessCode,
        },
      );
      _traceSubmit(
        started: started,
        mediaSeconds: mediaSeconds,
        realSeconds: realSeconds,
        outcome: outcome,
        businessCode: businessCode,
        transport: transport,
      );
    }
  }

  /// Diagnostic builds emit measured durations and normalized outcomes only.
  /// Never pass journal/account identifiers or transport objects to the logger.
  void _traceSubmit({
    required bool started,
    required int mediaSeconds,
    required int realSeconds,
    required ListeningSyncState outcome,
    int? businessCode,
    required String transport,
  }) {
    if (!LocalMusicDiagnostics.enabled) return;
    try {
      LocalMusicDiagnostics.record('netease.playback_submit', {
        'started': started,
        'mediaSeconds': mediaSeconds,
        'realtimeSeconds': realSeconds,
        'transport': transport,
        'outcome': outcome.name,
        'businessCode': ?businessCode,
      });
    } catch (_) {
      // Best-effort diagnostics must never change a journal/send outcome.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (_song == null) _lastEligibilityCheck = null;
      _requestNetwork(verify: true);
    }
    checkpoint();
  }

  Future<void> settle() async {
    while (true) {
      final writes = _writes;
      await writes;
      await _network;
      if (identical(_writes, writes) && _network == null) return;
    }
  }

  /// Only journal rows known never to have been dispatched are eligible.
  /// Accepted/rejected/unknown rows and date-only daily aggregates are not
  /// converted into new events. The active track stays open until it ends.
  Future<void> recoverPending() {
    _scheduleRecovery();
    return settle();
  }

  void dispose() {
    _finish();
    _disposed = true;
    _timer?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    if (observeLifecycle) WidgetsBinding.instance.removeObserver(this);
  }
}

final neteaseListeningEnabledProvider =
    NotifierProvider<NeteaseListeningSetting, bool>(
      NeteaseListeningSetting.new,
    );

class NeteaseListeningSetting extends Notifier<bool> {
  @override
  bool build() =>
      ref
          .watch(sharedPreferencesProvider)
          .getBool('netease_listening_reporting_v1') ??
      true;
  Future<void> setEnabled(bool value) async {
    if (!await ref
        .read(sharedPreferencesProvider)
        .setBool('netease_listening_reporting_v1', value)) {
      throw const MusicPlatformException('播放同步设置未保存');
    }
    state = value;
  }
}

final neteaseListeningReporterProvider = Provider<NeteaseListeningReporter?>((
  ref,
) {
  ref.watch(
    platformAccountProvider.select((a) => (a.value?.ownerId, a.value?.token)),
  );
  final account = ref.read(platformAccountProvider).value;
  if (!ref.watch(usesNeteaseProvider) ||
      account == null ||
      !ref.watch(neteaseListeningEnabledProvider)) {
    return null;
  }
  ref.watch(neteaseMusicRepositoryProvider.select((m) => m.credential));
  final music = ref.read(neteaseMusicRepositoryProvider);
  final reporter = NeteaseListeningReporter(
    feed: HandlerListeningAudioFeed(
      ref.watch(audioHandlerProvider),
      committedSources: true,
    ),
    music: music,
    store: ref.watch(platformListeningSyncStoreProvider),
    verifyLocalRecording: (track) async {
      if (!ref.mounted || !track.hasLocalAudio) return false;
      final manager = ref.read(audioDownloadManagerProvider);
      await manager.whenRestored;
      if (!ref.mounted) return false;
      final saved = manager
          .completedFor(account.ownerId, track)
          .any(
            (task) =>
                task.uri == track.audioAsset &&
                task.track.audioOrigin == track.audioOrigin,
          );
      if (!saved) return false;
      return ref
          .read(neteaseFallbackResolverProvider)
          .verifySavedRecording(track);
    },
    current: () =>
        ref.mounted &&
        ref.read(usesNeteaseProvider) &&
        ref.read(neteaseListeningEnabledProvider) &&
        ref.read(platformAccountProvider).value?.ownerId == account.ownerId &&
        ref.read(platformAccountProvider).value?.token == account.token,
  );
  ref.onDispose(reporter.dispose);
  return reporter;
});

typedef NeteaseListeningSummary = ({
  int accepted,
  int confirmed,
  int uncertain,
  int pendingSeconds,
  int held,
});

final neteaseListeningSummaryProvider =
    StreamProvider.autoDispose<NeteaseListeningSummary>((ref) {
      final account = ref.watch(platformAccountProvider).value;
      if (!ref.watch(usesNeteaseProvider) || account == null) {
        return const Stream.empty();
      }
      final music = ref.watch(neteaseMusicRepositoryProvider);
      return ref
          .watch(platformListeningSyncStoreProvider)
          .watchNeteaseTotals(account.ownerId)
          .map((rows) {
            var accepted = 0, confirmed = 0, uncertain = 0;
            var pendingSeconds = 0, held = 0;
            for (final row in rows) {
              if (row.state == ListeningSyncState.accepted.name) {
                accepted += row.count;
              }
              final started = neteaseStartKinds.contains(row.kind);
              if (started && row.confirmed) {
                confirmed += row.count;
              }
              if (row.state == ListeningSyncState.dispatched.name ||
                  row.state == ListeningSyncState.unknown.name) {
                uncertain += row.count;
              }
              if (row.state != ListeningSyncState.open.name &&
                  row.state != ListeningSyncState.queued.name) {
                continue;
              }
              if ((!row.officialOrigin && !row.memberLocalOrigin) ||
                  (!music.nativeLogEnabled && row.native) ||
                  (!music.desktopLogEnabled &&
                      isNeteaseDesktopListeningKind(row.kind))) {
                held += row.count;
              } else if (!started) {
                pendingSeconds += row.seconds;
              }
            }
            return (
              accepted: accepted,
              confirmed: confirmed,
              uncertain: uncertain,
              pendingSeconds: pendingSeconds,
              held: held,
            );
          })
          .distinct();
    });
