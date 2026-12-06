import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_room_store.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/kugou_together/kugou_pair_playback_status.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_session_state.dart';

const _account = PlatformSession(
  userId: '12345',
  token: 'never-in-preferences',
);
const _otherAccount = PlatformSession(userId: '77777', token: 'second-secret');
const _peer = KugouContact(id: '54321', name: '合成听友', roomStatus: 1);
const _room = KugouFriendRoom(
  id: 42,
  eventId: 'test-event',
  ownerId: '12345',
  listVersion: 'old-list',
);
const _localHash = 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
const _remoteHash = 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';

Track _track(String hash) => Track(
  id: 'kugou_$hash',
  title: '合成歌曲',
  artist: '测试歌手',
  album: '',
  source: TrackSource.kugou,
  // Different songs use different recording IDs, just as the service does.
  platformSongId: hash == _remoteHash ? '73' : '72',
  duration: const Duration(minutes: 4),
  audioAsset: '',
  lyricsAsset: '',
  coverAsset: '',
);

Map<String, dynamic> _snapshot() => {
  'progress_info': {
    'cur_song': _remoteHash,
    'album_audio_id': '73',
    'progress': 45,
  },
  'pause': 2,
  'list_version': 'current-list',
  'songs_info': [
    {'hash': _remoteHash, 'album_audio_id': '73', 'songname': '服务端歌曲'},
  ],
};

class _Playback implements TogetherPlayback {
  final updates = StreamController<String>.broadcast(sync: true);
  var loads = 0;
  @override
  Track? current = _track(_localHash);
  @override
  List<Track> get queue => [?current];
  @override
  Duration position = const Duration(seconds: 3);
  @override
  bool playing = true;
  @override
  Stream<String> get commands => updates.stream;

  @override
  Future<void> load(
    TogetherSong song, {
    required bool autoplay,
    required Duration position,
    List<TogetherSong> queue = const [],
  }) async {
    loads++;
    current = song.track;
    playing = autoplay;
    this.position = position;
    // Real audio-service updates can echo during restoration. They must not
    // publish stale or intermediate playback back into the surviving room.
    updates.add(autoplay ? 'play' : 'pause');
  }

  @override
  Future<void> seek(Duration value) async {
    position = value;
    updates.add('seek');
  }

  @override
  Future<void> setPlaying(bool value) async {
    playing = value;
    updates.add(value ? 'play' : 'pause');
  }
}

class _Repository extends KugouFriendListenRepository {
  _Repository({PlatformSession account = _account})
    : super(
        KugouSocialApi(
          KugouOfficialApi(
            currentIdentity: () => account,
            device: () async => const {
              'mid': 'fixture-mid',
              'uuid': 'fixture-uuid',
              'dfid': 'fixture-dfid',
            },
            client: MockClient((request) async {
              throw StateError('Unexpected real transport ${request.url.path}');
            }),
          ),
        ),
        account,
      );

  FutureOr<KugouFriendRoom?> Function(KugouFriendRoom?) recovery = (_) => _room;
  Future<Map<String, dynamic>> Function() readSnapshot = () async =>
      _snapshot();
  final remembered = <KugouFriendRoom?>[];
  final writes = <String>[];
  bool open = true;
  String? eventId;
  List<KugouContact> people = const [_peer];
  Object? membersFailure;

  @override
  Future<KugouFriendRoom?> recover(KugouFriendRoom? candidate) async {
    remembered.add(candidate);
    return recovery(candidate);
  }

  @override
  Future<({bool? open, int? heartbeatSeconds, String? eventId})> status(
    KugouFriendRoom room,
  ) async => (open: open, heartbeatSeconds: 20, eventId: eventId);

  @override
  Future<KugouFriendHeartbeat> heartbeat(KugouFriendRoom room) async =>
      const KugouFriendHeartbeat(
        dressId: 1,
        togetherTime: Duration(minutes: 61),
      );

  @override
  Future<List<KugouContact>> members(KugouFriendRoom room) async {
    if (membersFailure case final failure?) throw failure;
    return people;
  }

