import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_controller.dart';
import 'package:mesting_music/features/music_platform/netease/together/netease_together_panel.dart';

import 'netease_v114_workflows_test.dart' show FakeTogetherPlayer;

const _friend = NeteasePerson('8', '音乐朋友');
const _other = NeteasePerson('9', '另一位好友');

void main() {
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
    bool ownMember = true;
    Object? peerVip = 11;
    Object? officialProfileVip;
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
                  'roomUsers': [
                    {
                      'user': {'userId': 7, 'nickname': '我'},
                    },
                    {
                      'user': {
                        'userId': 8,
                        'nickname': '音乐朋友',
                        if (peerVip != null) 'vipType': peerVip,
                      },
                    },
                  ],
                };
              }
            }
            return http.Response(
              jsonEncode({
                'code': 200,
                'data': data,
                if (path.contains('/user/detail/') &&
                    officialProfileVip != null)
                  'profile': {'userId': 8, 'vipType': officialProfileVip},
              }),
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
    final messages = _Friends(music);
    final room = NeteaseTogetherController(
      music: music,
      messages: messages,
      player: player,
      isCurrent: () => true,
      automaticTimer: false,
      ownMembership: () async => ownMember,
      applyRights: (limited, reload, current) async {
        expect(current(), isTrue);
        modes.add(limited);
      },
    );
    addTearDown(room.dispose);
    addTearDown(messages.dispose);
    addTearDown(player.close);
    await room.restore();
    expect(modes, [false], reason: room.error);
    peerVip = 0;
    await room.restore();
    expect(modes.last, isTrue);
    peerVip = null;
    officialProfileVip = 11;
    await room.restore();
    expect(modes.last, isFalse);
    peerVip = 11;
    ownMember = false;
    await room.restore();
    expect(modes.last, isTrue);
    inRoom = false;
    await room.restore();
    expect(modes.last, isFalse);
  });

  testWidgets(
    'Windows 邀请加载留在好友行，加入时头像并排并入场一次',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1060, 690);
      addTearDown(tester.view.reset);
      final api = NeteaseApi(MockClient((_) async => http.Response('{}', 200)))
        ..configure(
          const NeteaseSession(
            userId: '7',
            nickname: '我',
            cookies: {'MUSIC_U': 'fixture'},
            deviceId: 'fixture',
          ),
        );
      final music = NeteaseMusicRepository(api);
      final messages = _Friends(music);
      final player = FakeTogetherPlayer();
      final room = _Room(music, messages, player);
      addTearDown(room.dispose);
      addTearDown(messages.dispose);
      addTearDown(player.close);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            neteaseTogetherControllerProvider.overrideWithValue(room),
            neteaseMessagesRepositoryProvider.overrideWithValue(messages),
            currentTrackProvider.overrideWithValue(player.track!),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  return TextButton(
                    onPressed: () => showNeteaseTogetherPanel(context),
                    child: const Text('打开一起听'),
                  );
                },
              ),
            ),
          ),
        ),
      );
      final open = find.text('打开一起听');
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('邀请好友'), findsOneWidget);
      expect(find.byTooltip('关闭'), findsNothing);

      await tester.tap(find.byTooltip('邀请音乐朋友一起听'));
      await tester.pump(const Duration(milliseconds: 20));
      final spinner = find.byType(CupertinoActivityIndicator);
      expect(spinner, findsOneWidget);
      expect(
        find.descendant(of: find.byTooltip('邀请音乐朋友一起听'), matching: spinner),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byTooltip('刷新一起听'), matching: spinner),
        findsNothing,
      );

      room.completeInvitation();
      await tester.pumpAndSettle();
      expect(find.text('等待好友加入'), findsOneWidget);
      room.joinFriend();
      await tester.pump(const Duration(milliseconds: 20));
      expect(find.byKey(const ValueKey<String?>('8')), findsOneWidget);
      expect(
        tester.getCenter(find.text('我')).dy,
        tester.getCenter(find.text('音乐朋友')).dy,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String?>('8')), findsNothing);

      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.text('音乐朋友'), findsOneWidget);
      expect(find.byKey(const ValueKey<String?>('8')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
    variant: const TargetPlatformVariant({TargetPlatform.windows}),
  );
}

class _Friends extends NeteaseMessagesRepository {
  _Friends(super.music);

  @override
  Future<List<NeteasePerson>> friends([int offset = 0]) async => [
    _friend,
    _other,
  ];
}

class _Room extends NeteaseTogetherController {
  _Room(
    NeteaseMusicRepository music,
    NeteaseMessagesRepository messages,
    FakeTogetherPlayer player,
  ) : super(
        music: music,
        messages: messages,
        player: player,
        isCurrent: () => true,
        automaticTimer: false,
      );

  final _invitation = Completer<void>();

  @override
  Future<void> restore() async {}

  @override
  Future<void> invite(NeteasePerson peer) async {
    await _invitation.future;
    roomId = 'fixture-room';
    members = [self];
    notifyListeners();
  }

  void completeInvitation() => _invitation.complete();

  void joinFriend() {
    members = [self, _friend];
    notifyListeners();
  }
}
