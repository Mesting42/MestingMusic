import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/shared/media/public_artwork_fetch.dart';

void main() {
  final cover = Uri.parse(
    'https://p1.music.126.net/6y-UleORITEDbvrOLV0Q8A==/5639395138885805.jpg?param=320y320',
  );
  final visited = <Uri>[];
  final client = MockClient((request) async {
    visited.add(request.url);
    return http.Response(
      'payload',
      request.url.host.startsWith('p5.') ? 200 : 404,
    );
  });

  setUp(visited.clear);

  Future<http.Response> fetch(Uri uri, {bool windows = true}) =>
      fetchPublicArtwork(
        client,
        uri,
        headers: const {'User-Agent': 'MestingMusic/1.0 (Artwork)'},
        timeout: const Duration(seconds: 4),
        neteaseFallback: windows,
      );

  test('the primary CDN TLS error still tries the alternate shard', () async {
    final tlsClient = MockClient((request) async {
      if (request.url.host == cover.host) {
        throw const HandshakeException('fixture');
      }
      return http.Response('image', 200);
    });
    final response = await fetchPublicArtwork(
      tlsClient,
      cover,
      headers: null,
      timeout: const Duration(seconds: 4),
      neteaseFallback: true,
    );
    expect(response.body, 'image');
  });

  test(
    'Windows retries the same public NetEase cover on the alternate CDN',
    () async {
      expect((await fetch(cover)).statusCode, 200);
      expect(visited, [cover, cover.replace(host: 'p5.music.126.net')]);
    },
  );

  test(
    'signed images and other platforms keep the original transport',
    () async {
      final signed = cover.replace(query: 'token=synthetic');
      final other = cover.replace(host: 'p1.example.com');
      expect((await fetch(signed)).statusCode, 404);
      expect((await fetch(other)).statusCode, 404);
      expect((await fetch(cover, windows: false)).statusCode, 404);
      expect(visited, [signed, other, cover]);
    },
  );
}