  @override
  Future<Map<String, dynamic>> snapshot(KugouFriendRoom room) => readSnapshot();

  @override
  Future<KugouFriendPlaylist> playlist(KugouFriendRoom room) async =>
      const KugouFriendPlaylist([
        TogetherSong(hash: _remoteHash, mixId: '73', title: '服务端歌曲'),
      ], 'current-list');

  @override
  Future<KugouNoticeRoomText> send(KugouFriendRoom room, String text) async {
    writes.add('send:${room.eventId}');
    return KugouNoticeRoomText('123', owner.userId, owner.nickname, text);
  }

  @override
  Future<bool> invite(KugouFriendRoom room, String to) async {
    writes.add('invite');
    return true;
  }

  @override
  Future<KugouFriendRoom> create(
    TogetherSong song,
    Duration position,
    bool playing, {
    List<TogetherSong> preceding = const [],
    List<TogetherSong> following = const [],
  }) async {
    writes.add('create');
    return _room;
  }

  @override
  Future<void> leave(KugouFriendRoom room) async => writes.add('leave');

  @override
  Future<void> setPlaying(KugouFriendRoom room, bool playing) async =>
      writes.add(playing ? 'play' : 'pause');

  @override
  Future<void> setPosition(KugouFriendRoom room, Duration position) async =>
      writes.add('seek');

  @override
  Future<Map<String, dynamic>> select(
    KugouFriendRoom room,
    Track track,
    String version, {
    required String previousMixId,
    bool automatic = false,
  }) async {
    writes.add('select');
    return {'list_version': 'current-list'};
  }
}

class _ContinuationRepository extends _Repository {
  _ContinuationRepository(this.mode);

  final int mode;
  var version = 'initial';
  final songs = [
    TogetherSong.fromTrack(_track(_localHash))!,
    TogetherSong.fromTrack(_track(_remoteHash))!,
  ];
  String selectedHash = _remoteHash;
  String selectedMix = '73';

  @override
  Future<Map<String, dynamic>> snapshot(KugouFriendRoom room) async => {
    'list_version': version,
    'pause': 1,
    'play_mode': mode,
    'progress_info': {
      'cur_song': selectedHash,
      'album_audio_id': selectedMix,
      'progress': 0,
    },
  };

  @override
  Future<KugouFriendPlaylist> playlist(KugouFriendRoom room) async =>
      KugouFriendPlaylist(List.of(songs), version);

  @override
  Future<String> addSongs(
    KugouFriendRoom room,
    List<TogetherSong> batch,
    String expectedVersion, {
    required Map<String, dynamic> snapshot,
    bool initializeIfEmpty = false,
  }) async {
    expect(expectedVersion, version);
    writes.add('append');
    songs.addAll(batch);
    return version = 'extended';
  }

  @override
  Future<Map<String, dynamic>> select(
    KugouFriendRoom room,
    Track track,
    String expectedVersion, {
    required String previousMixId,
    bool automatic = false,
  }) async {
    expect(expectedVersion, version);
    expect(previousMixId, selectedMix);
    expect(automatic, isTrue);
    writes.add('select');
    final song = TogetherSong.fromTrack(track)!;
    selectedHash = song.hash;
    selectedMix = song.mixId;
    return {'list_version': version};
  }
}

class _QueuedChatRepository extends _Repository {
  final started = Completer<void>();
  final releaseFirst = Completer<void>();
  final sent = <String>[];
  final sentAt = <DateTime>[];
  bool rejectSecond = false;
  int concurrent = 0, maximumConcurrent = 0;

