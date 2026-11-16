import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../domain/platform_session.dart';
import 'listening_sync_models.dart';
import 'listening_sync_repository.dart';

export 'kugou_playback_clock.dart' show PlaybackMonotonicClock;

/// The main Android client's actual playback record is independent of the
/// Lite CSCC event format and the grade-duration service. Only fresh, measured
/// playback in this process is passed to this boundary by its journal worker.
const kugouPlaybackTraceProtocol = 'kugou-main-playback-20889-v2';

abstract interface class KugouPlaybackTraceGateway {
  Future<bool> report(
    PlatformSession identity,
    Map<String, Object?> measurement,
  );
}

/// Session negotiation occurs before the journal claims a listening upload.
/// A failed negotiation can be retried while the actual playback stays fresh.
abstract interface class PreparedKugouPlaybackTraceGateway
    implements KugouPlaybackTraceGateway {
  Future<void> prepare(PlatformSession identity);
}

/// Byte layout observed in 20.8.8 up3.i.a/getPostRequestEntity and utils.j0:
/// four IP bytes, little-endian UID, short version, OLE date, one flag byte,
/// compressed length, followed by one zlib-compressed UTF-8 record.
class KugouPlaybackTracePacket {
  static const clientVersion = 20889;
  // The packaged listen.statsmodule.url.behavior setting selects this first
  // endpoint. The separate `url.tno` setting belongs to another log pipeline.
  static final endpoint = Uri.http(
    'kgmobilestat.kugou.com',
    '/app/i/dataflow.php',
  );

  static String recordLine(Map<String, String> fields) => fields.entries
      .map((entry) {
        if (!RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(entry.key) ||
            entry.value.contains(RegExp(r'[&\r\n\x00]'))) {
          throw const FormatException('Invalid playback field');
        }
        return '${entry.key}=${entry.value}';
      })
      .join('&');

  static Uint8List encode({
    required int userId,
    required DateTime time,
    required Map<String, String> fields,
    List<int> ipAddress = const [0, 0, 0, 0],
  }) {
    if (userId <= 0 || userId > 0x7fffffffffffffff) {
      throw const FormatException('Invalid playback account');
    }
    if (ipAddress.length != 4 ||
        ipAddress.any((value) => value < 0 || value > 255)) {
      throw const FormatException('Invalid playback address');
    }
    final text = recordLine(fields);
    final compressed = ZLibEncoder().convert(utf8.encode(text));
    final bytes = Uint8List(27 + compressed.length);
    final header = ByteData.sublistView(bytes);
    bytes.setRange(0, 4, ipAddress);
    header.setUint64(4, userId, Endian.little);
    header.setUint16(12, clientVersion, Endian.little);
    header.setFloat64(
      14,
      (time.millisecondsSinceEpoch + time.timeZoneOffset.inMilliseconds) /
              Duration.millisecondsPerDay +
          25569,
      Endian.little,
    );
    header.setUint32(23, compressed.length, Endian.little);
    bytes.setRange(27, bytes.length, compressed);
    return bytes;
  }
}

/// Both observed wire envelopes carry the same measured playback fields.
/// Keep recording identity and completion reason independent of transport.
class KugouPlaybackTraceRecord {
  static void validate(Map<String, Object?> measurement) {
    final heard = int.tryParse('${measurement['heardMs']}') ?? 0;
    final endedAt = int.tryParse('${measurement['endedAtMs']}') ?? 0;
    if (measurement['traceProtocol'] != kugouPlaybackTraceProtocol ||
        !hasKugouPlaybackOrigin(measurement) ||
        endedAt <= 0 ||
        heard <= 0 ||
        heard > Duration.millisecondsPerDay ||
        !RegExp(r'^[1-9]\d*$').hasMatch('${measurement['recordingId']}')) {
      throw const FormatException('A measured current playback is required');
    }
  }

  static String _label(Object? value) =>
      '${value ?? ''}'.replaceAll(RegExp(r'[&\r\n\x00]'), ' ');

