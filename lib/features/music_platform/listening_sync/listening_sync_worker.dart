import 'dart:async';

import '../../../core/network/music_network_diagnostics.dart';
import '../domain/platform_session.dart';
import '../data/kugou_v4_grade_repository.dart';
import 'listening_daily_readback.dart';
import 'listening_sync_models.dart';
import 'listening_sync_repository.dart';
import 'listening_sync_store.dart';
import 'kugou_playback_trace.dart';

/// One account's non-blocking journal drain. Playback and measurement never
/// await a network request. Ambiguous writes only receive read-back attempts.
class ListeningSyncWorker {
  ListeningSyncWorker({
    required this.store,
    required this.gateway,
    required this.identity,
    required this.currentIdentity,
    this.officialDayReader,
    this.standardGradeGateway,
    this.playbackTraceGateway,
    DateTime Function()? now,
    int Function()? monotonicMilliseconds,
  }) : now = now ?? DateTime.now,
       monotonicMilliseconds =
           monotonicMilliseconds ?? (() => PlaybackMonotonicClock.nowMs);
  final ListeningSyncStore store;
  final ListeningPlatformGateway gateway;
  final PlatformSession identity;
  final PlatformSession? Function() currentIdentity;
  final OfficialListeningDayReader? officialDayReader;
  final KugouStandardGradeGateway? standardGradeGateway;
  final KugouPlaybackTraceGateway? playbackTraceGateway;
  final DateTime Function() now;
  final int Function() monotonicMilliseconds;
  final Set<String> _liveSegments = {};
  final Set<String> _measuredSegments = {};
  bool _disposed = false, _flushing = false, _flushAgain = false;
  Future<void>? _eventDrain;
  Future<void>? _preparing;
  bool _eventsPending = false;
  String get owner => 'kugou:${identity.userId}';
  bool get current =>
      !_disposed &&
      currentIdentity()?.platform == MusicPlatform.kugou &&
      currentIdentity()?.userId == identity.userId &&
      currentIdentity()?.token == identity.token &&
      currentIdentity()?.kugouStandardToken == identity.kugouStandardToken &&
      currentIdentity()?.kugouBiCredential == identity.kugouBiCredential;

  late final ListeningDailyReadback? _officialDays = officialDayReader == null
      ? null
      : ListeningDailyReadback(
          store: store,
          reader: officialDayReader!,
          identity: identity,
          isCurrent: () => current,
          now: now,
        );

  void registerLiveSegment(String id) {
    _liveSegments.add(id);
    _measuredSegments.add(id);
  }

  void dispose() => _disposed = true;

  Future<void> verifyPending() async {
    if (!current) return;
    if (_flushing) {
      // An explicit statistics refresh can join an active official read without
      // racing or repeating the upload journal drain already in progress.
      await _officialDays?.observe(force: true);
      return;
    }
    _flushing = true;
    try {
      await _attempt(() => _history(allowWrites: false));
      if (current) await _attempt(() => _grade(allowWrites: false));
      if (current) await _attempt(() => _standardGrade(allowWrites: false));
      if (current) {
        await _attempt(() async {
          await _officialDays?.observe(force: true);
        });
      }
    } on Object {
      // Keep the last confirmed journal state if official read-back fails.
    } finally {
      _flushing = false;
      if (_flushAgain && current) unawaited(flush());
    }
  }

  Future<void> _attempt(Future<void> Function() operation) async {
    try {
      await operation();
    } on Object {
      // Each independent upstream chain keeps its own journal status. An
      // unavailable history read must not block a valid duration read/write.
    }
  }

