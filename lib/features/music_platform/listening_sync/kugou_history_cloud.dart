import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../domain/platform_session.dart';
import '../data/kugou_v4_grade_protocol.dart';
import 'listening_sync_models.dart';
import 'kugou_history_codec.dart';

/// Standard Android HistoryUpload/Fetch + CloudPlaylistUtil.i0. Uses the saved
/// main authorization only; the concept login keeps its own adapter/identity.
/// No automatic write retry or credential conversion occurs at this boundary.
class KugouHistoryCloud {
  KugouHistoryCloud({
    required this.client,
    required this.device,
    required this.currentIdentity,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final http.Client client;
  final Future<Map<String, String>> Function() device;
  final PlatformSession? Function() currentIdentity;
  final DateTime Function() clock;

  void _check(PlatformSession owner) {
    final current = currentIdentity();
    if (owner.kugouStandardToken.isEmpty ||
        current?.ownerId != owner.ownerId ||
        current?.token != owner.token ||
        current?.kugouStandardToken != owner.kugouStandardToken) {
      throw StateError('History authorization changed');
    }
  }

  Future<Map<String, dynamic>> _send(
    PlatformSession owner,
    String path,
    Map<String, Object?> payload,
    MusicNetworkOperation operation,
  ) async {
    _check(owner);
    final registered = await device();
    _check(owner);
    final body = jsonEncode({
      'userid': int.parse(owner.userId),
      'token': owner.kugouStandardToken,
      ...payload,
    });
    final query = <String, String>{
      'appid': '1005',
      'clientver': '${owner.kugouClientVersion}',
      'clienttime': '${clock().millisecondsSinceEpoch ~/ 1000}',
      'mid': registered['mid']!,
      'dfid': registered['dfid']!,
      'uuid': registered['uuid']!,
      'plat': '1',
    };
    query['signature'] = KugouV4GradeProtocol.signature(query, body);
    final response = await sendMusicRequest(
      client: client,
      platform: 'kugou',
      operation: operation,
      timeout: const Duration(seconds: 15),
      maximumResponseBytes: 4 * 1024 * 1024,
      phase: MusicDiagnosticPhase.networkSend,
      build: (abort) =>
          http.AbortableRequest(
              'POST',
              Uri.https('gateway.kugou.com', '/playhistory/v1/$path', query),
              abortTrigger: abort,
            )
            ..followRedirects = false
            ..headers.addAll({
              'Content-Type': 'application/json',
              'KG-TID': '27',
            })
            ..body = body,
    );
    _check(owner);
    if (response.statusCode != 200) {
      throw StateError('History transport failed');
    }
    final value = jsonDecode(utf8.decode(response.bodyBytes));
    if (value is! Map) throw const FormatException('History format');
    return Map<String, dynamic>.from(value);
  }

  Future<List<OfficialHistoryFact>> history(PlatformSession owner) async {
    final response = await _send(owner, 'get_songs', {
      'bp': '',
      'source_classify': 'app',
    }, MusicNetworkOperation.kugouHistoryRead);
    if (!kugouBusinessAccepted(response) || response['data'] is! Map) {
      throw StateError('History read rejected');
    }
    return parseKugouHistory(response);
  }

  Future<bool> upload(
    PlatformSession owner,
    String id,
    int time,
    int count,
  ) async {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(id) || time <= 0 || count <= 0) {
      throw ArgumentError('Invalid measured history');
    }
    final response = await _send(owner, 'upload_songs', {
      'songs': [
        {'mxid': int.parse(id), 'ot': time, 'pc': count, 'op': 1},
      ],
    }, MusicNetworkOperation.kugouHistoryWrite);
    if (!kugouBusinessAccepted(response)) return false;
    final data = response['data'];
    final songs = data is Map ? data['songs'] : null;
    if (songs is! List ||
        !songs.whereType<Map>().any((row) => '${row['mxid']}' == id)) {
      // A successful envelope without this recording's receipt is uncertain.
      // The worker retains it for read-back and never blindly replays it.
      throw const FormatException('History receipt absent');
    }
    return true;
  }
}
