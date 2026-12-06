import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/membership_badge.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_recovery.dart';
import 'package:mesting_music/features/music_platform/netease/netease_track_sources.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v114_workflows_test.dart' show eapiBody;
import 'netease_v118_data_test.dart' show response, session;

class _OfficialAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => session.identity;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('member source override expires on leaving the recording', () async {
    final container = ProviderContainer(
      overrides: [platformAccountProvider.overrideWith(_OfficialAccount.new)],
    );
    addTearDown(container.dispose);
    await container.read(platformAccountProvider.future);
    final sources = container.read(neteaseTrackSourcesProvider.notifier);
    final original = container.read(neteaseTrackSourcesProvider);
    NeteaseTrackSource preferred(String id, {bool member = true}) => container
        .read(neteaseTrackSourcesProvider)
        .forPlayback(id, officialByDefault: member);

    const first = 'netease_11', next = 'netease_22';
    expect(preferred(first), NeteaseTrackSource.official);
    final failed = sources.select(first, NeteaseTrackSource.kuwo);
    final latest = sources.select(first, NeteaseTrackSource.kuwo);
    sources.restore(failed, original, playingTrackId: first);
    expect(
      container.read(neteaseTrackSourcesProvider).ownsPlaybackChoice(latest),
      isTrue,
    );
    expect(preferred(first), NeteaseTrackSource.kuwo);
    expect(preferred(next), NeteaseTrackSource.official);
    sources.leaveTrack(first);
    expect(preferred(first), NeteaseTrackSource.official);
    expect(preferred(first, member: false), NeteaseTrackSource.kuwo);
  });

  for (final tier in [MembershipBadgeTier.vip, MembershipBadgeTier.svip]) {
    testWidgets('${tier.name} resolve, prewarm and retry stay official', (
      tester,
    ) async {
      final ids = <String>[];
      final api = NeteaseApi(
        MockClient((request) async {
          expect(request.url.path, '/eapi/song/enhance/player/url/v1');
          final id = eapiBody(request)['ids'] as String;
          ids.add(id);
          return response({
            'code': 200,
            'data': [
              if (id == '[33]')
                {'id': 33, 'code': 404}
              else
                {'url': 'https://media.example/song.mp3', 'level': 'standard'},
            ],
          });
        }),
      )..configure(session);
      late WidgetRef widgetRef;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            platformAccountProvider.overrideWith(_OfficialAccount.new),
            neteaseMusicRepositoryProvider.overrideWithValue(
              NeteaseMusicRepository(api),
            ),
            neteaseOfficialMembershipProvider.overrideWith(
              (ref) => NeteaseMembershipInfo(tier: tier),
            ),
            neteaseFallbackResolverProvider.overrideWith(
              (ref) => fail('Member playback must never initialize fallback'),
            ),
          ],
          child: Consumer(
            builder: (_, ref, _) {
              widgetRef = ref;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await widgetRef.read(platformAccountProvider.future);
      await widgetRef.read(neteaseOfficialMembershipProvider.future);

      Track song(int id) =>
          NeteaseMusicRepository.track({'id': id, 'name': '$id'})!;
      const quality = PlatformAudioQuality.standard;
      final first = await resolveNeteasePlayback(widgetRef, song(11), quality);
      final next = await resolveNeteasePlayback(
        widgetRef,
        song(22),
        quality,
        officialPreparation: true,
      );
      final retry = await resolveNeteasePlayback(
        widgetRef,
        song(22),
        quality,
        refreshSource: next,
      );
      expect(first.audioOrigin, AudioOrigin(AudioOrigin.netease, first.id));
      expect(retry.audioOrigin, AudioOrigin(AudioOrigin.netease, next.id));
      await expectLater(
        resolveNeteasePlayback(widgetRef, song(33), quality),
        throwsA(isA<NeteaseRecordingUnavailable>()),
      );
      expect(ids, ['[11]', '[22]', '[22]', '[33]']);
    });
  }

  test('a retryable tier prevents a definitive recording miss', () async {
    final api = NeteaseApi(
      MockClient((request) async {
        final level = eapiBody(request)['level'];
        return response({
          'code': 200,
          'data': [
            {'id': 33, 'code': level == 'exhigh' ? 503 : 404},
          ],
        });
      }),
    )..configure(session);
    final music = NeteaseMusicRepository(api);
    final song = NeteaseMusicRepository.track({'id': 33, 'name': 'Fixture'})!;
    await expectLater(
      music.resolve(song, PlatformAudioQuality.high),
      throwsA(
        isA<MusicPlatformException>().having(
          (error) => neteaseCanSkipPlaybackFailure(song, error),
          'automatic skip',
          false,
        ),
      ),
    );
  });
}
