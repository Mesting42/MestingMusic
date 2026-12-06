import 'lyrics_document.dart';

class LrcParser {
  const LrcParser();

  static final RegExp _timestampPattern = RegExp(
    r'\[(\d{1,3}):(\d{2})(?:[\.:](\d{1,3}))?\]',
  );
  static final RegExp _offsetPattern = RegExp(
    r'^\[offset:([+-]?\d+)\]$',
    caseSensitive: false,
  );
  static final RegExp _metadataPattern = RegExp(
    r'^\[(ar|al|ti|by|re|ve):.*\]$',
    caseSensitive: false,
  );
  static final _wordLine = RegExp(r'^\[(\d+),(\d+)\](.+)$');
  static final _word = RegExp(
    r'\((\d+),\d+,\d+\)([^\n]*?)(?=\(\d+,\d+,\d+\)|$)',
  );

  LyricsDocument parse(String source) {
    final normalized = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final rawLines = normalized.split('\n');
    var offsetMilliseconds = 0;

    for (final rawLine in rawLines) {
      final offsetMatch = _offsetPattern.firstMatch(rawLine.trim());
      if (offsetMatch != null) {
        offsetMilliseconds = int.tryParse(offsetMatch.group(1) ?? '') ?? 0;
      }
    }

    final timedLines = <LyricsLine>[];
    final plainLines = <String>[];
    final wordLines = <LyricsLine>[];

    for (final rawLine in rawLines) {
      final line = rawLine.trim();
      if (line.isEmpty ||
          _offsetPattern.hasMatch(line) ||
          _metadataPattern.hasMatch(line)) {
        continue;
      }
      final wordLine = _wordLine.firstMatch(line);
      if (wordLine != null) {
        final words = [
          for (final match in _word.allMatches(wordLine[3]!))
            (
              text: match[2]!,
              at: Duration(
                milliseconds: int.parse(match[1]!) + offsetMilliseconds,
              ),
            ),
        ];
        final text = words.map((word) => word.text).join().trim();
        if (text.isNotEmpty) {
          wordLines.add(
            LyricsLine(
              time: Duration(
                milliseconds: int.parse(wordLine[1]!) + offsetMilliseconds,
              ),
              text: text,
              endTime: Duration(
                milliseconds:
                    int.parse(wordLine[1]!) +
                    int.parse(wordLine[2]!) +
                    offsetMilliseconds,
              ),
              words: words,
            ),
          );
        }
        continue;
      }

      final matches = _timestampPattern.allMatches(line).toList();
      if (matches.isEmpty) {
        plainLines.add(line);
        continue;
      }

      var index = 0;
      while (index < matches.length) {
        final timestampGroup = <RegExpMatch>[matches[index]];
        var lastTimestamp = matches[index];
        while (index + 1 < matches.length &&
            line
                .substring(lastTimestamp.end, matches[index + 1].start)
                .trim()
                .isEmpty) {
          index++;
          lastTimestamp = matches[index];
          timestampGroup.add(lastTimestamp);
        }
        final textEnd = index + 1 < matches.length
            ? matches[index + 1].start
            : line.length;
        final text = line.substring(lastTimestamp.end, textEnd).trim();
        if (text.isNotEmpty) {
          for (final match in timestampGroup) {
            timedLines.add(
              LyricsLine(
                time: _parseTimestamp(match, offsetMilliseconds),
                text: text,
              ),
            );
          }
        }
        index++;
      }
    }

    if (timedLines.isEmpty) timedLines.addAll(wordLines);
    if (timedLines.isNotEmpty) {
      timedLines.sort((left, right) => left.time.compareTo(right.time));
      final wordsByText = <String, List<LyricsLine>>{};
      for (final line in wordLines) {
        wordsByText.putIfAbsent(line.text, () => []).add(line);
      }
      return LyricsDocument(
        lines: [
          for (final line in timedLines)
            _mergeLine(line, _nearestWordLine(line, wordsByText[line.text])),
        ],
        isSynced: true,
      );
    }

    return LyricsDocument(
      lines: [
        for (final text in plainLines)
          LyricsLine(time: Duration.zero, text: text),
      ],
      isSynced: false,
    );
  }

  LyricsLine _mergeLine(LyricsLine line, LyricsLine? wordLine) {
    if (wordLine == null || identical(line, wordLine)) return line;
    final end = wordLine.endTime;
    final length = end == null ? null : end - wordLine.time;
    return LyricsLine(
      time: line.time,
      text: line.text,
      endTime: length == null ? null : line.time + length,
      words: wordLine.words,
    );
  }

  // Repeated lyrics can fall inside the same tolerance window. Match the
  // nearest occurrence so its token timestamps belong to this line.
  LyricsLine? _nearestWordLine(LyricsLine line, List<LyricsLine>? candidates) {
    LyricsLine? nearest;
    var closest = 601;
    for (final candidate in candidates ?? const <LyricsLine>[]) {
      final distance = (candidate.time - line.time).inMilliseconds.abs();
      if (distance < closest) {
        nearest = candidate;
        closest = distance;
      }
    }
    return nearest;
  }

  Duration _parseTimestamp(RegExpMatch match, int offsetMilliseconds) {
    final minutes = int.parse(match.group(1)!);
    final seconds = int.parse(match.group(2)!);
    final fraction = match.group(3) ?? '';
    final fractionMilliseconds = switch (fraction.length) {
      0 => 0,
      1 => int.parse(fraction) * 100,
      2 => int.parse(fraction) * 10,
      _ => int.parse(fraction.substring(0, 3)),
    };
    final totalMilliseconds =
        (minutes * 60 + seconds) * 1000 +
        fractionMilliseconds +
        offsetMilliseconds;
    return Duration(milliseconds: totalMilliseconds.clamp(0, 1 << 31));
  }
}
