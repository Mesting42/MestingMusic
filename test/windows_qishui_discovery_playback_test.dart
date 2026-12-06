import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_api.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_discovery_catalog.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_repository.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_windows_audio_decoder.dart';

import 'qishui_signed_api167_test.dart' show account, reply;

// Synthetic two-sample CENC, generated independently using Python AES-CTR.
// These fixtures contain neither real media nor a grant from a user account.
const _auth = 'nL8T9lSBHMlVhx36V7cdy1GBG/hXsRvgVacY6FaVGdtJog==';
const _wholeSamples =
    'AAAAEGZ0eXBNNEEgAAAAAAAAAOhtb292AAAA4HRyYWsAAADYbWRpYQAAANBtaW5mAAAAyHN0YmwAAACEc3RzZAAAAAAAAAABAAAAdGVuY2EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAUHNpbmYAAAAMZnJtYW1wNGEAAAAUc2NobQAAAABjZW5jAAAAAAAAAChzY2hpAAAAIHRlbmMAAAAAAAABCAAAAAAAAAAAAAAAAAAAAAAAAAAcc3RzegAAAAAAAAAAAAAAAgAAAFcAAABXAAAAIHNlbmMAAAAAAAAAAgEEBwoNEBMWCQwPEhUYGx4AAAC2bWRhdPD70s+YuBL/xzEMwrtHyRK0+c1zzB4xoyNU1Rh9ovsCVsG0p4BTgCdw60EVK1cgmWt0XCvWhjDkxmwEEojzaKx3WqKQbHfJpy5b2EPht7sf6v0O+FizhG4iXycZypDEWaj2799l588ZPxM0YBz1Ji/Sg/MUqHog9zS11gghIzHeHrqcPdSGNrreCo9+2mJOGDuy+f+m/Mwpbvepk8Wo+u1MHzS+yFv2h+5K9BJ0+A==';
const _subsamples =
    'AAAAEGZ0eXBNNEEgAAAAAAAAARRtb292AAABDHRyYWsAAAEEbWRpYQAAAPxtaW5mAAAA9HN0YmwAAACEc3RzZAAAAAAAAAABAAAAdGVuY2EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAUHNpbmYAAAAMZnJtYW1wNGEAAAAUc2NobQAAAABjZW5jAAAAAAAAAChzY2hpAAAAIHRlbmMAAAAAAAABEAAAAAAAAAAAAAAAAAAAAAAAAAAcc3RzegAAAAAAAAAAAAAAAgAAAFcAAABXAAAATHNlbmMAAAACAAAAAgEEBwoNEBMWGRwfIiUoKy4AAgAFAAAAHgAEAAAAMAkMDxIVGBseISQnKi0wMzYAAgAFAAAAHgAEAAAAMAAAALZtZGF0BBEeKzierCxlwYE/WqdaJqbiubFGM6LHKx1AVhyEP9/SeTzL2OXyXU7oVjYCy0zgfq3jgJQhXAck5Dogk+PYG8HVvCXURtBjoXGDC6D/qajFGQ7LMf5+Hyw5RlPF/XQRlxIbRLtt5PEOQK0og5gtQFnq927V6TEfhVjm8wANWPSFmi0IntnAQhg7vCq26bMLJnzPPWWEk5+sW/l4F6g+0/8A5orV1LpDHAltR1Qm';

