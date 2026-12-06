import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/windows_playback_prefix.dart';
import 'package:mesting_music/shared/models/track.dart';

void main() {
  final track = Track(
    id: 'netease_1',
    title: 'Recorded song',
    artist: '',
    album: '',
    duration: const Duration(minutes: 3),
    audioAsset: 'https://example.test/music.mp3',
    coverAsset: '',
    lyricsAsset: '',
    source: TrackSource.netease,
  );

  test(
    'the decoder receives the saved prefix and exact remaining range',
    () async {
      final bytes = Uint8List.fromList(
        List.generate(100000, (index) => index % 251),
      );
      final sent = <String>[];
      await http.runWithClient(
        () async {
          final cache = WindowsPlaybackPrefix();
          await cache.warm('account-a', track);
          expect(cache.source('account-b', track, track), isNull);
          final source =
              // ignore: experimental_member_use
              cache.source('account-a', track, track) as StreamAudioSource;
          // ignore: experimental_member_use
          final joined = await source.request(0, 99000);
          final output = await joined.stream.expand((chunk) => chunk).toList();
          expect(output, Uint8List.sublistView(bytes, 0, 99000));
          expect(sent, ['bytes=0-98303', 'bytes=98304-98999']);
          cache.clear();
          expect(cache.source('account-a', track, track), isNull);
        },
        () => MockClient((request) async {
          final range = request.headers['Range']!;
          final parts = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(range)!;
          final start = int.parse(parts[1]!);
          final end = int.parse(parts[2]!);
          sent.add(range);
          if (start > 0) expect(request.headers['If-Range'], '"unchanged"');
          return http.Response.bytes(
            Uint8List.sublistView(bytes, start, end + 1),
            206,
            headers: {
              'content-range': 'bytes $start-$end/${bytes.length}',
              'content-type': 'audio/mpeg',
              'etag': '"unchanged"',
            },
          );
        }),
      );
    },
  );

  test('hosts ignoring ranges leave normal playback available', () async {
    await http.runWithClient(() async {
      final cache = WindowsPlaybackPrefix();
      await cache.warm('account-a', track);
      expect(cache.source('account-a', track, track), isNull);
    }, () => MockClient((_) async => http.Response('whole file', 200)));
  });
}
