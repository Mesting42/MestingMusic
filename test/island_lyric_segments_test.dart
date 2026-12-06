import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/lyrics/domain/island_lyric_segments.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';

void main() {
  test('long lyrics use one stable excerpt across both wide slots', () {
    final frame = islandLyricFrame('在每个深夜穿梭直到天亮');
    expect(frame.compact, '在每个深夜穿');
    expect(frame.left, '在每个深');
    expect(frame.right, '夜穿梭直');
  });

  test('Android chip fits six Chinese characters in a page', () {
    expect(islandLyricFrame('那最柔软的角').compact, '那最柔软的角');
    expect(islandLyricFrame('那最柔软的角落').compact, '那最柔软的角');
    expect(islandLyricFrame('太久 太久 是否过了太久').compact, '太久 太久 是');
  });

  test('Xiaomi padding reserves six CJK cells on each page', () {
    expect(padIslandLyricSegment('一个字'), '一个字\u3000\u3000\u3000');
    expect(padIslandLyricSegment('那最柔软的角'), '那最柔软的角');
    expect(padIslandLyricSegment('爱A'), '爱A\u3000\u3000\u3000\u3000\u2007');
    expect(padIslandLyricSegment(''), '');
  });

  test('short phrases fit in the right slot with complete graphemes', () {
    final frame = islandLyricFrame(' 爱👩‍🎤  ');
    expect(frame, (compact: '爱👩‍🎤', left: '', right: '爱👩‍🎤'));
  });

  test('Latin lyrics prefer word boundaries without losing slot text', () {
    final frame = islandLyricFrame('Give me just an additional chance');
    expect(frame, (compact: 'Give me just', left: 'Give me', right: 'just an'));
  });

  test('long words and empty text produce bounded slot values', () {
    expect(islandLyricFrame('additional').compact, 'additional');
    expect(islandLyricFrame('extraordinary').compact, 'extraordinar');
    expect(islandLyricFrame(' '), (compact: '', left: '', right: ''));
  });

  test('the recorded English contraction stays whole across a timed turn', () {
    const line = LyricsLine(
      time: Duration.zero,
      text: "Baby,I'm enough.",
      words: [
        (text: "Baby,I'm ", at: Duration.zero),
        (text: 'enough.', at: Duration(milliseconds: 1800)),
      ],
    );
    String at(int ms) => timedIslandLyricFrame(
      line,
      position: Duration(milliseconds: ms),
      end: const Duration(seconds: 3),
    ).compact;
    expect(at(1799), "Baby,I'm");
    expect(at(1800), 'enough.');
    expect(at(2999), 'enough.');
  });

  test('an English line can send more than seven letters and spaces', () {
    const line = LyricsLine(time: Duration.zero, text: 'I have the cure.');
    String at(int ms) => timedIslandLyricFrame(
      line,
      position: Duration(milliseconds: ms),
      end: const Duration(seconds: 4),
    ).compact;
    expect(at(0), 'I have the');
    expect(at(3000), 'cure.');
  });

  test('eight characters wait for the seventh character timestamp', () {
    const line = LyricsLine(
      time: Duration.zero,
      text: '穿过大雨走向远方',
      words: [
        (text: '穿过大雨走', at: Duration.zero),
        (text: '向', at: Duration(milliseconds: 1830)),
        (text: '远方', at: Duration(milliseconds: 2410)),
      ],
    );
    IslandLyricFrame at(int ms) => timedIslandLyricFrame(
      line,
      position: Duration(milliseconds: ms),
      end: const Duration(seconds: 3),
    );
    expect(at(2409).compact, '穿过大雨走向');
    expect(at(2410).compact, '远方');
    expect(at(2999), at(2410));
    expect(at(2410).left, at(0).left);
    expect(at(2410).right, at(0).right);
  });

  test('line-only lyrics wait late and skip a turn on short lines', () {
    const line = LyricsLine(time: Duration.zero, text: '穿过大雨走向远方');
    String at(int ms, int end) => timedIslandLyricFrame(
      line,
      position: Duration(milliseconds: ms),
      end: Duration(milliseconds: end),
    ).compact;
    expect(at(2999, 4000), '穿过大雨走向');
    expect(at(3000, 4000), '远方');
    expect(at(999, 1000), '穿过大雨走向');
  });

  test('a multi-character token moves intact to the optional second page', () {
    const line = LyricsLine(
      time: Duration.zero,
      text: '穿过大雨走向远方',
      words: [
        (text: '穿过大雨', at: Duration.zero),
        (text: '走向远方', at: Duration(milliseconds: 3100)),
      ],
    );
    String at(int ms) => timedIslandLyricFrame(
      line,
      position: Duration(milliseconds: ms),
      end: const Duration(seconds: 4),
    ).compact;
    expect(at(3099), '穿过大雨');
    expect(at(3100), '走向远方');
  });

  test('a single timed token does not trigger an estimated turn', () {
    const line = LyricsLine(
      time: Duration.zero,
      text: '穿过大雨走向远方',
      words: [(text: '穿过大雨走向远方', at: Duration.zero)],
    );
    final frame = timedIslandLyricFrame(
      line,
      position: const Duration(milliseconds: 3900),
      end: const Duration(seconds: 4),
    );
    expect(frame.compact, '穿过大雨走向');
  });
}