  Future<void> flush() async {
    if (!current) return;
    final events = _flushLiveEvents();
    if (_flushing) {
      _flushAgain = true;
      return;
    }
    _flushing = true;
    try {
      // At most one coalesced follow-up. New audio edges cannot create a busy
      // retry loop against an unavailable platform.
      for (var pass = 0; pass < 2; pass++) {
        _flushAgain = false;
        await _prepareGateway();
        if (!current) return;
        // Statistics run alongside the upload chains so a slow report page
        // cannot make a live CSCC start/end event stale. This is an independent
        // observation, never proof of which client caused a later change.
        final officialRead = _attempt(() async {
          await _officialDays?.observe();
        });
        if (!current) return;
        await _attempt(() => _history());
        if (!current) return;
        // Old Lite rows retain their original protocol and are never migrated
        // or replayed under standard authorization.
        await _attempt(() => _grade(allowWrites: identity.kugouAppId != 1005));
        if (current) await _attempt(() => _standardGrade());
        await officialRead;
        if (!_flushAgain || !current) break;
      }
    } on Object {
      // Transport failures leave durable state as queued or uncertain.
      // Raw errors may contain credentials, so no exception is logged here.
    } finally {
      _flushing = false;
      if (_flushAgain && current) unawaited(flush());
    }
    // The BI handshake runs independently. Keep the history/grade lock free
    // while it finishes, so a stalled registration cannot delay recent plays.
    await events;
  }

  /// Playback events have a short live window. History, grade and official
  /// report reads can run for longer, so they cannot own this drain's lock.
  Future<void> _flushLiveEvents() {
    if (!current) return Future.value();
    _eventsPending = true;
    return _eventDrain ??= _drainLiveEvents();
  }

  Future<void> _drainLiveEvents() async {
    try {
      while (_eventsPending && current) {
        _eventsPending = false;
        if (playbackTraceGateway != null) {
          await _attempt(_playbackTraces);
        } else {
          await _attempt(() async {
            await _prepareGateway();
            if (current) await _events();
          });
        }
      }
    } finally {
      _eventDrain = null;
    }
  }

  Future<void> _prepareGateway() => _preparing ??= gateway
      .prepare(identity)
      .whenComplete(() => _preparing = null);

  Future<void> _playbackTraces() async {
    final reporter = playbackTraceGateway;
    if (reporter == null || !current) return;
    // The production trace lane never sends CSCC events. Older builds could
    // accidentally queue them for a segment missing decoder provenance.
    // Retain those unsent facts as interrupted instead of leaving them in a
    // permanently waiting queue. Ambiguous dispatched outcomes are untouched.
    for (final legacy in await store.entries(
      owner,
      kinds: {'cscc'},
      states: {ListeningSyncState.queued},
    )) {
      if (!current) return;
      await store.change(
        legacy,
        ListeningSyncState.interrupted,
        now(),
        expected: ListeningSyncState.queued,
        payload: {...legacy.payload, 'result': 'legacy_event_not_replayed'},
      );
    }
    final rows = await store.entries(
      owner,
      kinds: {'playback_trace'},
      states: {ListeningSyncState.queued},
    );
    for (final original in rows) {
      if (!current) return;
      if (!_measuredSegments.contains(original.text('segmentId')) ||
          original.text('traceProtocol') != kugouPlaybackTraceProtocol ||
          !hasKugouPlaybackOrigin(original.payload)) {
        await store.change(original, ListeningSyncState.interrupted, now());
        continue;
      }
      if (_traceExpired(original)) {
        await _expireTrace(original);
        continue;
      }
      ListeningSyncEntry? row;
      try {
        row = await _resolve(
          original,
          trackId: 'kugou_${original.text('hash')}',
        );
      } on Object catch (error) {
        // Metadata reads can fail before any playback record was sent. Keep
        // this measurement queued and let later known recordings proceed.
        _traceDiagnostic(
          classifyMusicNetworkError(error),
          MusicDiagnosticPhase.listeningRecording,
        );
        continue;
      }
      if (!current) return;
      if (row == null) {
        _traceDiagnostic(
          MusicNetworkOutcome.format,
          MusicDiagnosticPhase.listeningRecording,
        );
        _liveSegments.remove(original.text('segmentId'));
        continue;
      }
      if (reporter is PreparedKugouPlaybackTraceGateway) {
        try {
          await reporter.prepare(identity);
        } on Object {
          // Negotiation contains no listening event. The fresh queued span is
          // still available for a later attempt on this same authorized lane.
          return;
        }
      }
      if (!current) return;
      if (_traceExpired(original)) {
        await _expireTrace(row);
        continue;
      }
      if (!await store.change(
        row,
        ListeningSyncState.dispatched,
        now(),
        expected: ListeningSyncState.queued,
      )) {
        continue;
      }
      if (!current) return;
      try {
        final accepted = await reporter.report(identity, row.payload);
        await store.change(
          row,
          accepted ? ListeningSyncState.accepted : ListeningSyncState.unknown,
          now(),
        );
      } on KugouListeningRejected {
        await store.change(row, ListeningSyncState.rejected, now());
      } on Object {
        // The same measured interval is never sent through another protocol
        // or replayed after an ambiguous network/account outcome.
        await store.change(row, ListeningSyncState.unknown, now());
      }
      _liveSegments.remove(row.text('segmentId'));
    }
  }

