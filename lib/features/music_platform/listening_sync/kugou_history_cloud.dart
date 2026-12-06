import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../domain/platform_session.dart';
import '../data/kugou_v4_grade_protocol.dart';
import 'listening_sync_models.dart';
import 'kugou_history_codec.dart';

/// The upload receipt accepts one operation. Only a matching cloud tombstone
/// proves that a subsequent read has observed the deletion.
enum KugouHistoryDeletionResult { accepted, confirmed }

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

  Future<Map<String, dynamic>> _fetchPage(
    PlatformSession owner,
    String cursor,
  ) async {
    final response = await _send(owner, 'get_songs', {
      'bp': cursor,
      'source_classify': 'app',
    }, MusicNetworkOperation.kugouHistoryRead);
    if (!kugouBusinessAccepted(response) || response['data'] is! Map) {
      throw StateError('History read rejected');
    }
    return response;
  }

  /// Android HistoryFetchProtocol.b follows `bp` while `has_more` is one,
  /// keeping at most its default 1000 history operations for one refresh.
  /// `bp_finished` belongs to later incremental sync and is never a next page.
  Future<Map<String, dynamic>> _fetch(PlatformSession owner) async {
    const maximumRows = 1000;
    const maximumPages = 50;
    final songs = <Object?>[];
    final seenCursors = <String>{''};
    var cursor = '';
    var datasetId = '';
    for (var page = 0; page < maximumPages; page++) {
      final response = await _fetchPage(owner, cursor);
      final data = response['data'] as Map;
      final receivedOwner = '${data['userid'] ?? ''}';
      if (receivedOwner.isNotEmpty && receivedOwner != owner.userId) {
        throw const FormatException('History page account mismatch');
      }
      final receivedDataset = '${data['id'] ?? ''}';
      if (datasetId.isNotEmpty &&
          receivedDataset.isNotEmpty &&
          receivedDataset != datasetId) {
        throw const FormatException('History dataset changed during paging');
      }
      if (receivedDataset.isNotEmpty) datasetId = receivedDataset;
      final rows = data['songs'];
      if (rows is! List) throw const FormatException('History songs absent');
      songs.addAll(rows.take(maximumRows - songs.length));
      final more = '${data['has_more'] ?? 0}';
      if (more != '0' && more != '1') {
        throw const FormatException('History page continuation malformed');
      }
      if (more == '0' || songs.length >= maximumRows) {
        return {
          ...response,
          'data': {...data, 'songs': songs},
        };
      }
      final next = data['bp'];
      if (next is! String ||
          next.isEmpty ||
          next.length > 4096 ||
          !seenCursors.add(next)) {
        throw const FormatException('History page cursor did not advance');
      }
      cursor = next;
    }
    throw const FormatException('History page traversal exceeded its bound');
  }

  /// Reads the same default maximum of 1000 operations as the Android client.
  Future<List<OfficialHistoryFact>> history(PlatformSession owner) async =>
      parseKugouHistory(await _fetch(owner));

  /// Delete exactly one recording through the Android history operation log.
  ///
  /// REA HistoryRecord.isDelete identifies op=0; HistoryUploadProtocol sends
  /// the original play count with the current operation time. Its per-song
  /// receipt uses code=1. Do not retry a write whose response is uncertain.
  /// A missing row in the bounded, paginated read is not evidence
  /// of deletion, so it leaves the result at [KugouHistoryDeletionResult.accepted].
  Future<KugouHistoryDeletionResult> delete(
    PlatformSession owner,
    String recordingId,
    int count,
  ) async {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(recordingId) || count < 0) {
      throw ArgumentError('Invalid history deletion');
    }
    final operationTime = clock().millisecondsSinceEpoch ~/ 1000;
    final response = await _send(owner, 'upload_songs', {
      'songs': [
        {
          'mxid': int.parse(recordingId),
          'ot': operationTime,
          'pc': count,
          'op': 0,
        },
      ],
    }, MusicNetworkOperation.kugouHistoryWrite);
    if (!kugouBusinessAccepted(response)) {
      throw StateError('History deletion rejected');
    }
    final data = response['data'];
    final songs = data is Map ? data['songs'] : null;
    final receipt = songs is List
        ? songs
              .whereType<Map>()
              .where((row) => '${row['mxid']}' == recordingId)
              .firstOrNull
        : null;
    if (receipt == null || !receipt.containsKey('code')) {
      throw const FormatException('History deletion receipt absent');
    }
    if ('${receipt['code']}' != '1') {
      throw StateError('History deletion recording rejected');
    }
    try {
      final readback = await _fetch(owner);
      if (kugouHistoryDeletionConfirmed(readback, recordingId, operationTime)) {
        return KugouHistoryDeletionResult.confirmed;
      }
    } catch (_) {
      // The one write has already been acknowledged. Retain that narrower
      // outcome on read failure; account changes must still escape to callers.
      _check(owner);
    }
    _check(owner);
    return KugouHistoryDeletionResult.accepted;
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
