import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_profile_background.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_profile_background.dart';
import 'package:mesting_music/shared/widgets/beta_page_route_observer.dart';

const _owner = PlatformSession(userId: '12345', token: 'fixture');

class _Video extends VideoPlayerPlatform {
  final events = StreamController<VideoEvent>.broadcast();
  final volumes = <double>[];
  final looping = <bool>[];
  int plays = 0, pauses = 0, disposals = 0;
  bool? mixes;

  @override
  Future<void> init() async {}
  @override
  Future<int?> createWithOptions(VideoCreationOptions options) async => 1;
  @override
  Future<void> setMixWithOthers(bool mixWithOthers) async =>
      mixes = mixWithOthers;
  @override
  Stream<VideoEvent> videoEventsFor(int playerId) {
    scheduleMicrotask(
      () => events.add(
        VideoEvent(
          eventType: VideoEventType.initialized,
          duration: const Duration(seconds: 30),
          size: const Size(1280, 720),
        ),
      ),
    );
    return events.stream;
  }

  @override
  Widget buildViewWithOptions(VideoViewOptions options) =>
      const ColoredBox(color: Colors.blue);
  @override
  Future<void> setVolume(int playerId, double volume) async =>
      volumes.add(volume);
  @override
  Future<void> setLooping(int playerId, bool value) async => looping.add(value);
  @override
  Future<void> play(int playerId) async => plays++;
  @override
  Future<void> pause(int playerId) async => pauses++;
  @override
  Future<Duration> getPosition(int playerId) async => Duration.zero;
  @override
  Future<void> dispose(int playerId) async {
    disposals++;
    await events.close();
  }
}

void main() {
  test('profile media and guest list use their target identities', () async {
    final repository = KugouSocialRepository(
      KugouSocialApi(
        KugouOfficialApi(
          currentIdentity: () => _owner,
          device: () async => {'mid': 'mid', 'uuid': 'uuid', 'dfid': 'dfid'},
          client: MockClient((request) async {
            final body = jsonDecode(request.body) as Map;
            expect(body['userid'], 12345);
            expect(body['t_userid'], 54321);
            expect(body['p'], isNotEmpty);
            expect(body.containsKey('params'), isFalse);
            if (request.url.path == '/v1/get_ta_multi_bg') {
              return http.Response(
                jsonEncode({
                  'status': 1,
                  'data': {
                    'pics': [
                      {'img_url': 'https://imge.kugou.com/still.jpg'},
                    ],
                    'video': {
                      'cover': 'https://imge.kugou.com/video.jpg',
                      'url': 'https://video.kugou.com/profile.mp4',
                    },
                  },
                }),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            expect(
              request.url.path,
              anyOf('/v2/t_fans_list', '/v3/t_follow_list'),
            );
            return http.Response(
              jsonEncode({
                'status': 1,
                'data': {
                  'total': 1,
                  'lists': [
                    {'userid': 98765, 'nickname': '公开听友'},
                  ],
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        ),
      ),
    );
    final media = await repository.profileBackground(_owner, '54321');
    expect(media.image, 'https://imge.kugou.com/video.jpg');
    expect(media.video, 'https://video.kugou.com/profile.mp4');
    for (final group in [KugouContacts.fans, KugouContacts.following]) {
      final page = await repository.profileContacts(_owner, '54321', group);
      expect(page.contacts.single.id, '98765');
      expect(page.total, 1);
      expect(page.hasMore, isFalse);
    }
  });

  testWidgets('profile video stays muted and follows app and page visibility', (
    tester,
  ) async {
    final original = VideoPlayerPlatform.instance;
    final video = _Video();
    VideoPlayerPlatform.instance = video;
    addTearDown(() => VideoPlayerPlatform.instance = original);
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigator,
        navigatorObservers: [BetaPageRouteObserver()],
        home: const SizedBox(
          width: 390,
          height: 320,
          child: KugouProfileBackgroundView(
            owner: '54321',
            fallback: '',
            media: KugouProfileBackground(
              video: 'https://video.kugou.com/profile.mp4',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(video.mixes, isTrue);
    expect(video.volumes, isNotEmpty);
    expect(video.volumes.every((volume) => volume == 0), isTrue);
    expect(video.looping.last, isTrue);
    expect(video.plays, greaterThan(0));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(video.pauses, greaterThan(0));
    final plays = video.plays;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(video.plays, greaterThan(plays));
    final pauses = video.pauses;
    unawaited(
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('另一页')),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(video.pauses, greaterThan(pauses));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(video.disposals, 1);
    expect(tester.takeException(), isNull);
  });
}