  bool _traceExpired(ListeningSyncEntry row) {
    final ended = row.payload['endedAtMonotonicMs'];
    if (ended is int) {
      // Android's monotonic clock may pause during deep sleep. A wall/elapsed
      // discontinuity cannot prove this older event's age, so retire it rather
      // than turn a pre-sleep interval into a fresh server event.
      final age = monotonicMilliseconds() - ended;
      final wallAge = now().difference(row.createdAt).inMilliseconds;
      return age < 0 ||
          (wallAge - age).abs() > 5000 ||
          age > const Duration(minutes: 2).inMilliseconds;
    }
    return now().difference(row.createdAt) > const Duration(minutes: 2);
  }

  Future<void> _expireTrace(ListeningSyncEntry row) async {
    await store.change(row, ListeningSyncState.interrupted, now());
    _traceDiagnostic(
      MusicNetworkOutcome.timeout,
      MusicDiagnosticPhase.listeningIntervalExpired,
    );
  }

  void _traceDiagnostic(
    MusicNetworkOutcome outcome,
    MusicDiagnosticPhase phase,
  ) {
    if (!current) return;
    MusicNetworkDiagnostics.shared.record(
      platform: 'kugou',
      operation: MusicNetworkOperation.kugouBiEvent,
      outcome: outcome,
      phase: phase,
    );
  }

  Future<ListeningSyncEntry?> _resolve(
    ListeningSyncEntry row, {
    String? trackId,
  }) async {
    if (RegExp(r'^[1-9]\d*$').hasMatch(row.text('recordingId'))) return row;
    final id = await gateway.resolveRecording(
      identity,
      trackId ?? row.text('trackId'),
    );
    if (!current) return null;
    if (id.isEmpty) {
      await store.change(
        row,
        ListeningSyncState.rejected,
        now(),
        payload: {...row.payload, 'result': 'recording_identity_unavailable'},
      );
      return null;
    }
    final payload = {...row.payload, 'recordingId': id};
    if (!await store.change(
      row,
      row.state,
      now(),
      payload: payload,
      expected: row.state,
    )) {
      return null;
    }
    return ListeningSyncEntry(
      ownerId: row.ownerId,
      id: row.id,
      kind: row.kind,
      payload: payload,
      state: row.state,
      createdAt: row.createdAt,
      updatedAt: now(),
    );
  }

