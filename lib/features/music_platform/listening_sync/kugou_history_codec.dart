import 'listening_sync_models.dart';

/// Shared receipt parsing is independent of HTTP and either platform adapter.
/// A transport success alone must never become proof of listening credit.
bool kugouBusinessAccepted(Map<String, dynamic> result) {
  if ('${result['status'] ?? ''}' != '1') return false;
  for (final key in ['error_code', 'errcode', 'err_code']) {
    if (result.containsKey(key) && '${result[key]}' != '0') return false;
  }
  return result['duplicate'] != true;
}

List<OfficialHistoryFact> parseKugouHistory(Object? payload) {
  final result = <OfficialHistoryFact>[];
  for (final node in _latestHistoryRows(payload)) {
    // Android get_songs is an operation log: op=0 is a tombstone, while
    // legacy concept history rows have no op and remain ordinary records.
    if ('${node['op']}' == '0') continue;
    final base = node['base'] is Map ? node['base'] as Map : const {};
    final id = _recordingId(node);
    if (RegExp(r'^[1-9]\d*$').hasMatch(id)) {
      final info = node['info'] is Map ? node['info'] as Map : const {};
      final hash = '${info['hash'] ?? node['hash'] ?? base['hash'] ?? ''}';
      result.add(
        OfficialHistoryFact(
          id,
          int.tryParse(
            '${node['pc'] ?? node['play_count'] ?? node['playcount']}',
          ),
          _operationTime(node),
          title: '${node['name'] ?? node['songname'] ?? info['name'] ?? ''}',
          artist:
              '${node['singername'] ?? node['artist'] ?? info['singername'] ?? ''}',
          cover:
              '${node['img'] ?? node['cover'] ?? info['cover'] ?? info['img'] ?? ''}',
          hash: RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(hash) ? hash : '',
          durationMs:
              int.tryParse('${info['timelen'] ?? node['timelen']}') ?? 0,
        ),
      );
    }
  }
  return result;
}

/// An absent entry may be on another page. Confirmation requires the newest
/// observed operation for this exact recording to be a sufficiently new delete.
bool kugouHistoryDeletionConfirmed(
  Object? payload,
  String recordingId,
  int operationTime,
) => _latestHistoryRows(payload).any(
  (row) =>
      _recordingId(row) == recordingId &&
      '${row['op']}' == '0' &&
      (_operationTime(row) ?? 0) >= operationTime,
);

String _recordingId(Map row) {
  final base = row['base'] is Map ? row['base'] as Map : const {};
  return '${row['mxid'] ?? row['mixsongid'] ?? row['album_audio_id'] ?? base['mixsongid'] ?? base['album_audio_id'] ?? ''}';
}

int? _operationTime(Map row) =>
    int.tryParse('${row['ot'] ?? row['time'] ?? row['last_play_time']}');

Iterable<Map> _latestHistoryRows(Object? payload) {
  final latest = <String, Map>{};
  var examined = 0;
  void walk(Object? node, int depth) {
    if (depth > 7 || examined >= 1000) return;
    if (node is List) {
      for (final row in node.take(1000)) {
        walk(row, depth + 1);
      }
    } else if (node is Map) {
      final id = _recordingId(node);
      if (RegExp(r'^[1-9]\d*$').hasMatch(id)) {
        examined++;
        final old = latest[id];
        final time = _operationTime(node) ?? 0;
        final oldTime = old == null ? -1 : (_operationTime(old) ?? 0);
        if (old == null ||
            time > oldTime ||
            (time == oldTime && '${node['op']}' == '0')) {
          latest[id] = node;
        }
        // A catalog info child may repeat mixsongid without an operation.
        // It supplies metadata to its parent, rather than another play event.
        return;
      }
      for (final key in ['data', 'list', 'songs', 'songlist', 'info']) {
        walk(node[key], depth + 1);
      }
    }
  }

  walk(payload, 0);
  return latest.values;
}
