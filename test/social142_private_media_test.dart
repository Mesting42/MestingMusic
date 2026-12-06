import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_chat_media_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_content.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_chat_song.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_private_message.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = PlatformSession(
  userId: '12345',
  token: 'fixture-lite',
  kugouStandardToken: 'fixture-main',
);
const _hash = '0123456789abcdef0123456789abcdef';
const _track = Track(
  id: 'kugou_$_hash',
  title: '测试歌曲',
  artist: '测试歌手',
  album: '',
  duration: Duration(minutes: 3),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
  source: TrackSource.kugou,
  platformSongId: '987654321',
);
final _png = Uint8List.fromList([137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13]);

http.Response _ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'data': data}),
  200,
  headers: {'content-type': 'application/json'},
);

KugouSocialApi _api(
  Future<http.Response> Function(http.Request) handler, {
  PlatformSession? Function()? identity,
}) => KugouSocialApi(
  KugouOfficialApi(
    client: MockClient(handler),
    currentIdentity: identity ?? () => _owner,
    device: () async => {
      'mid': 'test-mid',
      'uuid': 'test-uuid',
      'dfid': 'test-dfid',
    },
    clock: () => DateTime.fromMillisecondsSinceEpoch(1794744000000),
  ),
);

void main() {
  test(
    'photo grant and normal BSS upload use the observed imagemsg contract',
    () async {
      final requests = <http.Request>[];
      final repository = KugouChatMediaRepository(
        _api((request) async {
          requests.add(request);
          return requests.length == 1
              ? _ok({'authorization': 'upload-grant'})
              : _ok({
                  'x-bss-bucket': 'imagemsg',
                  'x-bss-filename': 'photo.png',
                });
        }),
      );
      final image = await repository.uploadImage(
        _owner,
        _png,
        width: 640,
        height: 480,
      );
      expect(requests.length, 2);
      final grant = requests.first;
      expect(grant.url.host, 'bsstrackercdngz.kugou.com');
      expect(grant.url.query.split('&'), contains('filename='));
      expect(grant.url.queryParameters['bucket'], 'imagemsg');
      expect(grant.url.queryParameters['token'], 'fixture-main');
      // Fixed independently computed vectors catch accidentally using voicemsg
      // verification material or signing the binary instead of the empty body.
      expect(
        grant.url.queryParameters['buVerifyCode'],
        '35b67a34b610dbfc28165c0647c9dd18',
      );
      expect(
        grant.url.queryParameters['signature'],
        '171b33aeb31ce0880200d0b00e6f80a3',
      );
      final upload = requests.last;
      expect(upload.url.host, 'bssul.service.kugou.com');
      expect(upload.url.path, '/v3/upload');
      expect(upload.url.queryParameters['extendname'], 'png');
      expect(upload.url.queryParameters['body_empty'], '1');
      expect(
        upload.url.queryParameters['signature'],
        '3f2550fcad34702ce70ec94354163283',
      );
      expect(upload.bodyBytes, _png);
      expect(upload.headers['content-type'], 'application/octet-stream');
      expect(image.uri.toString(), 'http://imagemsg.bssdl.kugou.com/photo.png');
      expect(image.width, 640);
      expect(image.height, 480);
      final payload = KugouPrivateMessage.image(image, nickname: '甲');
      expect(payload['msgtype'], 202);
      expect(payload['isOriginal'], false);
      expect(payload.containsKey('locPath'), false);
    },
  );

  test('upload rejection stops before submitting image bytes', () async {
    var calls = 0;
    final repository = KugouChatMediaRepository(
      _api((request) async {
        calls++;
        return http.Response(
          jsonEncode({'status': 0, 'error_code': 20006}),
          200,
        );
      }),
    );
    await expectLater(
      repository.uploadImage(_owner, _png, width: 20, height: 10),
      throwsA(
        isA<KugouOfficialException>().having(
          (e) => e.serviceCode,
          'serviceCode',
          20006,
        ),
      ),
    );
    expect(calls, 1);
  });

  test('account change during authorization prevents binary upload', () async {
    PlatformSession? identity = _owner;
    var calls = 0;
    final repository = KugouChatMediaRepository(
      _api((request) async {
        calls++;
        identity = const PlatformSession(userId: '99999', token: 'another');
        return _ok({'authorization': 'upload-grant'});
      }, identity: () => identity),
    );
    await expectLater(
      repository.uploadImage(_owner, _png, width: 20, height: 10),
      throwsA(isA<KugouOfficialException>()),
    );
    expect(calls, 1);
  });

  test(
    'a different bucket receipt and non-image bytes cannot create a photo',
    () async {
      var calls = 0;
      final repository = KugouChatMediaRepository(
        _api((request) async {
          calls++;
          return calls == 1
              ? _ok({'authorization': 'upload-grant'})
              : _ok({
                  'x-bss-bucket': 'voicemsg',
                  'x-bss-filename': 'photo.png',
                });
        }),
      );
      await expectLater(
        repository.uploadImage(_owner, _png, width: 20, height: 10),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(calls, 2);
      await expectLater(
        repository.uploadImage(_owner, Uint8List(12), width: 20, height: 10),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(calls, 2);
    },
  );

  test('type 251 song cards round-trip the catalogue hash and mix ID', () {
    final payload = KugouPrivateMessage.song(_track, nickname: '甲');
    expect(payload['msgtype'], 251);
    expect(payload['alert'], '[分享歌曲]');
    final song = KugouChatSong.fromPayload(251, payload)!;
    expect(song.hash, _hash);
    expect(song.track.duration, const Duration(minutes: 3));
    expect(song.track.platformSongId, '987654321');
    expect(song.track.audioAsset, 'mesting-platform://kugou/kugou_$_hash');
    expect(KugouChatSong.fromPayload(201, payload), null);
    expect(
      KugouChatSong.fromPayload(251, {
        'data': jsonEncode(payload['data']),
      })!.title,
      '测试歌曲',
    );
    expect(
      KugouChatSong.fromPayload(251, {
        'data': {'songid': 'https://example.com', 'songname': '测试'},
      }),
      null,
    );
  });

  test(
    'song submission uses ordinary tuid/message route with acknowledged ID',
    () async {
      late Map<String, dynamic> submitted;
      final repository = KugouSocialRepository(
        _api((request) async {
          expect(request.url.path, '/msg.mobile/v1/chat/send');
          submitted = jsonDecode(request.body) as Map<String, dynamic>;
          return _ok({'msgid': '1234567'});
        }),
      );
      final target = NoticeTarget(
        kind: NoticeTargetKind.conversation,
        id: '54321',
        tag: NoticeTarget.kugouConversationTag('12345', '54321'),
      );
      expect(await repository.sendSong(_owner, target, _track), '1234567');
      expect(submitted['tuid'], 54321);
      final message = submitted['message'] as Map;
      expect(message['msgtype'], 251);
      expect((message['data'] as Map)['songid'], _hash);
    },
  );

  test('all shipped emoji names resolve through the composer asset table', () {
    expect(KugouChatContent.emojiNames.length, 97);
    for (final name in KugouChatContent.emojiNames) {
      expect(KugouChatContent.emojiAsset(name), isNotNull);
    }
    expect(KugouChatContent.emojiAsset('不存在的表情'), null);
  });
}
