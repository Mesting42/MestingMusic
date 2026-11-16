import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../domain/platform_session.dart';
import '../data/kugou_short_token.dart';
import 'kugou_main_bi_protocol.dart';
import 'kugou_playback_trace.dart';
import 'listening_sync_repository.dart';

/// The standard Android BI session is separate from the concept registration.
/// Each repository belongs to one credential epoch and owns its in-memory key.
class KugouMainBiPlaybackRepository
    implements PreparedKugouPlaybackTraceGateway {
  KugouMainBiPlaybackRepository({
    required this.client,
    required this.currentIdentity,
    required this.device,
    required this.installationId,
    required this.readDeviceId,
    required this.saveDeviceId,
    this.nonceGenerator,
    Future<ListeningDeviceInfo> Function()? deviceInfo,
    DateTime Function()? clock,
    int Function()? monotonicMilliseconds,
  }) : deviceInfo = deviceInfo ?? ListeningDeviceInfo.load,
       clock = clock ?? DateTime.now,
       monotonicMilliseconds =
           monotonicMilliseconds ?? (() => PlaybackMonotonicClock.nowMs);

  final http.Client client;
  final PlatformSession? Function() currentIdentity;
  final Future<Map<String, String>> Function() device;
  final Future<String> Function() installationId;
  final Future<String?> Function(String uuid) readDeviceId;
  final Future<void> Function(String uuid, String id) saveDeviceId;
  final String Function()? nonceGenerator;
  final Future<ListeningDeviceInfo> Function() deviceInfo;
  final DateTime Function() clock;
  final int Function() monotonicMilliseconds;
  _MainBiSession? _session;
  Future<void>? _preparing;
  int _sequence = 0;

  void _check(PlatformSession identity) {
    final active = currentIdentity();
    if (active?.platform != MusicPlatform.kugou ||
        active?.userId != identity.userId ||
        active?.token != identity.token ||
        active?.kugouStandardToken != identity.kugouStandardToken ||
        active?.kugouBiCredential != identity.kugouBiCredential ||
        identity.kugouStandardToken.isEmpty) {
      throw StateError('Standard playback authorization changed');
    }
  }

  @override
  Future<void> prepare(PlatformSession identity) {
    _check(identity);
    final session = _session;
    if (session != null) {
      final wallElapsed =
          clock().millisecondsSinceEpoch - session.wallReceivedAt;
      final monoElapsed = monotonicMilliseconds() - session.monoReceivedAt;
      // Stopwatch may exclude Android deep sleep. A discontinuity also occurs
      // when the phone clock changes. Refresh the server baseline in either
      // case; never apply the untrusted wall-clock difference to a token.
      if (monoElapsed >= 0 && (wallElapsed - monoElapsed).abs() <= 5000) {
        return Future.value();
      }
      _session = null;
    }
    return _preparing ??= _negotiate(identity).whenComplete(() {
      _preparing = null;
    });
  }

  Future<Map<String, dynamic>> _send(
    PlatformSession identity,
    KugouMainBiRequest request, {
    required String method,
    required bool binary,
    required MusicNetworkOperation operation,
  }) async {
    _check(identity);
    final response = await sendMusicRequest(
      client: client,
      platform: 'kugou',
      operation: operation,
      phase: MusicDiagnosticPhase.networkSend,
      timeout: const Duration(seconds: 12),
      maximumResponseBytes: 32768,
      build: (abort) =>
          http.AbortableRequest(
              method,
              request.endpoint.replace(queryParameters: request.query),
              abortTrigger: abort,
            )
            ..followRedirects = false
            ..headers['Content-Type'] = binary
                ? 'application/octet-stream'
                : 'application/json'
            ..bodyBytes = request.body,
    );
    _check(identity);
    if (response.statusCode != 200) {
      throw StateError('Playback service did not return a valid receipt');
    }
    try {
      final result = jsonDecode(utf8.decode(response.bodyBytes));
      if (result is Map) return Map<String, dynamic>.from(result);
    } on Object {
      // Raw JSON exceptions may retain the response body. Never propagate it.
    }
    MusicNetworkDiagnostics.shared.record(
      platform: 'kugou',
      operation: operation,
      outcome: MusicNetworkOutcome.format,
      phase: MusicDiagnosticPhase.responseValidate,
    );
    throw const FormatException('Invalid playback service receipt');
  }

  /// Only fixed stage names and bounded numeric errors enter diagnostics.
  /// A valid transport response can still reject a device, key or event.
  bool _validReceipt(
    Map<String, dynamic> response,
    MusicNetworkOperation operation, {
    bool payloadValid = true,
  }) {
    final accepted = KugouListeningRepository.businessAccepted(response);
    if (!accepted || !payloadValid) {
      final code = int.tryParse(
        '${response['error_code'] ?? response['errcode'] ?? ''}',
      );
      MusicNetworkDiagnostics.shared.record(
        platform: 'kugou',
        operation: operation,
        outcome: accepted
            ? MusicNetworkOutcome.format
            : MusicNetworkOutcome.business,
        phase: MusicDiagnosticPhase.responseValidate,
        status: code != null && code >= 0 && code <= 999999 ? code : null,
      );
    }
    return accepted && payloadValid;
  }

  Future<void> _negotiate(PlatformSession identity) async {
    final (registered, hardware, installation) = await (
      device(),
      deviceInfo(),
      installationId(),
    ).wait;
    _check(identity);
    final uuid = registered['uuid'] ?? '';
    if (!RegExp(r'^[a-zA-Z0-9]{32}$').hasMatch(uuid)) {
      throw StateError('A registered playback UUID is required');
    }
    final cached = await readDeviceId(uuid);
    _check(identity);
    var deviceId = cached ?? '';
    if (!RegExp(r'^[1-9]\d*$').hasMatch(deviceId)) {
      final request = KugouMainBiProtocol.buildQrydid(
        machine: hardware.model,
        width: hardware.width,
        height: hardware.height,
        eud: KugouMainBiProtocol.encryptDeviceIdentifier(uuid),
        emd: KugouMainBiProtocol.encryptDeviceIdentifier(
          registered['mid'] ?? '-',
        ),
        requestTimeMs: clock().millisecondsSinceEpoch,
      );
      final response = await _send(
        identity,
        request,
        method: 'POST',
        binary: false,
        operation: MusicNetworkOperation.kugouBiDevice,
      );
      final data = response['data'];
      deviceId = data is Map ? '${data['deviceid'] ?? ''}' : '';
      if (!_validReceipt(
        response,
        MusicNetworkOperation.kugouBiDevice,
        payloadValid: RegExp(r'^[1-9]\d*$').hasMatch(deviceId),
      )) {
        throw StateError('Standard playback device registration failed');
      }
      await saveDeviceId(uuid, deviceId);
      _check(identity);
    }
    final now = clock();
    final challenge = KugouMainBiProtocol.beginGen(
      uuid: uuid,
      deviceId: int.parse(deviceId),
      clientTimeMs: now.millisecondsSinceEpoch,
      nonce: nonceGenerator?.call(),
    );
    final request = KugouMainBiProtocol.buildGen(
      state: challenge,
      requestTimeSeconds: now.millisecondsSinceEpoch ~/ 1000,
    );
    final result = await _send(
      identity,
      request,
      method: 'GET',
      binary: false,
      operation: MusicNetworkOperation.kugouBiHandshake,
    );
    if (!_validReceipt(
      result,
      MusicNetworkOperation.kugouBiHandshake,
      payloadValid:
          result['data'] is String && (result['data'] as String).isNotEmpty,
    )) {
      throw StateError('Standard playback key negotiation failed');
    }
    late final KugouMainBiKey key;
    try {
      key = KugouMainBiProtocol.decodeGenResponse(
        state: challenge,
        encryptedBase64: result['data'] as String,
      );
    } on Object {
      _validReceipt(
        result,
        MusicNetworkOperation.kugouBiHandshake,
        payloadValid: false,
      );
      throw const FormatException('Invalid playback session negotiation');
    }
    _check(identity);
    _session = _MainBiSession(
      registered: registered,
      hardware: hardware,
      uuid: uuid,
      installationId: installation,
      deviceId: int.parse(deviceId),
      key: key,
      wallReceivedAt: clock().millisecondsSinceEpoch,
      monoReceivedAt: monotonicMilliseconds(),
      sid: md5
          .convert(utf8.encode('$installation${now.millisecondsSinceEpoch}'))
          .toString(),
    );
  }

  @override
  Future<bool> report(
    PlatformSession identity,
    Map<String, Object?> measurement,
  ) async {
    _check(identity);
    KugouPlaybackTraceRecord.validate(measurement);
    final session = _session;
    if (session == null) {
      throw StateError('Playback session must be negotiated before dispatch');
    }
    final monotonicNow = monotonicMilliseconds();
    final elapsed = monotonicNow - session.monoReceivedAt;
    if (elapsed < 0) throw StateError('Playback clock is unavailable');
    // The gen response supplies a fresh server baseline. Advance it only by
    // elapsed monotonic time so changing the phone clock cannot age a token.
    final serverNow = DateTime.fromMillisecondsSinceEpoch(
      session.key.serverTimeSeconds * 1000 + elapsed,
    );
    final serverSeconds = serverNow.millisecondsSinceEpoch ~/ 1000;
    final endedMonotonic = measurement['endedAtMonotonicMs'];
    final ageMs = endedMonotonic is int
        ? monotonicNow - endedMonotonic
        : (clock().millisecondsSinceEpoch -
                  int.parse('${measurement['endedAtMs']}'))
              .clamp(0, Duration.millisecondsPerDay);
    if (ageMs < 0 || ageMs > Duration.millisecondsPerDay) {
      throw StateError('Measured playback clock is unavailable');
    }
    final credential = identity.kugouBiCredential;
    // A TOTP key is used only when it was actually returned with a long token
    // by this account's login. Existing grade-only authorizations retain the
    // observed long-token branch; no timing key is guessed from a QR token.
    final wireToken = credential == null
        ? identity.kugouStandardToken
        : KugouShortToken.calculate(
            longToken: credential.longToken,
            totpKey: credential.totpKey,
            serverTimeSeconds: serverSeconds,
          );
    final fields = KugouPlaybackTraceRecord.fields(
      identity: identity,
      measurement: measurement,
      hardware: session.hardware,
      registered: session.registered,
      installationId: session.installationId,
      sessionId: session.sid,
      sequence: ++_sequence,
      now: serverNow,
      // Compute the event's age on the same monotonic origin. Its reported
      // date follows the fresh server clock; heardMs remains untouched.
      eventTime: serverNow.subtract(Duration(milliseconds: ageMs)),
    );
    final request = KugouMainBiProtocol.buildPost(
      header: KugouMainBiHeader(
        deviceId: session.deviceId,
        userId: int.parse(identity.userId),
        standardToken: wireToken,
        machineParts: const [0, 0, 0, 0],
        clientVersion: KugouPlaybackTracePacket.clientVersion,
        channel: 0,
        pluginVersions: Uint8List(0),
        extra: 0,
      ),
      actionRows: [KugouPlaybackTracePacket.recordLine(fields)],
      key: session.key,
      uuid: session.uuid,
      requestTimeSeconds: serverSeconds,
      pkid: '$_sequence',
    );
    final response = await _send(
      identity,
      request,
      method: 'POST',
      binary: true,
      operation: MusicNetworkOperation.kugouBiEvent,
    );
    final accepted = _validReceipt(
      response,
      MusicNetworkOperation.kugouBiEvent,
    );
    // A parsed rejection can retire a stale key for the next new interval.
    // This interval is already claimed and is never sent through another lane.
    if (!accepted) {
      _session = null;
      if ('${response['status']}' == '0') {
        throw const KugouListeningRejected();
      }
    }
    return accepted;
  }
}

class _MainBiSession {
  const _MainBiSession({
    required this.registered,
    required this.hardware,
    required this.uuid,
    required this.installationId,
    required this.deviceId,
    required this.key,
    required this.sid,
    required this.wallReceivedAt,
    required this.monoReceivedAt,
  });
  final Map<String, String> registered;
  final ListeningDeviceInfo hardware;
  final String uuid, installationId, sid;
  final int deviceId;
  final KugouMainBiKey key;
  final int wallReceivedAt, monoReceivedAt;
}