const _flacWrapped =
    'AAAAEGZ0eXBNNEEgAAAAAAAAAUZtb292AAABPnRyYWsAAAE2bWRpYQAAAS5taW5mAAABJnN0YmwAAAC2c3RzZAAAAAAAAAABAAAApmVuY2EAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAMmRmTGEAAAAAgAAAIgABAgMEBQYHCAkKCwwNDg8QERITFBUWFxgZGhscHR4fICEAAABQc2luZgAAAAxmcm1hZkxhQwAAABRzY2htAAAAAGNlbmMAAAAAAAAAKHNjaGkAAAAgdGVuYwAAAAAAAAEQAAAAAAAAAAAAAAAAAAAAAAAAABxzdHN6AAAAAAAAAAAAAAACAAAAVwAAAFcAAABMc2VuYwAAAAIAAAACAQQHCg0QExYZHB8iJSgrLgACAAUAAAAeAAQAAAAwCQwPEhUYGx4hJCcqLTAzNgACAAUAAAAeAAQAAAAwAAAAtm1kYXQEER4rOJ6sLGXBgT9ap1ompuK5sUYzoscrHUBWHIQ/39J5PMvY5fJdTuhWNgLLTOB+reOAlCFcByTkOiCT49gbwdW8JdRG0GOhcYMLoP+pqMUZDssx/n4fLDlGU8X9dBGXEhtEu23k8Q5ArSiDmC1AWer3btXpMR+FWObzAA1Y9IWaLQie2cBCGDu8KrbpswsmfM89ZYSTn6xb+XgXqD7T/wDmitXUukMcCW1HVCY=';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'Windows unwraps official FLAC without changing metadata or samples',
    () {
      final input = base64Decode(_flacWrapped);
      final decoded = QishuiWindowsAudioDecoder.decode(input, _auth);
      expect(ascii.decode(decoded.take(4).toList()), 'fLaC');
      expect(
        sha256.convert(decoded).toString(),
        '3f7305b1554f0f8ce2f33934446da2759b9fa98671fc3d62701e02e258a423a4',
      );
      // A STREAMINFO block that does not fit in dfLa cannot become playable.
      final marker = ascii.decode(input, allowInvalid: true).indexOf('dfLa');
      input[marker + 11] = 35;
      expect(
        () => QishuiWindowsAudioDecoder.decode(input, _auth),
        throwsFormatException,
      );
    },
  );

  test(
    'Windows decoder matches independent whole-sample and subsample fixtures',
    () {
      for (final (encoded, digest) in [
        (
          _wholeSamples,
          '98b5e6cd0b373a30ea19d479591a67a1ae0ad143a1e60a8519adbd13d54ee8f0',
        ),
        (
          _subsamples,
          '8450642a396dc0dfdd49b1dc19c1a85b23d5d3cce9fc140fa5275c43dc4b0b79',
        ),
      ]) {
        expect(
          sha256
              .convert(
                QishuiWindowsAudioDecoder.decode(base64Decode(encoded), _auth),
              )
              .toString(),
          digest,
        );
      }
    },
  );

  test(
    'Windows verifies authorized data before returning bytes from the worker',
    () async {
      final dir = await Directory.systemTemp.createTemp('mesting-soda-fixture');
      final file = await File(
        '${dir.path}/audio.source',
      ).writeAsBytes(base64Decode(_wholeSamples));
      addTearDown(() async {
        await file.delete();
        await dir.delete();
      });
      expect(
        await QishuiWindowsAudioDecoder.prepare(
          file,
          _auth,
          Completer<void>().future,
        ),
        QishuiWindowsAudioDecoder.decode(base64Decode(_wholeSamples), _auth),
      );
      await expectLater(
        QishuiWindowsAudioDecoder.prepare(
          file,
          'invalid',
          Completer<void>().future,
        ),
        throwsA(
          isA<QishuiException>().having(
            (error) => error.kind,
            'kind',
            QishuiFailureKind.format,
          ),
        ),
      );
      await expectLater(
        QishuiWindowsAudioDecoder.prepare(file, _auth, Future<void>.value()),
        throwsA(
          isA<QishuiException>().having(
            (error) => error.kind,
            'kind',
            QishuiFailureKind.cancelled,
          ),
        ),
      );
      final bytes = base64Decode(_subsamples);
      expect(
        () => QishuiWindowsAudioDecoder.decode(
          Uint8List.sublistView(bytes, 0, bytes.length - 1),
          _auth,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'Windows catalog reads real chart rows and categorized playlists',
    () async {
      final api = QishuiApi(
        MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.host, 'api.qishui.com');
          if (request.url.path == '/luna/pc/discover') {
            return reply({
              'blocks': [
                {'type': 'discover_feed_playlist', 'inner_block': []},
                {
                  'type': 'discover_top_song_list',
                  'inner_block': [
                    {
                      'title': '热歌榜',
                      'inner_block_id': 'chart1',
                      'resources': [
                        {
                          'entity': {
                            'ranked_track': {
                              'track': {
                                'id': 'recording1',
                                'name': '排行歌曲',
                                'duration': 190000,
                              },
                            },
                          },
                        },
                      ],
                    },
                  ],
                },
              ],
            });
          }
          expect(request.url.path, '/luna/pc/feed/playlist-square');
          expect(jsonDecode(request.body), {'category_id': 12});
          return reply({
            'data': {
              'categories': [
                {'id': 12, 'name': '民谣'},
              ],
              'items': [
                {
                  'entity': {
                    'playlist': {'id': 'list1', 'title': '民谣精选'},
                  },
                },
                {
                  'entity': {
                    'playlist': {
                      'id': 'private',
                      'title': '私有',
                      'is_private': true,
                    },
                  },
                },
              ],
            },
          });
        }),
      )..configure(account());
      addTearDown(api.dispose);
      final catalog = QishuiDiscoveryCatalog(QishuiRepository(api));
      final abort = Completer<void>();
      final chart = (await catalog.charts(abort.future)).single;
      expect(chart.title, '热歌榜');
      expect(
        chart.tracks.single.audioAsset,
        'mesting-platform://qishui/recording1',
      );
      final square = await catalog.playlistSquare(12, abort.future);
      expect(square.categories.single.title, '民谣');
      expect(square.playlists.single.id, 'list1');
    },
  );
}
