class LyricsLine {
  const LyricsLine({
    required this.time,
    required this.text,
    this.words = const [],
    this.endTime,
    this.translation,
  });

  final Duration time;

  /// The sung end when the source provides line duration (e.g. YRC).
  /// Basic LRC supplies start timestamps only.
  final Duration? endTime;
  final String text;
  final String? translation;
  final List<({String text, Duration at})> words;
}

class LyricsDocument {
  const LyricsDocument({required this.lines, required this.isSynced});

  final List<LyricsLine> lines;
  final bool isSynced;

  /// Providers sometimes send this sentinel as a timed LRC line.
  /// Reserve the centered layout for this message and keep ordinary lyrics timed.
  bool get isInstrumentalNotice =>
      lines.length == 1 &&
      lines.single.text.replaceAll(RegExp(r'[\s，,。！!]'), '') == '纯音乐请欣赏';

  int activeIndexAt(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;
    var low = 0;
    var high = lines.length - 1;
    var result = -1;
    while (low <= high) {
      final middle = (low + high) >> 1;
      if (lines[middle].time <= position) {
        result = middle;
        low = middle + 1;
      } else {
        high = middle - 1;
      }
    }
    return result;
  }
}
