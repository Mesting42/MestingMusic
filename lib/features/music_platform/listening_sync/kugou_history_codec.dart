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
  void walk(Object? node, int depth) {
    if (depth > 7 || result.length >= 1000) return;
    if (node is List) {
      for (final row in node.take(1000)) {
        walk(row, depth + 1);
      }
    } else if (node is Map) {
      final base = node['base'] is Map ? node['base'] as Map : const {};
      final id =
          '${node['mxid'] ?? node['mixsongid'] ?? node['album_audio_id'] ?? base['mixsongid'] ?? base['album_audio_id'] ?? ''}';
      if (RegExp(r'^[1-9]\d*$').hasMatch(id)) {
        result.add(
          OfficialHistoryFact(
            id,
            int.tryParse(
              '${node['pc'] ?? node['play_count'] ?? node['playcount']}',
            ),
            int.tryParse(
              '${node['ot'] ?? node['time'] ?? node['last_play_time']}',
            ),
          ),
        );
      }
      for (final key in ['data', 'list', 'songs', 'songlist', 'info']) {
        walk(node[key], depth + 1);
      }
    }
  }

  walk(payload, 0);
  return result;
}