  @override
  Future<KugouNoticeRoomText> send(KugouFriendRoom room, String text) async {
    sent.add(text);
    sentAt.add(DateTime.now());
    final number = sent.length;
    concurrent++;
    if (concurrent > maximumConcurrent) maximumConcurrent = concurrent;
    try {
      if (number == 1) {
        started.complete();
        await releaseFirst.future;
      }
      if (number == 2 && rejectSecond) {
        throw const KugouOfficialException('合成未确认回执', serviceCode: 30002);
      }
      return KugouNoticeRoomText('$number', owner.userId, owner.nickname, text);
    } finally {
      concurrent--;
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  for (final mode in [PlaybackMode.sequential, PlaybackMode.single]) {
    test(
      'room queue end follows official recommendation or configured repeat: $mode',
      () async {
        final repository = _ContinuationRepository(
          KugouFriendListenController.roomPlaybackModes.indexOf(mode) + 1,
        );
        final playback = _Playback()..current = _track(_remoteHash);
        final anchors = <String>[];
        const recommendedHash = 'cccccccccccccccccccccccccccccccc';
        final controller = KugouFriendListenController(
          repository,
          playback,
          hasPublicRoom: () => false,
          loadRecommendations: (anchor) async {
            anchors.add(anchor.id);
            if (anchor.id == 'kugou_$recommendedHash') return const [];
            expect(anchor.id, 'kugou_$_remoteHash');
            return [
              repository.songs.first.track,
              _track(recommendedHash).copyWith(
                platformSongId: '74',
                audioAsset: 'mesting-platform://kugou/kugou_$recommendedHash',
              ),
            ];
          },
        )..room = _room;
        try {
          expect(
            await controller.next(automatic: true),
            isTrue,
            reason: controller.error,
          );
          expect(
            repository.selectedHash,
            mode == PlaybackMode.sequential ? recommendedHash : _remoteHash,
          );
          expect(
            repository.writes,
            mode == PlaybackMode.sequential ? ['append', 'select'] : ['select'],
          );
          expect(
            anchors.where((id) => id == 'kugou_$_remoteHash'),
            hasLength(1),
          );
        } finally {
          controller.dispose();
          await playback.updates.close();
        }
      },
    );
  }

  test(
    'unanswered invitation can leave without manufacturing a pair report',
    () async {
      final repository = _Repository();
      final playback = _Playback();
      final controller =
          KugouFriendListenController(
              repository,
              playback,
              hasPublicRoom: () => false,
            )
            ..room = _room
            ..pendingInvite = _peer;
      try {
        final result = await controller.leave();
        expect(result, isNotNull);
        expect(result?.peerId, '');
        expect(result?.roomId, '42');
        expect(repository.writes, ['leave']);
        expect(controller.room, isNull);
        expect(controller.pendingInvite, isNull);
      } finally {
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  test(
    'confirmed offline presence preserves membership and notifies once',
    () async {
      final repository = _Repository();
      final playback = _Playback();
      final controller =
          KugouFriendListenController(
              repository,
              playback,
              hasPublicRoom: () => false,
            )
            ..room = _room
            ..peer = _peer;
      try {
        await controller.refresh();
        repository.people = const [];
        await controller.refresh();
        expect(controller.peerOffline, isTrue);
        expect(controller.peer, isNull);
        expect(controller.togetherTime, const Duration(minutes: 61));
        expect(controller.room?.id, _room.id);
        final revision = controller.peerPresenceRevision;
        await controller.refresh();
        expect(controller.peerPresenceRevision, revision);
        repository.membersFailure = const KugouOfficialException('合成网络异常');
        await controller.refresh();
        expect(controller.peerOffline, isTrue);
        expect(controller.peerPresenceRevision, revision);
        repository.membersFailure = null;
        repository.people = const [_peer];
        await controller.refresh();
        expect(controller.peerOffline, isFalse);
        repository.people = const [];
        await controller.refresh();
        expect(controller.peerOffline, isTrue);
        expect(controller.peerPresenceRevision, revision + 1);
        expect(controller.room, isNotNull);
      } finally {
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  test('failed member read never invents an offline transition', () async {
    final repository = _Repository()
      ..membersFailure = const KugouOfficialException('合成网络异常');
    final playback = _Playback();
    final controller =
        KugouFriendListenController(
            repository,
            playback,
            hasPublicRoom: () => false,
          )
          ..room = _room
          ..peer = _peer;
    try {
      await controller.refresh();
      expect(controller.peerOffline, isFalse);
      expect(controller.peer?.id, _peer.id);
      expect(controller.peerPresenceRevision, 0);
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });

  test(
    'slow send still leaves the full quiet interval before the next write',
    () async {
      final repository = _QueuedChatRepository();
      final playback = _Playback();
      final controller =
          KugouFriendListenController(
              repository,
              playback,
              hasPublicRoom: () => false,
              chatInterval: const Duration(milliseconds: 120),
            )
            ..room = _room
            ..peer = _peer;
      try {
        final first = controller.send('先发');
        final second = controller.send('后发');
        await repository.started.future;
        await Future<void>.delayed(const Duration(milliseconds: 180));
        final completedAt = DateTime.now();
        repository.releaseFirst.complete();
        expect(await Future.wait([first, second]), [true, true]);
        expect(
          repository.sentAt[1].difference(completedAt).inMilliseconds,
          greaterThanOrEqualTo(100),
        );
      } finally {
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  for (final rejected in [false, true]) {
    test(
      'rapid room messages retain FIFO despite a busy player rejected=$rejected',
      () async {
        final repository = _QueuedChatRepository()..rejectSecond = rejected;
        final playback = _Playback();
        final controller =
            KugouFriendListenController(
                repository,
                playback,
                hasPublicRoom: () => false,
                chatInterval: Duration.zero,
              )
              ..room = _room
              ..peer = _peer
              ..busy = true;
        try {
          final results = ['第一条', '第二条', '第三条'].map(controller.send).toList();
          await repository.started.future;
          expect(repository.sent, ['第一条']);
          expect(
            controller.messages.where(
              (row) => row.state == KugouRoomTextState.sending,
            ),
            hasLength(3),
          );
          repository.releaseFirst.complete();
          expect(await Future.wait(results), [true, !rejected, true]);
          expect(repository.sent, ['第一条', '第二条', '第三条']);
          expect(repository.maximumConcurrent, 1);
          expect(controller.messages.map((row) => row.text), [
            '第一条',
            '第二条',
            '第三条',
          ]);
          expect(
            controller.messages.where(
              (row) => row.state == KugouRoomTextState.failed,
            ),
            hasLength(rejected ? 1 : 0),
          );
        } finally {
          controller.dispose();
          await playback.updates.close();
        }
      },
    );
  }

  testWidgets(
    'capsule status reflects actual pair membership and restores subtitle',
    (tester) async {
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _Repository(),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              kugouFriendListenControllerProvider.overrideWithValue(controller),
            ],
            child: const MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 220,
                  child: KugouPairPlaybackStatus(fallback: Text('原来的第二行')),
                ),
              ),
            ),
          ),
        );
        expect(find.text('原来的第二行'), findsOneWidget);
        controller.peer = _peer;
        controller.notifyListeners();
        await tester.pump();
        expect(find.text('2人正在一起听'), findsOneWidget);
        expect(find.text('原来的第二行'), findsNothing);
        controller.room = null;
        controller.peer = null;
        controller.notifyListeners();
        await tester.pump();
        expect(find.text('原来的第二行'), findsOneWidget);
        expect(find.text('2人正在一起听'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  testWidgets('room chat uses the live event and saves it for restart', (
    tester,
  ) async {
    final store = KugouFriendRoomStore(
      await SharedPreferences.getInstance(),
      _account,
    );
    final repository = _Repository();
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: store,
    );
    try {
      await controller.restore();
      repository.eventId = 'rotated-event';
      expect(await controller.send('测试消息'), isTrue);
      await tester.pump();
      expect(repository.writes, ['send:rotated-event']);
      expect(store.read()?.eventId, 'rotated-event');
      expect(controller.messages.single.text, '测试消息');
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });

  test('room hints are account-bound, credential-free and ordered', () async {
    final preferences = await SharedPreferences.getInstance();
    final first = KugouFriendRoomStore(preferences, _account);
    final second = KugouFriendRoomStore(preferences, _otherAccount);
    await first.write(_room);
    expect(first.read()?.id, 42);
    expect(second.read(), isNull);
    final saved = preferences.getString(
      'mesting_kugou_friend_room_v1:kugou:12345',
    )!;
    expect(saved, isNot(contains(_account.token)));
    expect(saved, isNot(contains('token')));

    // A copied envelope from a different namespace cannot select a room.
    await preferences.setString(
      'mesting_kugou_friend_room_v1:kugou:77777',
      saved,
    );
    expect(second.read(), isNull);
    await preferences.setString(
      'mesting_kugou_friend_room_v1:kugou:12345',
      jsonEncode({'version': 1, 'account': 'kugou:12345', 'roomid': -1}),
    );
    expect(first.read(), isNull);
    final save = first.write(_room);
    final clear = first.write(null);
    await Future.wait([save, clear]);
    expect(first.read(), isNull);
  });

  testWidgets(
    'upgrade without a hint discovers host room and remote playback',
    (tester) async {
      final store = KugouFriendRoomStore(
        await SharedPreferences.getInstance(),
        _account,
      );
      final repository = _Repository();
      final playback = _Playback();
      final controller = KugouFriendListenController(
        repository,
        playback,
        hasPublicRoom: () => false,
        roomStore: store,
      );
      try {
        await controller.restore();
        expect(repository.remembered, [null]);
        expect(controller.room?.id, 42);
        expect(controller.peer?.id, '54321');
        expect(playback.current?.id, 'kugou_$_remoteHash');
        expect(playback.position, const Duration(seconds: 45));
        expect(playback.playing, isFalse);
        expect(playback.loads, 1);
        expect(store.read()?.id, 42);
        await tester.pump(const Duration(milliseconds: 200));
        expect(repository.writes, isEmpty);

        // Once restored, a new explicit host command still synchronizes.
        playback.updates.add('play');
        await tester.pump(const Duration(milliseconds: 200));
        expect(repository.writes, ['play']);
      } finally {
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  testWidgets('fresh controller recovers persisted guest without re-entering', (
    tester,
  ) async {
    final preferences = await SharedPreferences.getInstance();
    final store = KugouFriendRoomStore(preferences, _account);
    const guestRoom = KugouFriendRoom(
      id: 42,
      eventId: 'test-event',
      ownerId: '54321',
      listVersion: 'old-list',
    );
    await store.write(guestRoom);
    final repository = _Repository()..recovery = (_) => guestRoom;
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: KugouFriendRoomStore(preferences, _account),
    );
    try {
      await controller.restore();
      expect(repository.remembered.single?.eventId, 'test-event');
      expect(controller.room?.ownerId, '54321');
      expect(playback.current?.id, 'kugou_$_remoteHash');
      expect(repository.writes, isEmpty);
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });

  testWidgets(
    'restored host uses the remote paused position on the same song',
    (tester) async {
      final store = KugouFriendRoomStore(
        await SharedPreferences.getInstance(),
        _account,
      );
      await store.write(_room);
      final repository = _Repository();
      final playback = _Playback()..current = _track(_remoteHash);
      final controller = KugouFriendListenController(
        repository,
        playback,
        hasPublicRoom: () => false,
        roomStore: store,
      );
      try {
        await controller.restore();
        expect(playback.playing, isFalse);
        expect(playback.position, const Duration(seconds: 45));
        expect(playback.loads, 0);
        expect(repository.writes, isEmpty);
      } finally {
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  testWidgets('single discovery settles before an explicit invite can create', (
    tester,
  ) async {
    final store = KugouFriendRoomStore(
      await SharedPreferences.getInstance(),
      _account,
    );
    final pending = Completer<KugouFriendRoom?>();
    final repository = _Repository();
    repository.recovery = (_) => pending.future;
    repository.people = [];
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: store,
    );
    try {
      final restore = controller.restore();
      final repeat = controller.restore();
      final invite = controller.invite(playback.current!, _peer);
      await tester.pump();
      expect(repository.remembered, hasLength(1));
      expect(repository.writes, isEmpty);
      pending.complete(_room);
      await Future.wait([restore, repeat]);
      expect(await invite, isTrue);
      expect(repository.writes, ['invite']);
      expect(controller.pendingRecipient, '54321');
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });

  testWidgets('unknown discovery preserves hint and prevents a new room', (
    tester,
  ) async {
    final store = KugouFriendRoomStore(
      await SharedPreferences.getInstance(),
      _account,
    );
    await store.write(_room);
    final repository = _Repository()
      ..recovery = (_) => throw const KugouOfficialException('合成网络失败');
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: store,
    );
    try {
      expect(await controller.invite(playback.current!, _peer), isFalse);
      expect(controller.room, isNull);
      expect(controller.error, '合成网络失败');
      expect(store.read()?.id, 42);
      expect(repository.writes, isEmpty);
      repository.recovery = (_) => _room;
      await controller.restore();
      expect(controller.room?.id, 42);
      expect(controller.error, isEmpty);
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });

  testWidgets(
    'explicit no-room clears hint and resume can discover a new room',
    (tester) async {
      final store = KugouFriendRoomStore(
        await SharedPreferences.getInstance(),
        _account,
      );
      await store.write(_room);
      final repository = _Repository()..recovery = (_) => null;
      final playback = _Playback();
      final controller = KugouFriendListenController(
        repository,
        playback,
        hasPublicRoom: () => false,
        roomStore: store,
      );
      try {
        await controller.restore();
        expect(controller.room, isNull);
        expect(store.read(), isNull);
        await controller.restore();
        expect(repository.remembered, hasLength(1));
        repository.recovery = (_) => _room;
        controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
        await tester.pump();
        expect(controller.room?.id, 42);
        expect(repository.remembered, hasLength(2));
      } finally {
        controller.dispose();
        await playback.updates.close();
      }
    },
  );

  testWidgets('disposed account ignores a late recovery reply', (tester) async {
    final store = KugouFriendRoomStore(
      await SharedPreferences.getInstance(),
      _account,
    );
    final pending = Completer<KugouFriendRoom?>();
    final repository = _Repository()..recovery = (_) => pending.future;
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: store,
    );
    final restore = controller.restore();
    controller.dispose();
    pending.complete(_room);
    await restore;
    expect(controller.room, isNull);
    expect(store.read(), isNull);
    expect(playback.loads, 0);
    await playback.updates.close();
  });

  testWidgets('failed first snapshot cannot publish the stale host playback', (
    tester,
  ) async {
    final store = KugouFriendRoomStore(
      await SharedPreferences.getInstance(),
      _account,
    );
    final repository = _Repository()
      ..readSnapshot = () => throw const KugouOfficialException('合成状态读取失败');
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: store,
    );
    try {
      await controller.restore();
      expect(controller.room?.id, 42);
      expect(controller.error, '合成状态读取失败');
      playback.updates.add('play');
      playback.updates.add('seek');
      await tester.pump(const Duration(milliseconds: 200));
      expect(repository.writes, isEmpty);
      repository.readSnapshot = () async => _snapshot();
      await controller.refresh();
      expect(playback.current?.id, 'kugou_$_remoteHash');
      expect(controller.error, isEmpty);
      playback.updates.add('play');
      await tester.pump(const Duration(milliseconds: 200));
      expect(repository.writes, ['play']);
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });

  testWidgets('confirmed remote close clears the durable room hint', (
    tester,
  ) async {
    final store = KugouFriendRoomStore(
      await SharedPreferences.getInstance(),
      _account,
    );
    final repository = _Repository()..open = false;
    final playback = _Playback();
    final controller = KugouFriendListenController(
      repository,
      playback,
      hasPublicRoom: () => false,
      roomStore: store,
    );
    try {
      await controller.restore();
      await tester.pump();
      expect(controller.room, isNull);
      expect(store.read(), isNull);
      expect(playback.loads, 0);
      expect(controller.error, '一起听已结束');
    } finally {
      controller.dispose();
      await playback.updates.close();
    }
  });
}
