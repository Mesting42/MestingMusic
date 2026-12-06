import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_store.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/shared/models/track.dart';

const _owner = PlatformSession(userId: '12345', token: 'synthetic-token');
const _old = KugouFriendRoom(
  id: 41,
  eventId: 'old-event',
  ownerId: '12345',
  listVersion: 'old-list',
);
const _target = KugouFriendRoom(
  id: 42,
  eventId: 'new-event',
  ownerId: '54321',
  listVersion: 'new-list',
);
const _invitation = KugouFriendInvitation(
  KugouContact(id: '54321', name: '合成听友'),
  42,
  'new-event',
  '合成歌曲',
);

class _Playback implements TogetherPlayback {
  final events = StreamController<String>.broadcast();
  @override
  Stream<String> get commands => events.stream;
  @override
  Track? get current => null;
  @override
  List<Track> get queue => const [];
  @override
  bool get playing => false;
  @override
  Duration get position => Duration.zero;
  @override
  Future<void> load(
    TogetherSong song, {
    required bool autoplay,
    required Duration position,
    List<TogetherSong> queue = const [],
  }) async {}
  @override
  Future<void> seek(Duration value) async {}
  @override
  Future<void> setPlaying(bool value) async {}
}

class _Repository extends KugouFriendListenRepository {
  _Repository()
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            client: MockClient(
              (_) async => throw StateError('Unexpected HTTP'),
            ),
            currentIdentity: () => _owner,
            device: () async => const {},
          ),
        ),
        _owner,
      );

  final calls = <String>[];
  final memberships = <int, KugouFriendRoom?>{41: _old, 42: null};
  bool validInvitation = true, leaveFails = false, enterFails = false;

  @override
  Future<String?> invitationHost(KugouFriendInvitation invitation) async {
    calls.add('validate');
    return validInvitation ? _target.ownerId : null;
  }

  @override
  Future<KugouFriendRoom?> verifyMembership(KugouFriendRoom candidate) async {
    calls.add('verify:${candidate.id}');
    return memberships[candidate.id];
  }

  @override
  Future<void> leave(KugouFriendRoom room) async {
    calls.add('leave:${room.id}');
    if (leaveFails) throw const KugouOfficialException('退出未确认');
  }

  @override
  Future<KugouFriendRoom> join(KugouFriendInvitation invitation) async {
    calls.add('enter:${invitation.roomId}');
    if (enterFails) throw const KugouOfficialException('加入未确认');
    return _target;
  }
}

/// Playback polling is outside these transaction tests. Disable it through the
/// existing overridable entry point so only membership writes are observed.
class _Controller extends KugouFriendListenController {
  _Controller(super.repository, super.playback, KugouFriendRoomStore store)
    : super(roomStore: store, hasPublicRoom: () => false);
  @override
  Future<void> refresh() async {}
}

void main() {
  for (final scenario in [
    'same-room',
    'stale-room',
    'switch-room',
    'leave-rejected',
    'enter-rejected',
    'enter-receipt-lost',
    'invalid-invitation',
  ]) {
    testWidgets('explicit invitation join $scenario', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = KugouFriendRoomStore(preferences, _owner);
      final previous = scenario == 'same-room' ? _target : _old;
      await store.write(previous);
      final repository = _Repository();
      switch (scenario) {
        case 'same-room':
          repository.memberships[42] = _target;
        case 'stale-room':
          repository.memberships[41] = null;
        case 'leave-rejected':
          repository.leaveFails = true;
        case 'enter-rejected':
          repository.enterFails = true;
        case 'enter-receipt-lost':
          repository.enterFails = true;
          repository.memberships[42] = _target;
        case 'invalid-invitation':
          repository.validInvitation = false;
      }
      final playback = _Playback();
      final controller = _Controller(repository, playback, store)
        ..room = previous;
      try {
        final joined = await controller.join(_invitation);
        await tester.pump();
        switch (scenario) {
          case 'same-room':
            expect(joined, isTrue);
            expect(repository.calls, ['validate', 'verify:42']);
            expect(controller.room?.id, 42);
            expect(store.read()?.id, 42);
          case 'stale-room':
            expect(joined, isTrue);
            expect(repository.calls, ['validate', 'verify:41', 'enter:42']);
            expect(controller.room?.id, 42);
            expect(store.read()?.id, 42);
          case 'switch-room':
            expect(joined, isTrue);
            expect(repository.calls, [
              'validate',
              'verify:41',
              'leave:41',
              'enter:42',
            ]);
            expect(controller.room?.id, 42);
            expect(store.read()?.id, 42);
          case 'leave-rejected':
            expect(joined, isFalse);
            expect(repository.calls, ['validate', 'verify:41', 'leave:41']);
            expect(controller.room, same(_old));
            expect(store.read()?.id, 41);
            expect(controller.error, '退出未确认');
          case 'enter-rejected':
            expect(joined, isFalse);
            expect(repository.calls, [
              'validate',
              'verify:41',
              'leave:41',
              'enter:42',
              'verify:42',
            ]);
            expect(controller.room, isNull);
            expect(store.read(), isNull);
            expect(controller.error, '加入未确认');
          case 'enter-receipt-lost':
            expect(joined, isTrue);
            expect(repository.calls, [
              'validate',
              'verify:41',
              'leave:41',
              'enter:42',
              'verify:42',
            ]);
            expect(controller.room?.id, 42);
            expect(store.read()?.id, 42);
          case 'invalid-invitation':
            expect(joined, isFalse);
            expect(repository.calls, ['validate']);
            expect(controller.room, same(_old));
            expect(store.read()?.id, 41);
        }
        expect(controller.busy, isFalse);
      } finally {
        controller.dispose();
        await playback.events.close();
      }
    });
  }
}
