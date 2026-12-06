/// Select a decodable room-authorized candidate before the ordinary resolver.
/// md3Music may return several formats in data.url; one private format must not
/// discard a later MP3/M4A/FLAC candidate. No private-file decoding is attempted.
String playableTogetherAudio(Object? payload) {
  final candidates = <String>{};
  void collect(Object? value, int depth, {bool address = false}) {
    if (depth > 6 || candidates.length >= 100) return;
    if (value is String) {
      if (address) candidates.add(value.trim());
    } else if (value is List) {
      for (final item in value) {
        collect(item, depth + 1, address: address);
      }
    } else if (value is Map) {
      for (final entry in value.entries) {
        collect(
          entry.value,
          depth + 1,
          address: entry.key == 'url' || entry.key == 'play_url',
        );
      }
    }
  }

  collect(payload, 0);
  for (final candidate in candidates) {
    final uri = Uri.tryParse(candidate);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      continue;
    }
    if (RegExp(
      r'\.(kgs|kgm|kgma|kgg|vpr)$',
      caseSensitive: false,
    ).hasMatch(uri.path)) {
      continue;
    }
    return candidate;
  }
  return '';
}