  Future<void> _events() async {
    final rows = await store.entries(
      owner,
      kinds: {'cscc'},
      states: {ListeningSyncState.queued},
    );
    // SQLite stores createdAt at second precision. A very short play can
    // enqueue both edges in that second; sort explicitly so start wins a tie.
    rows.sort((a, b) {
      final time = a.createdAt.compareTo(b.createdAt);
      if (time != 0) return time;
      // Segment IDs include the original start instant. Keep an earlier
      // segment's end ahead of the next segment's start on a time tie.
      final aSegment = a.text('segmentId');
      final bSegment = b.text('segmentId');
      if (aSegment != bSegment) return aSegment.compareTo(bSegment);
      return b.text('event').compareTo(a.text('event'));
    });
    for (final original in rows) {
      if (!current) return;
      final segmentId = original.text('segmentId');
      if (!_liveSegments.contains(segmentId) ||
          now().difference(original.createdAt) > const Duration(minutes: 2)) {
        await store.change(
          original,
          ListeningSyncState.interrupted,
          now(),
          payload: {...original.payload, 'result': 'stale_event_not_replayed'},
          expected: ListeningSyncState.queued,
        );
        if (original.text('event') == 'end') _liveSegments.remove(segmentId);
        continue;
      }
      final row = await _resolve(original);
      if (row == null || !current) continue;
      if (!await store.change(
        row,
        ListeningSyncState.dispatched,
        now(),
        expected: ListeningSyncState.queued,
      )) {
        continue;
      }
      if (!current) return;
      try {
        final accepted = await gateway.reportEvent(identity, row.payload);
        await store.change(
          row,
          accepted ? ListeningSyncState.accepted : ListeningSyncState.unknown,
          now(),
        );
      } on Object {
        await store.change(row, ListeningSyncState.unknown, now());
      }
      if (row.text('event') == 'end') _liveSegments.remove(segmentId);
    }
  }

  static bool historyContains(
    List<OfficialHistoryFact> facts,
    ListeningSyncEntry entry,
  ) => facts.any(
    (fact) =>
        fact.recordingId == entry.text('recordingId') &&
        fact.playCount != null &&
        fact.playCount! >= entry.number('playCount') &&
        fact.timeSeconds != null &&
        fact.timeSeconds! >= entry.number('time'),
  );

  Future<void> _history({bool allowWrites = true}) => store.serializeHistory(
    owner,
    () => _drainHistory(allowWrites: allowWrites),
  );

  Future<void> _drainHistory({bool allowWrites = true}) async {
    final rows =
        (await store.entries(
              owner,
              kinds: {'history'},
              states: {
                ListeningSyncState.queued,
                ListeningSyncState.dispatched,
                ListeningSyncState.accepted,
                ListeningSyncState.unknown,
              },
            ))
            .where(
              (r) =>
                  r.kind == 'history' &&
                  {
                    ListeningSyncState.queued,
                    ListeningSyncState.dispatched,
                    ListeningSyncState.accepted,
                    ListeningSyncState.unknown,
                  }.contains(r.state),
            )
            .toList();
    if (rows.isEmpty) return;
    // A new song must reach the send budget before an older unsent backlog.
    // Both retain their measured timestamps and cumulative play counts.
    rows.sort((a, b) {
      final aLive = _measuredSegments.contains(a.text('segmentId'));
      final bLive = _measuredSegments.contains(b.text('segmentId'));
      return aLive == bLive
          ? a.createdAt.compareTo(b.createdAt)
          : (aLive ? -1 : 1);
    });
    // Reconcile saved aggregates through the 1.1.15 history reader first.
    // A queued aggregate has never been dispatched, so it can resume after
    // restart once read-back succeeds. Prior attempts remain read-back only.
    List<OfficialHistoryFact>? facts;
    try {
      facts = await gateway.history(identity);
    } on Object {
      // Fresh measurements from this live process may still be uploaded once.
      // Legacy/restored rows require read-back first, as do uncertain writes.
      // A failed read is never treated as evidence of an empty cloud history.
    }
    var wrote = false;
    var budget = 10;
    final resolved = <ListeningSyncEntry>[];
    for (final original in rows) {
      if (!current) return;
      if (await store.suppressDeletedHistory(original, now())) continue;
      final isFresh =
          original.id.startsWith('history:') &&
          _measuredSegments.contains(original.id.substring(8));
      final mayWrite =
          allowWrites &&
          original.state == ListeningSyncState.queued &&
          (isFresh || facts != null);
      if (facts == null && !mayWrite) {
        continue;
      }
      // Backfilling a large legacy library must not resolve every unknown
      // recording in one drain when only ten writes can be sent this pass.
      if (mayWrite && budget <= 0) continue;
      // History uses the catalogue identity, as 1.1.15 did. BI's stricter
      // decoder provenance and its media hash belong to the separate event
      // drain and cannot suppress or redirect an ordinary recent-play row.
      ListeningSyncEntry? row = original;
      try {
        if (mayWrite) row = await _resolve(original);
      } on Object {
        // This metadata read precedes dispatch. Keep it queued and allow
        // another song with a known identity to synchronize in this pass.
        continue;
      }
      if (row == null) continue;
      if (await store.suppressDeletedHistory(row, now())) continue;
      resolved.add(row);
      if (facts != null && historyContains(facts, row)) {
        await store.change(
          row,
          ListeningSyncState.verified,
          now(),
          expected: row.state,
        );
        continue;
      }
      // Unknown/dispatched/accepted writes are read-only from now on. Their
      // original time/count is retained across restart and account switches.
      if (!mayWrite || budget-- <= 0 || !current) {
        continue;
      }
      if (!await store.claimHistory(row, now())) {
        continue;
      }
      if (!current) return;
      try {
        final accepted = await gateway.uploadHistory(
          identity,
          row.text('recordingId'),
          row.number('time'),
          row.number('playCount'),
        );
        await store.change(
          row,
          accepted ? ListeningSyncState.accepted : ListeningSyncState.rejected,
          now(),
        );
      } on Object {
        await store.change(row, ListeningSyncState.unknown, now());
      }
      wrote = true;
    }
    if (wrote && current) {
      facts = await gateway.history(identity);
      for (final row in resolved) {
        if (historyContains(facts, row)) {
          await store.change(row, ListeningSyncState.verified, now());
        }
      }
    }
  }

