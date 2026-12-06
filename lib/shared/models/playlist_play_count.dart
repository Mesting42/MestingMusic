/// Read catalogue playback totals. Song count, likes and local listening
/// totals use different fields and must never substitute for missing data.
int? playlistPlayCount(Map<String, dynamic> row) {
  const fields = [
    'playCount',
    'play_count',
    'playcount',
    'PlayCount',
    'play_num',
    'listen_count',
    'play_times',
    'playcnt',
    'count_played',
    'count_play',
  ];
  for (final key in fields) {
    final count = int.tryParse('${row[key]}'.trim());
    if (count != null && count >= 0) return count;
  }
  return null;
}
