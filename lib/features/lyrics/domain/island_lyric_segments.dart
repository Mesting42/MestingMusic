import 'package:flutter/widgets.dart' show StringCharacters;

import 'lyrics_document.dart';

typedef IslandLyricFrame = ({String compact, String left, String right});
typedef _Windows = ({IslandLyricFrame first, String tail, int tailOffset});
typedef _TimedWindows = ({
  _Windows windows,
  Duration? switchAt,
  double? estimatedFraction,
});

const _wideColumns = 8;
// Six CJK glyphs fill the compact slot. Latin text uses the same width so
// short words can share a page. SystemUI measures the actual rendered text.
const _compactColumns = 12;
final _latinWord = RegExp(r"^[a-zA-Z0-9'’]$");
final _timedWindows = Expando<_TimedWindows>();

IslandLyricFrame islandLyricFrame(String line) => _windows(line).first;

/// Reserve six CJK cells in Xiaomi's compact chip with trailing blank glyphs.
/// Keep the raw excerpt for other Android renderers and for timing calculations.
String padIslandLyricSegment(String excerpt) {
  if (excerpt.isEmpty) return excerpt;
  final columns = excerpt.characters.fold<int>(
    0,
    (total, glyph) => total + _glyphColumns(glyph),
  );
  final missing = _compactColumns - columns;
  if (missing <= 0) return excerpt;
  return excerpt + '\u3000' * (missing ~/ 2) + '\u2007' * (missing % 2);
}

/// The Android chip has one optional page turn. The Xiaomi template and the
/// full line always stay on the same text until the next lyric starts.
IslandLyricFrame timedIslandLyricFrame(
  LyricsLine line, {
  required Duration position,
  required Duration? end,
}) {
  final cached = _timedWindows[line] ??= _windowsWithTiming(line);
  final windows = cached.windows;
  final first = windows.first;
  if (windows.tail.isEmpty || end == null || position >= end) return first;

  final duration = end - line.time;
  var switchAt = cached.switchAt;
  final fraction = cached.estimatedFraction;
  if (fraction != null && duration >= const Duration(milliseconds: 1200)) {
    // Line-only LRC cannot locate the vocal boundary. Favor the end of the
    // line over an early switch, and leave short timed lines on the first page.
    switchAt = line.time + duration * fraction;
  }
  if (switchAt == null ||
      switchAt <= line.time ||
      switchAt >= end ||
      position < switchAt) {
    return first;
  }
  return (compact: windows.tail, left: first.left, right: first.right);
}

_TimedWindows _windowsWithTiming(LyricsLine line) {
  final windows = _windows(line.text);
  if (windows.tail.isEmpty) {
    return (windows: windows, switchAt: null, estimatedFraction: null);
  }
  final text = line.text.trim();
  final timedText = line.words.map((word) => word.text).join();
  if (timedText.trim() == text) {
    final boundary = _authoredBoundary(line, timedText, windows.tailOffset);
    return (
      windows: boundary == null || boundary.offset == windows.tailOffset
          ? windows
          : _windows(text, compactEnd: boundary.offset),
      switchAt: boundary?.at,
      estimatedFraction: null,
    );
  }

  int visibleLength(String value) =>
      value.characters.where((glyph) => glyph.trim().isNotEmpty).length;
  return (
    windows: windows,
    switchAt: null,
    estimatedFraction:
        (visibleLength(windows.first.compact) / visibleLength(text)).clamp(
          .75,
          1.0,
        ),
  );
}

({int offset, Duration at})? _authoredBoundary(
  LyricsLine line,
  String timedText,
  int tailOffset,
) {
  final leading = timedText.length - timedText.trimLeft().length;
  final boundaries = timedText.trim().characters;
  final glyphEnds = <int>{};
  var glyphEnd = 0;
  for (final glyph in boundaries) {
    glyphEnd += glyph.length;
    if (glyphEnd > tailOffset) break;
    glyphEnds.add(glyphEnd);
  }

  ({int offset, Duration at})? boundary;
  Duration? previousAt;
  var offset = 0;
  for (final word in line.words) {
    final visible = word.text.trimLeft();
    final wordStart = offset + word.text.length - visible.length - leading;
    offset += word.text.length;
    if (visible.isEmpty) continue;
    if (wordStart > tailOffset) break;
    // Move the cut to the nearest authored token boundary the chip can fit.
    // The second page must start with the text sung at that same timestamp.
    if (glyphEnds.contains(wordStart) &&
        word.at > line.time &&
        previousAt != null &&
        word.at > previousAt) {
      boundary = (offset: wordStart, at: word.at);
    }
    previousAt = word.at;
  }
  return boundary;
}

_Windows _windows(String line, {int? compactEnd}) {
  final text = line.trim();
  final left = _prefix(text, _wideColumns);
  final fitsOneSide = text == left;
  final compact = compactEnd == null
      ? _prefix(text, _compactColumns)
      : text.substring(0, compactEnd).trimRight();
  final rest = text.substring(compact.length).trimLeft();
  return (
    first: (
      compact: compact,
      left: fitsOneSide ? '' : left,
      right: fitsOneSide
          ? left
          : _prefix(text.substring(left.length).trimLeft(), _wideColumns),
    ),
    tail: _prefix(rest, _compactColumns),
    tailOffset: text.length - rest.length,
  );
}

String _prefix(String text, int limit) {
  var columns = 0;
  var end = 0;
  var space = -1;
  var previous = '';
  for (final glyph in text.characters) {
    final isSpace = glyph.trim().isEmpty;
    final width = _glyphColumns(glyph);
    if (columns + width > limit) {
      // Keep a trailing Latin word together when a boundary fits the slot.
      if (space > 0 &&
          _latinWord.hasMatch(previous) &&
          _latinWord.hasMatch(glyph)) {
        end = space;
      }
      break;
    }
    if (isSpace) space = end;
    columns += width;
    end += glyph.length;
    previous = glyph;
  }
  return text.substring(0, end).trimRight();
}

int _glyphColumns(String glyph) =>
    glyph.runes.first < 0x80 || glyph == '’' ? 1 : 2;
