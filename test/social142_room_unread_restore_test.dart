import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_store.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_session_state.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/kugou_notice_history.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = PlatformSession(userId: '100', token: 'synthetic-room-only');
const _other = PlatformSession(userId: '300', token: 'synthetic-other-only');
const _room = KugouFriendRoom(
  id: 42,
  eventId: 'event-a',
  ownerId: '100',
  listVersion: 'v1',
);
const _newEvent = KugouFriendRoom(
  id: 42,
  eventId: 'event-b',
  ownerId: '100',
  listVersion: 'v1',
);
const _song = TogetherSong(
  hash: '0123456789abcdef0123456789abcdef',
  mixId: '7',
  title: '本地合成歌曲',
);

KugouNoticeChatMessage _message(String id) => KugouNoticeChatMessage(
  id: id,
  sender: '200',
  text: '本地合成消息',
  time: int.parse(id),
);

class _Playback implements TogetherPlayback {
  @override
  Track? get current => _song.track;
  @override
  List<Track> get queue => [_song.track];
  @override
  Duration get position => Duration.zero;
  @override
  bool get playing => false;
  @override
  Stream<String> get commands => const Stream.empty();
  @override
  Future<void> load(
    TogetherSong song, {
    required bool autoplay,
    required Duration position,
    List<TogetherSong> queue = const [],
  }) async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setPlaying(bool value) async {}
}

class _Repository extends KugouFriendListenRepository {
  _Repository()
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            client: MockClient(
              (_) async => throw StateError('Unexpected transport'),
            ),
            currentIdentity: () => _owner,
            device: () async => const {
              'mid': 'fixture',
              'uuid': 'fixture',
              'dfid': 'fixture',
            },
          ),
        ),
        _owner,
      );

  List<KugouNoticeChatMessage> rows = [];
  Completer<List<KugouNoticeChatMessage>>? pending;
  KugouFriendRoom? recoveredHint;
  @override
  Future<KugouFriendRoom?> recover(KugouFriendRoom? candidate) async {
    recoveredHint = candidate;
    return candidate;
  }

  @override
  Future<({bool? open, int? heartbeatSeconds, String? eventId})> status(
    KugouFriendRoom room,
  ) async => (open: true, heartbeatSeconds: 20, eventId: room.eventId);
  @override
  Future<List<KugouContact>> members(KugouFriendRoom room) async => const [];
  @override
  Future<KugouFriendHeartbeat> heartbeat(KugouFriendRoom room) async =>
      const KugouFriendHeartbeat();
  @override
  Future<Map<String, dynamic>> snapshot(KugouFriendRoom room) async => {
    'progress_info': {
      'cur_song': _song.hash,
      'album_audio_id': '7',
      'progress': 0,
    },
    'pause': 2,
    'list_version': 'v1',
  };
  @override
  Future<KugouFriendPlaylist> playlist(KugouFriendRoom room) async =>
      const KugouFriendPlaylist([_song], 'v1');
  @override
  Future<List<KugouNoticeChatMessage>> chat(KugouFriendRoom room) =>
      pending?.future ?? Future.value(rows);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'read positions persist with account and room lifetime isolation',
    () async {
      final preferences = await SharedPreferences.getInstance();
      final store = KugouFriendRoomStore(preferences, _owner);
      await Future.wait([
        store.markChatViewed(_room, '20'),
        store.markChatViewed(_room, '10'),
        store.markChatViewed(_room, '30'),
        store.markChatViewed(_room, 'invalid'),
      ]);
      expect(
        KugouFriendRoomStore(preferences, _owner).readChatPosition(_room),
        '30',
      );
      expect(
        KugouFriendRoomStore(preferences, _other).readChatPosition(_room),
        '',
      );
      expect(store.readChatPosition(_newEvent), '');
      await store.markChatViewed(_newEvent, '2');
      expect(store.readChatPosition(_newEvent), '2');
      expect(store.readChatPosition(_room), '');
      await Future.wait([
        store.write(_newEvent),
        store.markChatViewed(_newEvent, '3'),
        store.write(null),
      ]);
      expect(store.read(), isNull);
      expect(store.readChatPosition(_newEvent), '3');
    },
  );

  test(
    'restored controller ignores read history and counts only later arrivals',
    () async {
      final preferences = await SharedPreferences.getInstance();
      final store = KugouFriendRoomStore(preferences, _owner);
      await store.write(_room);
      await store.markChatViewed(_room, '20');
      final repository = _Repository()..rows = [_message('10'), _message('20')];
      final controller = KugouFriendListenController(
        repository,
        _Playback(),
        hasPublicRoom: () => false,
        roomStore: store,
      );
      addTearDown(controller.dispose);
      await controller.restore();
      expect(repository.recoveredHint?.eventId, 'event-a');
      await controller.refreshChat();
      expect(controller.messages, hasLength(2));
      expect(controller.unreadChatCount, 0);
      repository.rows.add(_message('21'));
      await controller.refreshChat();
      expect(controller.unreadChatCount, 1);
      controller.setChatVisible(true);
      await Future<void>.delayed(Duration.zero);
      // A later store mutation fences the serialized asynchronous read write.
      await store.write(_room);
      expect(store.readChatPosition(_room), '21');
      expect(controller.unreadChatCount, 0);
      controller.setChatVisible(false);
      repository.rows.add(_message('22'));
      await controller.refreshChat();
      expect(controller.unreadChatCount, 1);
    },
  );

  test(
    'an in-flight arrival after backgrounding stays unread until foreground',
    () async {
      final repository = _Repository();
      final controller = KugouFriendListenController(
        repository,
        _Playback(),
        hasPublicRoom: () => false,
      )..room = _room;
      addTearDown(controller.dispose);
      controller.setChatVisible(true);
      await Future<void>.delayed(Duration.zero);
      final response = repository.pending =
          Completer<List<KugouNoticeChatMessage>>();
      final reading = controller.refreshChat();
      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      response.complete([_message('30')]);
      await reading;
      expect(controller.messages, isEmpty);
      controller.setChatVisible(false);
      repository.pending = null;
      repository.rows = [_message('30')];
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      await controller.refreshChat();
      expect(controller.messages.single.id, '30');
      expect(controller.unreadChatCount, 1);
    },
  );
}