  Future<void> _grade({bool allowWrites = true}) async {
    final rows = await store.entries(
      owner,
      kinds: {'grade'},
      states: {
        ListeningSyncState.queued,
        ListeningSyncState.dispatched,
        ListeningSyncState.accepted,
        ListeningSyncState.unknown,
      },
    );
    final uncertain = rows
        .where(
          (r) => {
            ListeningSyncState.dispatched,
            ListeningSyncState.accepted,
            ListeningSyncState.unknown,
          }.contains(r.state),
        )
        .toList();
    final queued = <ListeningSyncEntry>[];
    for (final row in rows) {
      if (row.state != ListeningSyncState.queued) continue;
      if (playbackTraceGateway != null &&
          !_measuredSegments.contains(row.text('segmentId'))) {
        // A recovered delta can still be inspected, but this process did not
        // measure it. Never replay a predecessor's queued duration on login.
        if (allowWrites && current) {
          await store.change(
            row,
            ListeningSyncState.interrupted,
            now(),
            payload: {
              ...row.payload,
              'result': 'past_measurement_not_replayed',
            },
          );
        }
      } else {
        queued.add(row);
      }
    }
    final seconds =
        queued.fold<int>(0, (sum, row) => sum + row.number('heardMs')) ~/ 1000;
    if (uncertain.isEmpty && seconds < 1) return;
    final before = await gateway.gradeSeconds(identity);
    if (before == null || !current) return;
    for (final row in uncertain) {
      if (row.number('target') > 0 && before >= row.number('target')) {
        await store.change(
          row,
          ListeningSyncState.verified,
          now(),
          payload: {...row.payload, 'observedSeconds': before},
        );
      } else {
        // Do not leap over an uncertain delta and then report it twice. Keep
        // later real measurements queued until the server confirms the first.
        return;
      }
    }
    if (seconds < 1 || !current || !allowWrites) return;
    final batch = await store.claimGrade(owner, queued, before, now());
    if (batch == null || !current) return;
    try {
      final accepted = await gateway.reportGrade(
        identity,
        batch.number('baseline'),
        batch.number('diffSec'),
      );
      await store.change(
        batch,
        accepted ? ListeningSyncState.accepted : ListeningSyncState.unknown,
        now(),
      );
    } on KugouListeningRejected {
      await store.change(
        batch,
        ListeningSyncState.rejected,
        now(),
        payload: {...batch.payload, 'result': 'lite_grade_rejected'},
      );
      return;
    } on Object {
      await store.change(batch, ListeningSyncState.unknown, now());
    }
    if (!current) return;
    final observed = await gateway.gradeSeconds(identity);
    if (observed != null && observed >= batch.number('target')) {
      await store.change(
        batch,
        ListeningSyncState.verified,
        now(),
        payload: {...batch.payload, 'observedSeconds': observed},
      );
    }
  }

