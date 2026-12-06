import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/guest_catalogue.dart';
import 'package:mesting_music/features/music_platform/membership_badge_provider.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_controller.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_rights.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v114_workflows_test.dart' show FakeTogetherPlayer;
import 'playback_transition_test.dart' show Decoder, tune, until;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('房间匿名官方音源拒绝试听和超出共同权限的档位', () async {
    final levels = <String>[];
    const song = Track(
      id: 'netease_17',
      platformSongId: '17',
      source: TrackSource.netease,
      title: 'Fixture',
      artist: 'Fixture',
      album: '',
      duration: Duration(minutes: 4),
      coverAsset: '',
      audioAsset: '',
      lyricsAsset: '',
    );
    final music = NeteaseMusicRepository(
      NeteaseApi(
        MockClient((request) async {
          final level = levels.isEmpty ? 'exhigh' : 'higher';
          levels.add(level);
          return http.Response(
            jsonEncode({
              'code': 200,
              'data': [
                {
                  'id': 17,
                  'level': level,
                  'url': 'https://example.invalid/audio.mp3',
                  'time': level == 'exhigh' ? 30000 : 240000,
                  if (level == 'exhigh')
                    'freeTrialInfo': {'start': 0, 'end': 30},
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }),
      ),
    );
    expect(
      await music.resolveTogetherPublic(
        song,
        PlatformAudioQuality.hiRes,
        strict: true,
        current: () => true,
      ),
      isNull,
    );
    expect(levels, isEmpty);
    final resolved = await music.resolveTogetherPublic(
      song,
      PlatformAudioQuality.high,
      strict: false,
      current: () => true,
    );
    expect(levels, ['exhigh', 'higher']);
    expect(resolved?.playbackQuality, PlatformAudioQuality.higher.code);
    expect(resolved?.isPreview, isFalse);
  });

  test('一起听仅在双方会员已确认时保留会员权限，离房清除房间限制', () async {
    var inRoom = true;
    var rosterPresent = false;
    var peerPresent = false;
    bool ownMember = true;
    Object? peerVip = 11;
    final modes = <bool>[];
    final api =
        NeteaseApi(
          MockClient((request) async {
            final path = request.url.path;
            final data = <String, Object?>{};
            if (path.endsWith('/status/get')) {
              data['inRoom'] = inRoom;
              if (inRoom) {
                data['roomInfo'] = {
                  'roomId': 'fixture-room',
                  if (rosterPresent)
                    'roomUsers': [
                      {
                        'user': {'userId': 7, 'nickname': '我'},
                      },
                      if (peerPresent)
                        {
                          'user': {
                            'userId': 8,
                            'nickname': '音乐朋友',
                            'vipType': ?peerVip,
                          },
                        },
                    ],
                };
              }
            }
            return http.Response(
              jsonEncode({'code': 200, 'data': data}),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
        )..configure(
          const NeteaseSession(
            userId: '7',
            nickname: '我',
            cookies: {'MUSIC_U': 'fixture'},
            deviceId: 'fixture',
          ),
        );
    final music = NeteaseMusicRepository(api);
    final player = FakeTogetherPlayer();
    final messages = NeteaseMessagesRepository(music);
    final room = NeteaseTogetherController(
      music: music,
      messages: messages,
      player: player,
      isCurrent: () => true,
      automaticTimer: false,
      ownMembership: () async => ownMember,
      applyRights: (limited, current) async {
        expect(current(), isTrue);
        modes.add(limited);
      },
    );
    addTearDown(room.dispose);
    addTearDown(messages.dispose);
    addTearDown(player.close);
    await room.restore();
    expect(room.active, isTrue);
    expect(room.playingTogether, isFalse);
    expect(modes, [false], reason: 'a missing initial roster is not a join');
    rosterPresent = true;
    await room.restore();
    expect(room.playingTogether, isFalse);
    expect(modes.last, isFalse);
    peerPresent = true;
    await room.restore();
    expect(room.playingTogether, isTrue);
    expect(modes.last, isFalse, reason: room.error);
    peerVip = 0;
    await room.restore();
    expect(modes.last, isTrue);
    peerVip = null;
    await room.restore();
    expect(modes.last, isTrue, reason: 'an unconfirmed friend stays limited');
    peerVip = 11;
    await room.restore();
    expect(modes.last, isFalse);
    ownMember = false;
    await room.restore();
    expect(modes.last, isTrue);
    rosterPresent = false;
    await room.restore();
    expect(room.playingTogether, isTrue);
    expect(modes.last, isTrue, reason: 'omitted roster is not a departure');
    rosterPresent = true;
    peerPresent = false;
    await room.restore();
    expect(room.active, isTrue);
    expect(room.playingTogether, isFalse);
    expect(modes.last, isFalse, reason: 'the actual peer left the room');
    peerPresent = true;
    await room.end();
    expect(modes.last, isFalse);
    ownMember = true;
    peerVip = 0;
    await room.restore();
    expect(modes.last, isTrue);
    inRoom = false;
    await room.restore();
    expect(
      modes.last,
      isFalse,
      reason: 'server-confirmed exit restores rights',
    );
  });

  testWidgets('房内自动补源独立于本地开关，离房恢复官方解析', (tester) async {
    SharedPreferences.setMockInitialValues({NeteaseFallbackSetting.key: false});
    final prefs = await SharedPreferences.getInstance();
    const session = NeteaseSession(
      userId: '7',
      nickname: '会员',
      cookies: {'MUSIC_U': 'test-fixture'},
      deviceId: 'fixture',
    );
    final publicClient = MockClient(
      (_) async => _reply({
        'code': 200,
        'data': [
          {'id': 17, 'level': 'standard', 'url': null},
        ],
      }),
    );
    final signedClient = MockClient(
      (_) async => _reply({
        'code': 200,
        'data': [
          {
            'id': 17,
            'level': 'lossless',
            'url': 'https://example.invalid/membership.flac',
            'time': 240000,
          },
        ],
      }),
    );
    final noNetwork = MockClient(
      (_) async => throw StateError('unexpected media request'),
    );
    final fallback = _PublicFallback(noNetwork);
    addTearDown(publicClient.close);
    addTearDown(signedClient.close);
    addTearDown(noNetwork.close);
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        platformAccountProvider.overrideWith(_Account.new),
        usesNeteaseProvider.overrideWithValue(true),
        guestNeteaseRepositoryProvider.overrideWithValue(
          NeteaseMusicRepository(NeteaseApi(publicClient)),
        ),
        neteaseMusicRepositoryProvider.overrideWithValue(
          NeteaseMusicRepository(NeteaseApi(signedClient)..configure(session)),
        ),
        neteasePrefersOfficialPlaybackProvider.overrideWithValue(true),
        neteaseTogetherPublicFallbackProvider.overrideWithValue(fallback),
      ],
    );
    addTearDown(container.dispose);
    await container.read(platformAccountProvider.future);
    late WidgetRef ref;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, widgetRef, _) {
            ref = widgetRef;
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    const song = Track(
      id: 'netease_17',
      platformSongId: '17',
      source: TrackSource.netease,
      title: 'Fixture',
      artist: 'Fixture',
      album: '',
      duration: Duration(minutes: 4),
      coverAsset: '',
      audioAsset: 'https://example.invalid/private.flac',
      lyricsAsset: '',
    );
    expect(container.read(neteaseFallbackEnabledProvider), isFalse);
    final rights = container.read(neteaseTogetherLimitedProvider.notifier);
    rights.update(true);

    final limited = await resolveNeteasePlayback(
      ref,
      song,
      PlatformAudioQuality.lossless,
    );
    expect(limited.audioAsset, 'https://example.invalid/shared.mp3');
    expect(limited.playbackQuality, PlatformAudioQuality.high.code);
    expect(fallback.calls, 1);

    await expectLater(
      resolveNeteasePlayback(
        ref,
        song,
        PlatformAudioQuality.lossless,
        requireQuality: true,
      ),
      throwsA(isA<MusicPlatformException>()),
    );
    expect(fallback.calls, 1);

    final standard = await resolveNeteasePlayback(
      ref,
      song,
      PlatformAudioQuality.standard,
      requireQuality: true,
    );
    expect(standard.playbackQuality, PlatformAudioQuality.standard.code);
    expect(fallback.calls, 2);

    rights.update(false);
    final restored = await resolveNeteasePlayback(
      ref,
      song,
      PlatformAudioQuality.lossless,
    );
    expect(restored.audioAsset, 'https://example.invalid/membership.flac');
    expect(restored.playbackQuality, PlatformAudioQuality.lossless.code);
    expect(container.read(neteaseFallbackEnabledProvider), isFalse);
    expect(fallback.calls, 2);
  });

  for (final autoplay in [true, false]) {
    test('重新打开同一首歌保留进度和播放状态（autoplay=$autoplay）', () async {
      final decoder = Decoder();
      final handler = MestingAudioHandler(tracks: [], player: decoder);
      addTearDown(handler.debugDispose);
      var roomActive = true;
      handler.configureSynchronizedPlayback(() => roomActive);
      final song = tune('room-song');
      final upcoming = tune('upcoming');
      handler.configureTrackPlaybackResolver((track) async {
        return track.copyWith(
          audioAsset: roomActive
              ? 'https://example.invalid/public.mp3'
              : 'https://example.invalid/member.mp3',
        );
      });
      await handler.replaceQueue([song, upcoming], autoplay: autoplay);
      if (autoplay) await until(() => decoder.active);
      const resumeAt = Duration(seconds: 42);
      await handler.seek(resumeAt);

      roomActive = false;
      await handler.reloadSynchronizedSource(current: () => true);

      expect(handler.mediaItem.value?.id, song.id);
      expect(handler.queue.value.map((item) => item.id), [
        song.id,
        upcoming.id,
      ]);
      expect(
        handler.trackForId(song.id)?.audioAsset,
        'https://example.invalid/member.mp3',
      );
      expect(handler.currentPosition, resumeAt);
      expect(decoder.active, autoplay);
    });
  }
  test('离房后恢复房内无法播放的歌曲及原有进度', () async {
    final decoder = Decoder();
    final handler = MestingAudioHandler(tracks: [], player: decoder);
    addTearDown(handler.debugDispose);
    var roomActive = false;
    handler.configureSynchronizedPlayback(() => roomActive);
    final song = tune('member-recording');
    handler.configureTrackPlaybackResolver((track) async {
      if (roomActive) {
        throw const PlaybackContinuationException('找不到共同可用的完整音源');
      }
      return track;
    });
    await handler.replaceQueue([song]);
    const resumeAt = Duration(seconds: 42);
    await handler.seek(resumeAt);

    roomActive = true;
    await expectLater(
      handler.reloadSynchronizedSource(current: () => true),
      throwsA(isA<PlaybackContinuationException>()),
    );
    expect(decoder.active, isFalse);
    expect(handler.currentPosition, resumeAt);

    roomActive = false;
    await handler.reloadSynchronizedSource(current: () => true);
    expect(handler.mediaItem.value?.id, song.id);
    expect(handler.currentPosition, resumeAt);
    expect(decoder.active, isFalse);
  });

  test('A delayed room reload cannot replace a newer selected song', () async {
    final decoder = Decoder();
    final handler = MestingAudioHandler(tracks: [], player: decoder);
    addTearDown(handler.debugDispose);
    final first = tune('old-recording');
    final next = tune('new-recording');
    final lookupStarted = Completer<void>();
    final pending = Completer<Track>();
    var hold = false;
    handler.configureTrackPlaybackResolver((track) async {
      if (hold && track.id == first.id) {
        lookupStarted.complete();
        return pending.future;
      }
      return track;
    });
    handler.configureSynchronizedPlayback(() => true);
    await handler.replaceQueue([first]);
    hold = true;

    final reload = handler.reloadSynchronizedSource(current: () => true);
    await lookupStarted.future;
    expect(decoder.active, isFalse);
    await handler.replaceQueue([next]);
    pending.complete(first);
    await reload;

    expect(handler.mediaItem.value?.id, next.id);
    expect(decoder.active, isTrue);
  });

  test('an explicit quality selection can bind a deferred recording', () async {
    final decoder = Decoder();
    final handler = MestingAudioHandler(tracks: [], player: decoder);
    addTearDown(handler.debugDispose);
    final song = tune('deferred');
    const position = Duration(seconds: 8);
    await handler.restoreSession(
      tracks: [song],
      currentIndex: 0,
      position: position,
      mode: PlaybackMode.sequential,
      deferSource: true,
    );
    expect(handler.loadedPlayback.track, isNull);

    final applied = await handler.refreshVerifiedSource(
      (track) async => track.copyWith(playbackQuality: 'high'),
    );

    expect(applied, isTrue);
    expect(handler.loadedPlayback.track?.id, song.id);
    expect(handler.currentPosition, position);
    expect(decoder.active, isFalse);
  });
}

http.Response _reply(Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

class _PublicFallback extends NeteaseFallbackResolver {
  _PublicFallback(http.Client client) : super(const [], client);
  int calls = 0;

  @override
  Future<Track?> resolve(
    Track original, {
    required bool Function() current,
    String? requiredQuality,
    String? onlySource,
    Set<String> excludedSources = const {},
    String? requiredRecordingId,
    Future<void>? abortTrigger,
    bool playbackReuse = false,
    bool freshAddress = false,
    void Function(NeteaseFallbackMiss)? onMiss,
  }) async {
    calls++;
    expect(current(), isTrue);
    expect(original.audioAsset, isEmpty);
    expect(
      requiredQuality,
      calls == 1 ? null : PlatformAudioQuality.standard.code,
    );
    return original.copyWith(audioAsset: 'https://example.invalid/shared.mp3');
  }
}

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => const PlatformSession(
    userId: '7',
    token: 'test-fixture',
    platform: MusicPlatform.netease,
  );
}