  static Map<String, String> fields({
    required PlatformSession identity,
    required Map<String, Object?> measurement,
    required ListeningDeviceInfo hardware,
    required Map<String, String> registered,
    required String installationId,
    required String sessionId,
    required int sequence,
    required DateTime now,
    DateTime? eventTime,
  }) {
    validate(measurement);
    final mid = registered['mid'] ?? '', uuid = registered['uuid'] ?? '';
    if (mid.isEmpty || mid == '-' || uuid.isEmpty || uuid == '-') {
      throw StateError('Playback device unavailable');
    }
    final eventDate =
        (eventTime ??
                DateTime.fromMillisecondsSinceEpoch(
                  int.parse('${measurement['endedAtMs']}'),
                ))
            .toIso8601String()
            .replaceFirst('T', ' ')
            .substring(0, 23);
    return {
      'a': '4',
      'b': '播放',
      'r': '播放',
      'sn': _label(measurement['title']),
      'sh': '${measurement['hash']}',
      'scid_albumid': '${measurement['recordingId']}',
      'ivar2': '${measurement['heardMs']}',
      'fo': 'Mesting Music',
      'sty': '音频',
      'fs': switch (measurement['reason']) {
        '完整播放' => '完整播放',
        '切换音质' => '换码率中止',
        '播放错误' => '播放错误',
        _ => '被终止',
      },
      'i': identity.userId,
      'sid': sessionId,
      'c': installationId,
      'mid': mid,
      'uuid': uuid,
      'hwm': _label(hardware.model),
      'n': '${hardware.width},${hardware.height}',
      'e': _label(hardware.systemVersion),
      'tv1': '${KugouPlaybackTracePacket.clientVersion}',
      'z': '$sequence',
      'client_event_time': eventDate,
      'lvt': now.toIso8601String().replaceFirst('T', ' ').split('.').first,
    };
  }
}

class KugouPlaybackTraceRepository implements KugouPlaybackTraceGateway {
  KugouPlaybackTraceRepository({
    required this.client,
    required this.currentIdentity,
    required this.device,
    required this.installationId,
    Future<ListeningDeviceInfo> Function()? deviceInfo,
    Future<List<int>> Function()? ipAddress,
    DateTime Function()? clock,
  }) : deviceInfo = deviceInfo ?? ListeningDeviceInfo.load,
       ipAddress = ipAddress ?? _loadLocalIpv4,
       clock = clock ?? DateTime.now;

  final http.Client client;
  final PlatformSession? Function() currentIdentity;
  final Future<Map<String, String>> Function() device;
  final Future<String> Function() installationId;
  final Future<ListeningDeviceInfo> Function() deviceInfo;
  final Future<List<int>> Function() ipAddress;
  final DateTime Function() clock;
  String? _sid;
  int _sequence = 0;

  void _check(PlatformSession expected) {
    final active = currentIdentity();
    if (active?.platform != MusicPlatform.kugou ||
        active?.userId != expected.userId ||
        active?.token != expected.token ||
        active?.kugouStandardToken != expected.kugouStandardToken ||
        active?.kugouBiCredential != expected.kugouBiCredential ||
        expected.token.isEmpty) {
      throw StateError('Playback account changed');
    }
  }

  /// The Android packet leaves the field all-zero when no IPv4 is available.
  static Future<List<int>> _loadLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
      );
      for (final networkInterface in interfaces) {
        for (final address in networkInterface.addresses) {
          if (!address.isLoopback) return address.rawAddress;
        }
      }
    } on IOException {
      // Failure to enumerate interfaces does not invalidate actual playback.
    }
    return const [0, 0, 0, 0];
  }

  @override
  Future<bool> report(
    PlatformSession identity,
    Map<String, Object?> measurement,
  ) async {
    _check(identity);
    KugouPlaybackTraceRecord.validate(measurement);
    final (registered, hardware, localIp, install) = await (
      device(),
      deviceInfo(),
      ipAddress(),
      installationId(),
    ).wait;
    _check(identity);
    final mid = registered['mid'] ?? '';
    final now = clock();
    // An installation-based session hash belongs to this reporting process.
    // Account credentials never enter its seed or serialized environment.
    final sid = _sid ??= md5
        .convert(utf8.encode('$install${now.millisecondsSinceEpoch}'))
        .toString();
    final fields = KugouPlaybackTraceRecord.fields(
      identity: identity,
      measurement: measurement,
      hardware: hardware,
      registered: registered,
      installationId: install,
      sessionId: sid,
      sequence: ++_sequence,
      now: now,
    );
    final packet = KugouPlaybackTracePacket.encode(
      userId: int.parse(identity.userId),
      time: now,
      fields: fields,
      ipAddress: localIp,
    );
    final uri = KugouPlaybackTracePacket.endpoint.replace(
      queryParameters: {'cmd': '10000', 'utf8encode': '1', 'imei': mid},
    );
    // A transport success only acknowledges this record. The report reader
    // independently observes whether official day/week/month totals increase.
    final response = await sendMusicRequest(
      client: client,
      platform: 'kugou',
      operation: MusicNetworkOperation.kugouBiEvent,
      timeout: const Duration(seconds: 12),
      maximumResponseBytes: 4096,
      phase: MusicDiagnosticPhase.networkSend,
      build: (abort) => http.AbortableRequest('POST', uri, abortTrigger: abort)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/octet-stream'
        ..bodyBytes = packet,
    );
    _check(identity);
    return response.statusCode == 200 &&
        utf8.decode(response.bodyBytes).toUpperCase() == 'OK';
  }
}
