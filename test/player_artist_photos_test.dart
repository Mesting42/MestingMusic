import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/player_artist_photos.dart';

void main() {
  test(
    'artist gallery reads only the recording photo field and caps candidates',
    () {
      expect(
        playerArtistPhotoUrls([
          [
            {
              'sizable_portrait': 'https://example.com/not-a-photo',
              'imgs': {
                '320': [
                  {'sizable_portrait': '//example.com/first'},
                  {'sizable_portrait': 'https://example.com/first'},
                  {'sizable_portrait': 'file:///invalid'},
                ],
                '1280': [
                  for (var i = 0; i < 15; i++)
                    {'sizable_portrait': 'https://example.com/photo-$i'},
                ],
              },
            },
          ],
        ]),
        [
          'https://example.com/first',
          for (var i = 0; i < 11; i++) 'https://example.com/photo-$i',
        ],
      );
      expect(playerArtistPhotoUrls({'unexpected': []}), isEmpty);
    },
  );
}
