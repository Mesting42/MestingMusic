import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/app/router/app_router.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/auth/beta_entry_flow.dart';
import 'package:mesting_music/features/legal/presentation/disclaimer_dialog.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/presentation/together_invitation_card.dart';
import 'package:mesting_music/features/notifications/notification_coordinator.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = NeteaseSession(
  userId: '10',
  cookies: {'MUSIC_U': 'fixture'},
  deviceId: 'fixture',
);
const _self = NeteasePerson('10', '我', '');
const _friend = NeteasePerson('20', '测试好友', '');
const _cover = 'assets/images/theme_playlists/shinchan/cover-01.jpg';

class _EntryStage extends BetaEntryFlow {
  @override
  BetaEntryStage build() => BetaEntryStage.app;
}

class _Inbox extends NeteaseMessagesRepository {
  _Inbox()
    : super(
        NeteaseMusicRepository(
          NeteaseApi(
            MockClient((_) async => throw StateError('Unexpected request')),
          )..configure(_owner),
        ),
      );

  final tracks = <String>[];
  final _receivedAt = DateTime.now();
  int inboxReads = 0;

  @override
  Future<List<NeteaseConversation>> peekConversations([int offset = 0]) async {
    inboxReads++;
    const url = 'https://st.music.163.com/listen-together/share/';
    return [
      NeteaseConversation(
        _friend,
        NeteaseChatMessage(
          id: '1',
          from: _friend,
          to: _self,
          time: _receivedAt,
          text:
              '邀请你一起听《旧标题》 $url?songId=1936727&roomId=friend-room&inviterId=20',
        ),
        1,
      ),
      NeteaseConversation(
        _friend,
        NeteaseChatMessage(
          id: '2',
          from: _self,
          to: _friend,
          time: _receivedAt.add(const Duration(seconds: 1)),
          text: '邀请你一起听《自己的歌》 $url?songId=99&roomId=own-room&inviterId=10',
        ),
        1,
      ),
    ];
  }

  @override
  Future<Track?> invitationTrack(String id) async {
    tracks.add(id);
    return const Track(
      id: 'netease_1936727',
      platformSongId: '1936727',
      source: TrackSource.netease,
      title: 'Tonight (Best You Ever Had)',
      artist: 'Ludacris / John Legend',
      album: '',
      duration: Duration(minutes: 4),
      coverAsset: _cover,
      audioAsset: '',
      lyricsAsset: '',
    );
  }
}

void main() {
  testWidgets(
    'Windows shows a NetEase invitation in a visible inactive window',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      SharedPreferences.setMockInitialValues({
        disclaimerAcceptedPreferenceKey: true,
      });
      final preferences = await SharedPreferences.getInstance();
      final inbox = _Inbox();
      addTearDown(inbox.dispose);
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(preferences),
              platformAccountProvider.overrideWithBuild(
                (_, _) => _owner.identity,
              ),
              betaEntryFlowProvider.overrideWith(_EntryStage.new),
              neteaseMessagesRepositoryProvider.overrideWithValue(inbox),
            ],
            child: MaterialApp(
              navigatorKey: appRootNavigatorKey,
              home: const MusicNotificationCoordinator(
                child: Scaffold(body: Text('主页')),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final banner = find.byType(TogetherInvitationBanner);
        expect(banner, findsOneWidget);
        expect(tester.widget<TogetherInvitationBanner>(banner).cover, _cover);
        expect(find.text('测试好友邀请你一起听'), findsOneWidget);
        expect(find.text('Tonight (Best You Ever Had)'), findsOneWidget);
        expect(find.text('加入'), findsOneWidget);
        expect(inbox.tracks, ['1936727']);
        await tester.tap(find.byTooltip('关闭邀请提示'));
        await tester.pumpAndSettle();
        final readsBefore = inbox.inboxReads;
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        expect(inbox.inboxReads, greaterThan(readsBefore));
        expect(banner, findsNothing);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
}