  Future<void> _standardGrade({bool allowWrites = true}) async {
    final standard = standardGradeGateway;
    if (standard == null ||
        identity.kugouAppId != 1005 ||
        identity.kugouStandardToken.isEmpty ||
        !current) {
      return;
    }
    final rows = await store.entries(
      owner,
      kinds: {'grade_v4'},
      states: {
        ListeningSyncState.queued,
        ListeningSyncState.dispatched,
        ListeningSyncState.accepted,
        ListeningSyncState.unknown,
      },
    );
    final queued = <ListeningSyncEntry>[];
    final uncertain = <ListeningSyncEntry>[];
    for (final row in rows) {
      if (row.text('gradeProtocol') != kugouStandardGradeProtocol ||
          row.number('credentialAppId') != 1005) {
        continue;
      }
      if (row.state != ListeningSyncState.queued) {
        uncertain.add(row);
      } else if (_measuredSegments.contains(row.text('segmentId'))) {
        queued.add(row);
      } else if (allowWrites) {
        // An app restart/new authentication epoch may observe the old outcome,
        // but cannot submit a delta measured by its predecessor process.
        await store.change(
          row,
          ListeningSyncState.interrupted,
          now(),
          payload: {...row.payload, 'result': 'past_measurement_not_replayed'},
        );
      }
    }
    if (!current || (queued.isEmpty && uncertain.isEmpty)) return;
    final before = await standard.seconds(identity);
    if (before == null || !current) return;
    for (final row in uncertain) {
      if (row.number('target') > 0 && before >= row.number('target')) {
        await store.change(
          row,
          ListeningSyncState.verified,
          now(),
          payload: {...row.payload, 'observedV4Seconds': before},
        );
      } else {
        // Hold later measurements rather than leap over an ambiguous write or
        // add its delta into a second request. Explicit refresh remains read-only.
        return;
      }
    }
    if (!allowWrites || !current) return;
    final batch = await store.claimStandardGrade(owner, queued, before, now());
    if (batch == null || !current) return;
    try {
      final accepted = await standard.report(
        identity,
        localMillis: batch.number('localMillis'),
        diffSeconds: batch.number('diffSec'),
      );
      if (!current) return;
      await store.change(
        batch,
        accepted ? ListeningSyncState.accepted : ListeningSyncState.unknown,
        now(),
      );
    } on KugouStandardGradeRejected catch (error) {
      // An explicit rejection is never retried, but does not poison future
      // fresh measurements after the user completes valid authorization.
      await store.change(
        batch,
        ListeningSyncState.rejected,
        now(),
        payload: {
          ...batch.payload,
          'result': error.loginRequired
              ? 'standard_authorization_rejected'
              : 'standard_grade_rejected',
        },
      );
      return;
    } on Object {
      // Claim-before-send is already durable. Never retry a request whose
      // upstream outcome became unknowable through transport/account changes.
      await store.change(batch, ListeningSyncState.unknown, now());
    }
    if (!current) return;
    final observed = await standard.seconds(identity);
    if (observed != null && current && observed >= batch.number('target')) {
      await store.change(
        batch,
        ListeningSyncState.verified,
        now(),
        payload: {...batch.payload, 'observedV4Seconds': observed},
      );
    }
  }
}
