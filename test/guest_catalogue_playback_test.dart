import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart' show CupertinoButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/persistence/playback_persistence_controller.dart';
import 'package:mesting_music/features/auth/beta_account_choice.dart';
import 'package:mesting_music/features/experience/presentation/music_functions_page.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_providers.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/guest_platform.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_api.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_repository.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v116_recovery_test.dart' show mp3Response;
import 'qishui_protocol_test.dart' show sodaRecording;
import 'support/no_music_account_fixture.dart';

class _PlaybackOwners extends Fake implements PlaybackPersistenceController {
  final steps = <String>[];

  @override
  Future<void> preparePlatformSwitch(String nextOwnerId) async {
    steps.add('save:$nextOwnerId');
  }

  @override
  Future<void> activateOwner(String ownerId) async {
    steps.add('restore:$ownerId');
  }
}

http.Response _reply(Map<String, Object?> data) => http.Response(
  jsonEncode(data),
  200,
  headers: {'content-type': 'application/json'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final platform in [MusicPlatform.netease, MusicPlatform.kugou]) {
    testWidgets(
      '${platform.name} guests see the regular function tiles',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          BetaAccountChoiceController.preferenceKey: 'guest',
          'guest_catalogue_platform': platform.name,
        });
        final preferences = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWith(NoMusicAccountFixture.new),
          ],
        );
        addTearDown(container.dispose);
        await container.read(platformAccountProvider.future);
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: Scaffold(body: MusicFunctionsPage()),
            ),
          ),
        );
        await tester.pump();
        expect(find.text('功能'), findsOneWidget);
        final localMusic = find.byKey(const ValueKey('function-本地音乐'));
        expect(tester.widget<CupertinoButton>(localMusic).onPressed, isNotNull);
        final fm = find.byKey(const ValueKey('function-私人 FM'));
        expect(tester.widget<CupertinoButton>(fm).onPressed, isNull);
        expect(
          find.descendant(of: fm, matching: find.text('请先登录')),
          findsOneWidget,
        );
        final accountTile = platform == MusicPlatform.netease ? '历史日推' : '一起听';
        expect(
          find.byKey(ValueKey('function-$accountTile'), skipOffstage: false),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.android,
        TargetPlatform.windows,
      }),
    );
  }

  test(
    'guest catalogue switches and restores a queue without selecting an account',
    () async {
      SharedPreferences.setMockInitialValues({
        BetaAccountChoiceController.preferenceKey: 'guest',
      });
      final preferences = await SharedPreferences.getInstance();
      final playback = _PlaybackOwners();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          playbackPersistenceControllerProvider.overrideWithValue(playback),
          platformAccountProvider.overrideWith(NoMusicAccountFixture.new),
        ],
      );
      addTearDown(container.dispose);
      await container.read(platformAccountProvider.future);
      expect(container.read(activeGuestPlatformProvider), MusicPlatform.kugou);
      await container
          .read(guestPlatformProvider.notifier)
          .select(MusicPlatform.netease);
      expect(
        container.read(activeGuestPlatformProvider),
        MusicPlatform.netease,
      );
      expect(
        container.read(betaAccountChoiceProvider),
        BetaAccountChoice.guest,
      );
      expect(container.read(platformAccountProvider).value, isNull);
      expect(playback.steps, ['save:guest:netease', 'restore:guest:netease']);
      expect(container.read(qishuiNavigationProvider), isFalse);
      await container
          .read(guestPlatformProvider.notifier)
          .select(MusicPlatform.qishui);
      expect(container.read(qishuiNavigationProvider), isTrue);
      expect(
        const GuestPlatformLoginRequired(MusicPlatform.qishui).message,
        '请先登录',
      );
    },
  );

  test(
    'NetEase guest uses the official URL and marks the official trial',
    () async {
      var requests = 0;
      final api = NeteaseApi(
        MockClient((request) async {
          requests++;
          expect(request.url.host, endsWith('.music.163.com'));
          expect(request.url.path, endsWith('/song/enhance/player/url/v1'));
          expect(request.headers['cookie'] ?? '', isNot(contains('MUSIC_U=')));
          return _reply({
            'code': 200,
            'data': [
              {
                'id': 459001,
                'url': 'https://m1.music.126.net/trial.mp3',
                'time': 30000,
                'freeTrialInfo': {'start': 0, 'end': 30},
              },
            ],
          });
        }),
      );
      final music = NeteaseMusicRepository(api);
      const song = Track(
        id: 'netease_459001',
        title: '公开检索结果',
        artist: 'Fixture',
        album: '',
        duration: Duration(seconds: 180),
        audioAsset: '',
        coverAsset: '',
        lyricsAsset: '',
        source: TrackSource.netease,
      );
      final resolved = await music.resolve(
        song,
        PlatformAudioQuality.standard,
        guest: true,
      );
      expect(resolved.isPreview, isTrue);
      expect(resolved.audioAsset, 'https://m1.music.126.net/trial.mp3');
      expect(requests, 1);
    },
  );

  test(
    'Qishui guest only uses public media reads and can play a returned clip',
    () async {
      final paths = <String>[];
      final api = QishuiApi(
        MockClient((request) async {
          expect(request.headers['cookie'], isNull);
          expect(request.headers['authorization'], isNull);
          paths.add(request.url.path);
          if (request.url.path == '/luna/media_v2') {
            return _reply({
              'status_code': 0,
              'track_player': {
                'url_player_info': 'https://vod-luna.douyin.com/player',
              },
            });
          }
          if (request.url.path == '/player') {
            return _reply({
              'Result': {
                'Data': {
                  'PlayInfoList': [
                    {
                      'MainPlayUrl': 'https://audio.example.test/preview',
                      'Duration': 30,
                      'Bitrate': 128000,
                      'Format': 'mp3',
                    },
                  ],
                },
              },
            });
          }
          return mp3Response(30);
        }),
        context: () async => const {},
        trackPlaybackOwner: false,
      );
      addTearDown(api.dispose);
      final music = QishuiRepository(api, guest: true);
      await expectLater(
        () => music.call('/luna/me', get: true),
        throwsA(isA<QishuiException>()),
      );
      await expectLater(
        () => music.call('/luna/media_v2', write: true),
        throwsA(isA<QishuiException>()),
      );
      expect(paths, isEmpty);
      final resolved = await music.resolve(
        sodaRecording(),
        requireQuality: false,
      );
      expect(resolved.isPreview, isTrue);
      expect(resolved.audioAsset, 'https://audio.example.test/preview');
      expect(paths, ['/luna/media_v2', '/player', '/preview']);
    },
  );
}
