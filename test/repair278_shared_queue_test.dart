import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassRendererScope;
import 'package:mesting_music/features/themes/glass_interaction.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_controller.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_listen_repository.dart';
import 'package:mesting_music/features/kugou_together/kugou_friend_queue_sheet.dart';
import 'package:mesting_music/features/kugou_together/kugou_room_playback_policy.dart';
import 'package:mesting_music/shared/widgets/music_skeleton.dart';
import 'package:mesting_music/shared/widgets/music_activity_indicator.dart';
import 'package:mesting_music/features/kugou_together/together_controller.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/queue/kugou_queue_history.dart';
import 'package:mesting_music/features/queue/presentation/kugou_queue_history_view.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'support/deterministic_audio_player.dart';
import 'support/release_143_qa.dart' show initialize143QA, theme143;

class _RoomHistory extends KugouQueueHistory {
  @override
  List<KugouQueueHistoryEntry> build() => [];
}

class _RoomAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => _account;
}

const _account = PlatformSession(userId: '12345', token: 'synthetic-only');
const _room = KugouFriendRoom(
  id: 42,
  eventId: 'fixture-event',
  ownerId: '12345',
  listVersion: 'version-1',
);

TogetherSong _song(int id, {String? title}) => TogetherSong(
  hash: id.toRadixString(16).padLeft(32, '0'),
  mixId: '$id',
  title: title ?? 'Synthetic recording $id',
);

Map<String, Object?> _row(TogetherSong song) => {
  'hash': song.hash,
  'album_audio_id': song.mixId,
  'songname': song.title,
  'duration': song.duration.inSeconds,
};

http.Response _ok(Map<String, Object?> data) => http.Response(
  jsonEncode({'status': 1, 'data': data}),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

KugouFriendListenRepository _repository(
  Future<http.Response> Function(http.Request) send, {
  PlatformSession? Function()? current,
}) => KugouFriendListenRepository(
  KugouSocialApi(
    KugouOfficialApi(
      client: MockClient(send),
      currentIdentity: current ?? () => _account,
      device: () async => {
        'mid': 'fixture',
        'uuid': 'fixture',
        'dfid': 'fixture',
      },
    ),
  ),
  _account,
);

class _Playback implements TogetherPlayback {
  final events = StreamController<String>.broadcast(sync: true);
  @override
  Track? current;
  @override
  List<Track> queue = [];
  @override
  bool playing = false;
  @override
  Duration position = Duration.zero;
  @override
  Stream<String> get commands => events.stream;
  int loads = 0;
  @override
  Future<void> load(
    TogetherSong song, {
    required bool autoplay,
    required Duration position,
    List<TogetherSong> queue = const [],
  }) async {
    loads++;
    current = song.track;
    this.queue = queue.map((entry) => entry.track).toList();
    this.position = position;
    playing = autoplay;
    events.add(autoplay ? 'play' : 'pause');
  }

  @override
  Future<void> seek(Duration position) async {
    this.position = position;
    events.add('seek');
  }

  @override
  Future<void> setPlaying(bool value) async {
    playing = value;
    events.add(value ? 'play' : 'pause');
  }
}

/// This server holds the authoritative queue independently from snapshots.
/// A snapshot intentionally exposes only four rights rows, as the native
/// SyncPlayerRespEntity contract allows, while fetch_list exposes all songs.
class _RoomServer {
  String eventId = 'fixture-event';
  final permissions = <int, int>{};
  final songs = List.generate(8, (index) => _song(index + 1));
  int current = 0, version = 1;
  bool playing = false, acceptSwitch = true, rejectSwitchReceipt = false;
  bool rejectPlayReceipt = false, resetPlayingOnSwitch = false;
  final switches = <Map<String, dynamic>>[];
  final edits = <Map<String, dynamic>>[];
  final modes = <Map<String, dynamic>>[];
  final additions = <Map<String, dynamic>>[];
  final firstAdd = Completer<void>();
  Completer<void>? addGate;
  bool rejectAddReceipt = false;
  bool acceptMode = true;
  int mode = 1;
  int plays = 0, reads = 0, positionSeconds = 0;
  final seeks = <int>[];
  int? reportedQuantity;
  Completer<void>? switchGate;
  Completer<http.Response>? delayedRead;

  Map<String, Object?> snapshot() => {
    'list_version': 'version-$version',
    'pause': playing ? 1 : 2,
    'room_type': 1,
    'play_mode': mode,
    'progress_info': {
      'cur_song': songs.elementAtOrNull(current)?.hash ?? '',
      'album_audio_id': songs.elementAtOrNull(current)?.mixId ?? '',
      'progress': positionSeconds,
    },
    'songs_info': [
      for (final song in songs.take(4))
        {
          ..._row(song),
          if (permissions[int.parse(song.mixId)] case final code?) ...{
            'canplay': code,
            'hash_offset': {'start_ms': 0, 'end_ms': 60000},
          },
        },
    ],
  };

  Future<http.Response> send(http.Request request) async {
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    switch (request.url.path.split('/').last) {
      case 'get_status':
        return _ok({'status': 1, 'eid': eventId});
      case 'userlist':
        return _ok({
          'members': [
            {'userid': '12345', 'nickname': 'Owner', 'status': 1},
            {'userid': '54321', 'nickname': 'Guest', 'status': 1},
          ],
        });
      case 'rpt':
        return _ok({'listen_with_ts': 18420, 'duration': 36, 'dress_id': 1});
      case 'sync_player':
        reads++;
        final pending = delayedRead;
        if (pending != null) {
          delayedRead = null;
          return pending.future;
        }
        return _ok(snapshot());
      case 'fetch_list':
        // Serve two pages even though the request allows a larger page.
        final cursor = body['audio'] as Map<String, dynamic>?;
        final start = cursor == null
            ? 0
            : songs.indexWhere((song) => song.mixId == cursor['audio_id']) + 1;
        return _ok({
          'quantity': reportedQuantity ?? songs.length,
          'list_version': 'version-$version',
          'songs_info': songs
              .skip(start)
              .take(reportedQuantity == null ? 4 : 500)
              .map(_row)
              .toList(),
        });
      case 'sw':
        switches.add(body);
        expect(body['list_version'], 'version-$version');
        expect(body['prev_song'], int.parse(songs[current].mixId));
        final selected = body['audio'] as Map<String, dynamic>;
        expect(selected['audio_id'], isA<String>());
        if (switchGate case final gate?) await gate.future;
        if (acceptSwitch) {
          current = songs.indexWhere(
            (song) => song.mixId == selected['audio_id'],
          );
          expect(current, isNonNegative);
          if (resetPlayingOnSwitch) playing = false;
          version++;
        }
        if (rejectSwitchReceipt) {
          return http.Response(
            jsonEncode({'status': 0, 'errcode': 30002}),
            200,
          );
        }
        return _ok({'list_version': 'version-$version'});
      case 'player_opr':
        if (body['play_mode'] case final int value) {
          modes.add(body);
          if (acceptMode) mode = value;
          return _ok({});
        }
        if (body['action'] == 2) {
          positionSeconds = body['progress'] as int;
          seeks.add(positionSeconds);
          return _ok({});
        }
        plays++;
        playing = body['pause'] == 1;
        if (rejectPlayReceipt) {
          return http.Response(
            jsonEncode({'status': 0, 'errcode': 30002}),
            200,
          );
        }
        return _ok({});
      case 'edit':
        edits.add(body);
        expect(body['list_version'], 'version-$version');
        final currentSong = songs[current];
        final action = (body['actions'] as List).single as Map;
        final source = action['src'] as Map;
        final moved = songs.removeAt(
          songs.indexWhere((song) => song.mixId == source['audio_id']),
        );
        expect(source['hash'], moved.hash);
        if (action['act_type'] == 2) {
          final dest = action['dst'] as Map;
          songs.insert(
            songs.indexWhere((song) => song.mixId == dest['audio_id']) + 1,
            moved,
          );
        } else {
          expect(action['act_type'], 1);
          expect(action, isNot(contains('dst')));
        }
        current = songs.indexOf(currentSong);
        if (current < 0) current = 0;
        if (songs.isEmpty) playing = false;
        return _ok({'list_version': 'version-${++version}'});
      case 'add':
        expect(body['list_version'], 'version-$version');
        additions.add(body);
        if (!firstAdd.isCompleted) firstAdd.complete();
        if (addGate case final gate?) await gate.future;
        if (body['action'] == 3) {
          songs.clear();
        } else {
          expect(body['action'], 2);
        }
        final added = body['audios'] as List;
        for (final row in added.cast<Map>()) {
          songs.add(_song(int.parse(row['audio_id'] as String)));
        }
        if (body['progress_info'] case final Map progress) {
          current = songs.indexWhere(
            (song) => song.mixId == progress['album_audio_id'],
          );
          playing = progress['pause'] == 1;
        }
        version++;
        if (rejectAddReceipt) {
          return http.Response(
            jsonEncode({'status': 0, 'errcode': 30002}),
            200,
          );
        }
        return _ok({
          'list_version': 'version-$version',
          'handled_cnt': added.length,
        });
      default:
        throw StateError('Unexpected fixture request ${request.url.path}');
    }
  }
}

void main() {
  setUpAll(initialize143QA);
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'room reads every row even when Kugou reports a lower quantity',
    () async {
      final server = _RoomServer()..reportedQuantity = 3;
      final room = await _repository(server.send).playlist(_room);
      expect(room.songs.map((song) => song.mixId), [
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        '8',
      ]);
    },
  );

  test(
    'guarded Play All replaces the room queue before the local decoder changes',
    () async {
      final server = _RoomServer()..addGate = Completer<void>();
      final handler = MestingAudioHandler(
        tracks: [],
        player: DeterministicAudioPlayer(),
        prefixWarmer: (_) async {},
      );
      handler.configureTrackPlaybackResolver(
        (track) async =>
            track.copyWith(audioAsset: 'file:///synthetic-room-recording.m4a'),
      );
      final controller = KugouFriendListenController(
        _repository(server.send),
        MestingTogetherPlayback(handler),
        hasPublicRoom: () => false,
      )..room = _room;
      final guest = _Playback();
      final follower = KugouFriendListenController(
        _repository(server.send),
        guest,
        hasPublicRoom: () => false,
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        follower.dispose();
        await guest.events.close();
        await handler.debugDispose();
      });
      await controller.refresh();

      final choices = [_song(21), _song(22), _song(23)];
      final previous = handler.mediaItem.value?.id;
      final selection = handler.replaceQueue(
        choices.map((song) => song.track).toList(),
        togetherGuard: () => true,
      );
      await server.firstAdd.future;
      expect(handler.mediaItem.value?.id, previous);
      expect(server.songs.first.mixId, '1');
      expect(server.additions.single['action'], 3);
      expect(
        server.additions.single['progress_info'],
        containsPair('album_audio_id', '21'),
      );
      server.addGate!.complete();
      await selection;
      expect(controller.error, isEmpty);
      expect(server.songs.map((song) => song.mixId), ['21', '22', '23']);
      expect(handler.mediaItem.value?.id, choices.first.track.id);
      expect(server.playing, isTrue);
      await follower.refresh();
      expect(guest.current?.id, choices.first.track.id);
      expect(guest.queue.map((track) => track.platformSongId), [
        '21',
        '22',
        '23',
      ]);
      expect(server.additions, hasLength(1));
    },
  );

  test(
    'a lost replacement response is reconciled once by ordered read-back',
    () async {
      final server = _RoomServer()..rejectAddReceipt = true;
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await playback.events.close();
      });
      expect(
        await controller.replaceSharedQueue([_song(41).track, _song(42).track]),
        isTrue,
        reason: controller.error,
      );
      expect(server.additions, hasLength(1));
      expect(server.songs.map((song) => song.mixId), ['41', '42']);
      expect(playback.current?.platformSongId, '41');
    },
  );

  test(
    'Concept host publishes the next batch before the tail finishes',
    () async {
      final server = _RoomServer()
        ..current = 7
        ..playing = true
        ..positionSeconds = 40
        ..eventId = 'concept1012:42';
      final tail = server.songs.last;
      server.songs[7] = TogetherSong(
        hash: tail.hash,
        mixId: tail.mixId,
        title: tail.title,
        duration: const Duration(minutes: 4),
      );
      final playback = _Playback();
      final controller =
          KugouFriendListenController(
              _repository(server.send),
              playback,
              hasPublicRoom: () => false,
              loadRecommendations: (_) async => [_song(99).track],
            )
            ..room = const KugouFriendRoom(
              id: 42,
              eventId: 'concept1012:42',
              ownerId: '12345',
              listVersion: 'version-1',
            );
      addTearDown(() async {
        controller.dispose();
        await playback.events.close();
      });
      await controller.refresh();
      await Future<void>.delayed(Duration.zero);
      await controller.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(server.additions, hasLength(1));
      expect(controller.songs.last.mixId, '99');
      expect(playback.current?.platformSongId, '8');
      expect(server.switches, isEmpty);
      expect(server.seeks, isEmpty);
      expect(server.positionSeconds, 40);
      expect(await controller.next(automatic: true), isTrue);
      expect(playback.current?.platformSongId, '99');
      expect(server.additions, hasLength(1));
    },
  );

  test('a same-version clock wrap at the real tail appends once', () async {
    final server = _RoomServer()
      ..current = 7
      ..playing = true;
    final last = server.songs.last;
    server.songs[7] = TogetherSong(
      hash: last.hash,
      mixId: last.mixId,
      title: last.title,
      duration: const Duration(minutes: 4),
    );
    final playback = _Playback();
    final requestedAnchors = <String>[];
    final controller = KugouFriendListenController(
      _repository(server.send),
      playback,
      hasPublicRoom: () => false,
      loadRecommendations: (anchor) async {
        requestedAnchors.add(anchor.platformSongId);
        return [_song(1).track, _song(99).track];
      },
    )..room = _room;
    addTearDown(() async {
      controller.dispose();
      await playback.events.close();
    });
    await controller.refresh();
    expect(playback.current?.platformSongId, '8');
    expect(requestedAnchors, ['8']);
    expect(server.additions, isEmpty);

    playback.position = const Duration(seconds: 239);
    server.current = 0;
    await controller.refresh();
    expect(playback.current?.platformSongId, '8');

    playback.position = const Duration(minutes: 4);
    expect(
      await controller.next(automatic: true),
      true,
      reason: controller.error,
    );
    expect(requestedAnchors.where((anchor) => anchor == '8'), ['8']);
    expect(server.additions, hasLength(1));
    expect(server.songs.map((song) => song.mixId), [
      '1',
      '2',
      '3',
      '4',
      '5',
      '6',
      '7',
      '8',
      '99',
    ]);
    expect(server.switches.single['prev_song'], 1);
    expect(playback.current?.platformSongId, '99');
  });

  test(
    'explicit list repeat wraps, then sequential mode can refill the tail',
    () async {
      final server = _RoomServer()
        ..current = 7
        ..playing = true;
      final playback = _Playback();
      final requestedAnchors = <String>[];
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
        loadRecommendations: (anchor) async {
          requestedAnchors.add(anchor.platformSongId);
          // Different recording IDs can be versions of the same song title.
          return [_song(2).track, _song(90, title: _song(2).title).track];
        },
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await playback.events.close();
      });
      await controller.refresh();
      expect(await controller.setRoomMode(PlaybackMode.list), isTrue);
      expect(requestedAnchors, ['8']);
      // Simulate a switch receipt that still contains a saved head position.
      server.positionSeconds = 97;
      expect(
        await controller.next(automatic: true),
        isTrue,
        reason: controller.error,
      );
      expect(playback.current?.platformSongId, '1');
      expect(playback.position, Duration.zero);
      expect(server.seeks, [0]);
      expect(server.additions, isEmpty);
      expect(requestedAnchors, ['8']);
      expect(await controller.setRoomMode(PlaybackMode.sequential), isTrue);
      await controller.selectSong(_song(8));
      expect(
        await controller.next(automatic: true),
        isTrue,
        reason: controller.error,
      );
      expect(requestedAnchors.where((anchor) => anchor == '8'), ['8']);
      expect(server.additions.single['action'], 2);
      expect(server.songs.map((song) => song.mixId), [
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        '8',
        '90',
      ]);
      expect(playback.current?.platformSongId, '90');
    },
  );

  test('follower loads a confirmed tail-to-head switch from zero', () async {
    final server = _RoomServer()
      ..current = 7
      ..playing = true;
    final tail = server.songs.last;
    server.songs[7] = TogetherSong(
      hash: tail.hash,
      mixId: tail.mixId,
      title: tail.title,
      duration: const Duration(minutes: 4),
    );
    final playback = _Playback();
    var requests = 0;
    final controller =
        KugouFriendListenController(
            _repository(server.send),
            playback,
            hasPublicRoom: () => false,
            loadRecommendations: (_) async {
              requests++;
              return const [];
            },
          )
          ..room = const KugouFriendRoom(
            id: 42,
            eventId: 'fixture-event',
            ownerId: '54321',
            listVersion: 'version-1',
          );
    addTearDown(() async {
      controller.dispose();
      await playback.events.close();
    });
    await controller.refresh();
    playback.position = const Duration(seconds: 239);
    server
      ..current = 0
      ..positionSeconds = 1
      ..version += 1;
    await controller.refresh();
    expect(playback.current?.platformSongId, '1');
    expect(playback.position, Duration.zero);
    expect(requests, 0);
    expect(server.additions, isEmpty);
  });

  test(
    'failed single-loop prefetch preserves the confirmed room state',
    () async {
      final server = _RoomServer()
        ..mode = 2
        ..playing = true
        ..positionSeconds = 27;
      final playback = _Playback();
      var requests = 0;
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
        loadRecommendations: (_) async {
          requests++;
          throw StateError('synthetic recommendation failure');
        },
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await playback.events.close();
      });
      await controller.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(requests, 1);
      expect(playback.position, const Duration(seconds: 27));
      expect(playback.playing, isTrue);
      expect(server.additions, isEmpty);

      expect(
        await controller.next(automatic: true),
        isTrue,
        reason: controller.error,
      );
      expect(playback.current?.platformSongId, '1');
      expect(playback.position, Duration.zero);
      expect(playback.playing, isTrue);
      expect(server.additions, isEmpty);
      expect(controller.songs, hasLength(8));
    },
  );

  test(
    'shuffle exhausts each shared recording before asking Kugou for more',
    () async {
      final server = _RoomServer()
        ..mode = 3
        ..playing = true;
      final playback = _Playback();
      var pulls = 0;
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
        loadRecommendations: (_) async {
          pulls++;
          return [_song(98).track];
        },
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await playback.events.close();
      });
      await controller.refresh();
      final played = {playback.current!.platformSongId};
      for (var i = 1; i < 8; i++) {
        expect(
          await controller.next(automatic: true),
          isTrue,
          reason: controller.error,
        );
        expect(played.add(playback.current!.platformSongId), isTrue);
      }
      expect(pulls, 0);
      expect(
        await controller.next(automatic: true),
        isTrue,
        reason: controller.error,
      );
      expect(pulls, 1);
      expect(playback.current?.platformSongId, '98');
    },
  );

  test(
    'room mode and queue edits require matching official read-back',
    () async {
      final server = _RoomServer();
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await playback.events.close();
      });
      expect(await controller.refreshPlaylist(), isTrue);
      expect(await controller.setRoomMode(PlaybackMode.single), isTrue);
      expect(controller.roomPlaybackMode, PlaybackMode.single);
      expect(server.modes.single['action'], 1);
      expect(server.modes.single['play_mode'], 2);
      server.acceptMode = false;
      expect(await controller.setRoomMode(PlaybackMode.random), isFalse);
      expect(controller.roomPlaybackMode, PlaybackMode.single);
      expect(server.modes.length, 2);

      final version = controller.playlistVersion;
      expect(
        await controller.editPlaylist(
          _song(2),
          after: _song(4),
          displayedVersion: version,
        ),
        isTrue,
      );
      expect(controller.songs.take(4).map((song) => song.mixId), [
        '1',
        '3',
        '4',
        '2',
      ]);
      expect(
        await controller.editPlaylist(_song(2), displayedVersion: version),
        isFalse,
      );
      expect(server.edits.length, 1);
      expect(
        await controller.editPlaylist(
          _song(2),
          displayedVersion: controller.playlistVersion,
        ),
        isTrue,
      );
      expect(controller.songs.map((song) => song.mixId), isNot(contains('2')));
      expect(server.edits.length, 2);
    },
  );

  testWidgets('first room list uses sweep skeleton and refresh retains songs', (
    tester,
  ) async {
    final server = _RoomServer();
    final pending = Completer<http.Response>();
    server.delayedRead = pending;
    final playback = _Playback();
    final controller = KugouFriendListenController(
      _repository(server.send),
      playback,
      hasPublicRoom: () => false,
    )..room = _room;
    try {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showKugouFriendQueueSheet(context, controller),
                child: const Text('打开列表'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开列表'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MusicSkeletonRows), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      pending.complete(_ok(server.snapshot()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(MusicSkeletonRows), findsNothing);
      expect(find.text('Synthetic recording 1'), findsOneWidget);
      final again = Completer<http.Response>();
      server.delayedRead = again;
      final refresh = controller.refreshPlaylist();
      await tester.pump();
      expect(find.byType(MusicActivityIndicator), findsNothing);
      expect(find.text('Synthetic recording 1'), findsOneWidget);
      final reads = server.reads;
      final list = find.byType(ListView);
      await tester.drag(list, const Offset(0, 140));
      await tester.drag(list, const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 350));
      expect(server.reads, reads);
      expect(find.byType(RefreshIndicator), findsNothing);
      expect(find.textContaining('一起听待播列表'), findsOneWidget);
      again.complete(_ok(server.snapshot()));
      await refresh;
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      controller.dispose();
      await playback.events.close();
    }
  });

  testWidgets('a room queue drag survives the adaptive glass switch', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final server = _RoomServer();
    final playback = _Playback();
    final activity = GlassInteraction();
    final controller = KugouFriendListenController(
      _repository(server.send),
      playback,
      hasPublicRoom: () => false,
    )..room = _room;
    try {
      await controller.refreshPlaylist();
      await tester.pumpWidget(
        GlassRendererScope(
          performance: false,
          interaction: activity,
          child: GlassInteractionScope(
            controller: activity,
            child: NotificationListener<ScrollNotification>(
              onNotification: activity.observeScroll,
              child: MaterialApp(
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () =>
                          showKugouFriendQueueSheet(context, controller),
                      child: const Text('打开动态玻璃列表'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开动态玻璃列表'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 130));
      final list = find.byType(ListView);
      final scrollable = find.descendant(
        of: list,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.maxScrollExtent, greaterThan(100));
      final gesture = await tester.startGesture(tester.getCenter(list));
      await gesture.moveBy(const Offset(0, -45));
      await tester.pump(const Duration(milliseconds: 16));
      expect(activity.value, isTrue);
      await gesture.moveBy(const Offset(0, -190));
      await tester.pump(const Duration(milliseconds: 16));
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.state<ScrollableState>(scrollable).position,
        same(position),
      );
      expect(position.pixels, greaterThan(100));
      await tester.pumpWidget(const SizedBox.shrink());
    } finally {
      controller.dispose();
      activity.dispose();
      await playback.events.close();
    }
  });

  testWidgets('single-song footprints use the queue sweep skeleton', (
    tester,
  ) async {
    final reply = Completer<void>();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          platformAccountProvider.overrideWith(_RoomAccount.new),
          kugouQueueSongHistoryProvider.overrideWith((ref) async {
            await reply.future;
            return [];
          }),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: KugouQueueHistoryView(
              playlists: false,
              onSong: (track, {playAll, collection}) async => true,
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(MusicSkeletonRows), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    reply.complete();
    await tester.pump();
    expect(find.text('还没有官方单曲足迹'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final dark in [false, true]) {
    testWidgets('room footer belongs only to active queue dark=$dark', (
      tester,
    ) async {
      final server = _RoomServer();
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      try {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              platformAccountProvider.overrideWith(_RoomAccount.new),
              kugouQueueHistoryProvider.overrideWith(_RoomHistory.new),
              kugouQueueSongHistoryProvider.overrideWith((_) async => []),
            ],
            child: MaterialApp(
              theme: theme143(dark),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(
                  context,
                ).copyWith(textScaler: TextScaler.linear(1.5)),
                child: RepaintBoundary(
                  key: const ValueKey('room144-render'),
                  child: child!,
                ),
              ),
              home: Scaffold(
                body: Builder(
                  builder: (context) => TextButton(
                    onPressed: () =>
                        showKugouFriendQueueSheet(context, controller),
                    child: const Text('打开列表'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开列表'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('queue-playback-mode')),
          findsOneWidget,
        );
        // The compact footer must retain the room's supported menu choices.
        await tester.tap(find.byKey(const ValueKey('queue-playback-mode')));
        await tester.pumpAndSettle();
        for (final mode in KugouFriendListenController.roomPlaybackModes) {
          expect(
            find.byKey(ValueKey('queue-mode-${mode.name}')),
            findsOneWidget,
          );
        }
        expect(find.byKey(const ValueKey('queue-mode-list')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('queue-mode-random')));
        await tester.pumpAndSettle();
        expect(server.modes, hasLength(1));
        expect(controller.roomPlaybackMode, PlaybackMode.random);
        const output = String.fromEnvironment('QUEUE144_UI_OUTPUT');
        if (output.isNotEmpty) {
          final future = tester
              .renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('room144-render')),
              )
              .toImage();
          await tester.runAsync(() async {
            final rendered = await future;
            final data = await rendered.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await Directory(output).create(recursive: true);
            await File(
              '$output/room-footer-${dark ? 'dark' : 'light'}.png',
            ).writeAsBytes(data!.buffer.asUint8List());
            rendered.dispose();
          });
        }
        for (final label in ['单曲足迹', '歌单足迹']) {
          await tester.ensureVisible(find.text(label));
          await tester.tap(find.text(label));
          await tester.pumpAndSettle();
          expect(
            find.byKey(const ValueKey('queue-playback-mode')),
            findsNothing,
          );
          expect(find.text('编辑'), findsNothing);
          expect(find.text('最近'), findsNothing);
        }
        expect(find.text('暂无歌单足迹'), findsOneWidget);
        await tester.ensureVisible(find.text('正在播放'));
        await tester.tap(find.text('正在播放'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('queue-playback-mode')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      } finally {
        controller.dispose();
        await playback.events.close();
      }
    });
  }

  test(
    'paginated queue uses its cursor, keeps order and checks identity',
    () async {
      final requests = <Map<String, dynamic>>[];
      var identity = _account;
      final repository = _repository((request) async {
        requests.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (requests.length == 1) {
          return _ok({
            'quantity': 7,
            'list_version': 'full',
            'songs_info': List.generate(3, (index) => _row(_song(index + 1))),
          });
        }
        expect(requests.last['audio'], {
          'hash': _song(3).hash,
          'audio_id': '3',
        });
        return _ok({
          'quantity': 7,
          'list_version': 'full',
          'songs_info': List.generate(4, (index) => _row(_song(index + 4))),
        });
      }, current: () => identity);
      final result = await repository.playlist(_room);
      expect(result.songs.map((song) => song.mixId), [
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
      ]);
      expect(requests.length, 2);
      identity = const PlatformSession(userId: '99999', token: 'retired');
      await expectLater(
        repository.playlist(_room),
        throwsA(isA<KugouOfficialException>()),
      );
      expect(requests.length, 2);
    },
  );

  for (final changed in [false, true]) {
    test(
      'incomplete pagination rejects ${changed ? 'version change' : 'repeated cursor'}',
      () async {
        var calls = 0;
        final repository = _repository((request) async {
          calls++;
          return _ok({
            'quantity': 7,
            'list_version': changed && calls > 1 ? 'new' : 'old',
            'songs_info': [_row(_song(1)), _row(_song(2))],
          });
        });
        await expectLater(
          repository.playlist(_room),
          throwsA(isA<KugouOfficialException>()),
        );
        expect(calls, 2);
      },
    );
  }

  test(
    'init and add retain all 100 songs and finalize progress once',
    () async {
      final requests = <Map<String, dynamic>>[];
      final repository = _repository((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        if (request.url.path.endsWith('/init')) {
          return _ok({
            'roomid': 42,
            'eid': 'fixture-event',
            'max_s_cnt': 500,
            'list_version': 'batch-1',
          });
        }
        expect(request.url.path, '/genting/v4/music/add');
        expect(body['list_version'], 'batch-${requests.length - 1}');
        expect(body['action'], 2);
        return _ok({
          'list_version': 'batch-${requests.length}',
          'handled_cnt': (body['audios'] as List).length,
        });
      });
      final room = await repository.create(
        _song(1),
        const Duration(seconds: 9),
        false,
        following: List.generate(99, (index) => _song(index + 2)),
      );
      expect(room.listVersion, 'batch-3');
      expect(requests.map((body) => body['sendall']), [0, 0, 1]);
      expect(
        requests.take(2).every((body) => !body.containsKey('progress_info')),
        true,
      );
      expect(requests.last['progress_info'], containsPair('pause', 2));
      final ids = requests
          .expand((body) => body['audios'] as List)
          .map((row) => (row as Map)['audio_id'])
          .toList();
      expect(ids, List.generate(100, (index) => '${index + 1}'));
    },
  );

  test(
    'unconfirmed append retains the accepted room without resending init',
    () async {
      var init = 0, add = 0, close = 0;
      final repository = _repository((request) async {
        if (request.url.path.endsWith('/init')) {
          init++;
          return _ok({
            'roomid': 42,
            'eid': 'fixture-event',
            'list_version': 'v1',
          });
        }
        if (request.url.path.endsWith('/close')) {
          close++;
        } else {
          add++;
        }
        return http.Response(jsonEncode({'status': 0, 'errcode': 30002}), 200);
      });
      await expectLater(
        repository.create(
          _song(1),
          Duration.zero,
          false,
          following: List.generate(50, (index) => _song(index + 2)),
        ),
        throwsA(
          isA<KugouFriendPlaylistFailure>().having(
            (failure) => failure.room.id,
            'room',
            42,
          ),
        ),
      );
      expect(init, 1);
      expect(add, 1);
      expect(close, 1);
    },
  );

  test(
    'reused init replaces its previous short queue before inviting',
    () async {
      final requests = <Map<String, dynamic>>[];
      final repository = _repository((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        requests.add(body);
        if (request.url.path.endsWith('/init')) {
          return _ok({
            'roomid': 42,
            'eid': 'fixture-event',
            'is_prev': 1,
            'songscount': 5,
            'max_s_cnt': 500,
            'list_version': 'existing-five',
          });
        }
        expect(request.url.path, '/genting/v4/music/add');
        expect(body['action'], 3);
        expect(body['list_version'], 'existing-five');
        expect(body['sendall'], 1);
        return _ok({'list_version': 'replaced-eight', 'handled_cnt': 8});
      });
      final room = await repository.create(
        _song(1),
        Duration.zero,
        true,
        following: List.generate(7, (index) => _song(index + 2)),
      );
      expect(room.listVersion, 'replaced-eight');
      expect(requests.last['audios'], hasLength(8));
      expect(requests.last['progress_info'], containsPair('pause', 1));
    },
  );

  for (final host in [true, false]) {
    test(
      'room list selection syncs an arbitrary recording host=$host',
      () async {
        final server = _RoomServer();
        final playback = _Playback();
        final controller =
            KugouFriendListenController(
                _repository(server.send),
                playback,
                hasPublicRoom: () => false,
              )
              ..room = KugouFriendRoom(
                id: 42,
                eventId: 'fixture-event',
                ownerId: host ? '12345' : '54321',
                listVersion: 'version-1',
              )
              ..peer = const KugouContact(
                id: '54321',
                name: 'Guest',
                roomStatus: 1,
              );
        try {
          expect(await controller.refreshPlaylist(), isTrue);
          expect(controller.songs, hasLength(8));
          expect(
            await controller.selectSong(controller.songs[6]),
            isTrue,
            reason: controller.error,
          );
          expect(server.current, 6);
          expect(playback.current?.platformSongId, '7');
          expect(playback.playing, isFalse);
          expect(server.switches, hasLength(1));
          expect(await controller.next(forward: false), isTrue);
          expect(server.current, 5);
          expect(playback.current?.platformSongId, '6');
          expect(playback.playing, isTrue);
        } finally {
          controller.dispose();
          await playback.events.close();
        }
      },
    );

    test(
      '${host ? 'owner' : 'guest'} starts playback on each manual skip while paused',
      () async {
        final server = _RoomServer();
        final playback = _Playback();
        final controller = KugouFriendListenController(
          _repository(server.send),
          playback,
          hasPublicRoom: () => false,
        );
        controller.room = KugouFriendRoom(
          id: 42,
          eventId: 'fixture-event',
          ownerId: host ? '12345' : '54321',
          listVersion: 'version-1',
        );
        controller.peer = const KugouContact(
          id: '54321',
          name: 'Guest',
          roomStatus: 1,
        );
        try {
          for (var index = 1; index < 8; index++) {
            server.playing = false;
            expect(await controller.next(), true, reason: controller.error);
            expect(playback.current?.platformSongId, '${index + 1}');
            expect(playback.playing, true);
            expect(server.playing, true);
            expect(playback.queue, hasLength(8 - index));
            expect(controller.songs, hasLength(8));
          }
          expect(server.switches.length, 7);
          expect(server.switches.every((body) => body['is_auto'] == 0), true);
          expect(server.plays, 7);
          server.playing = false;
          expect(await controller.next(forward: false), isTrue);
          expect(playback.current?.platformSongId, '7');
          expect(playback.playing, isTrue);
          expect(server.playing, isTrue);
        } finally {
          controller.dispose();
          await playback.events.close();
        }
      },
    );
  }

  testWidgets('confirmed room preview stops with no shared track advance', (
    tester,
  ) async {
    final server = _RoomServer()
      ..playing = true
      ..positionSeconds = 55
      ..permissions[1] = 2;
    final playback = _Playback();
    final controller = KugouFriendListenController(
      _repository(server.send),
      playback,
      hasPublicRoom: () => false,
    )..room = _room;
    try {
      await controller.refresh();
      expect(playback.current?.platformSongId, '1');
      expect(playback.playing, true);
      expect(controller.roomPlaybackNotice, contains('仅可试听'));
      expect(await controller.seek(const Duration(seconds: 193)), false);
      expect(server.seeks, isEmpty);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(server.plays, 1);
      expect(server.switches, isEmpty);
      expect(server.playing, false);
      expect(playback.current?.platformSongId, '1');
      expect(playback.playing, false);
      expect(controller.roomPlaybackNotice, contains('已暂停'));
      expect(await controller.selectSong(server.songs[1]), true);
      expect(server.switches.single['is_auto'], 0);
      expect(playback.current?.platformSongId, '2');
      expect(controller.roomPlaybackNotice, isEmpty);
    } finally {
      controller.dispose();
      await playback.events.close();
    }
  });

  test(
    'a full authorization can share a 60-second offset and still play past it',
    () async {
      final server = _RoomServer()
        ..playing = true
        ..positionSeconds = 73
        ..permissions[1] = 1;
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      try {
        await controller.refresh();
        expect(playback.position, const Duration(seconds: 73));
        expect(playback.playing, true);
        expect(controller.roomPlaybackNotice, isEmpty);
        expect(await controller.seek(const Duration(seconds: 193)), true);
        expect(server.seeks.single, 193);
        expect(server.plays, 0);
        expect(server.switches, isEmpty);
      } finally {
        controller.dispose();
        await playback.events.close();
      }
    },
  );

  test(
    'an explicit switch confirms the target before clearing old progress',
    () async {
      final server = _RoomServer()..positionSeconds = 65;
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      try {
        await controller.refresh();
        expect(await controller.next(), true, reason: controller.error);
        expect(server.switches.single['is_auto'], 0);
        expect(server.seeks, [0]);
        expect(playback.current?.platformSongId, '2');
        expect(playback.position, Duration.zero);
      } finally {
        controller.dispose();
        await playback.events.close();
      }
    },
  );

  test(
    'rollover corrections follow the new recording and yield to later seeks',
    () {
      KugouRoomPlaybackPoint point(int id, int seconds, int updated) {
        final song = _song(id);
        return KugouRoomPlaybackPoint.read({
          'timestamp': updated,
          'pause': 1,
          'progress_info': {
            'cur_song': song.hash,
            'album_audio_id': song.mixId,
            'progress': seconds,
          },
        })!;
      }

      final rollover = KugouRoomCarriedProgress.detect(
        previous: point(1, 124, 100),
        incoming: point(2, 65, 101),
        previousEnd: const Duration(seconds: 60),
      );
      expect(rollover?.correctedPosition(point(2, 65, 101)), Duration.zero);
      expect(
        rollover?.correctedPosition(point(2, 68, 104)),
        const Duration(seconds: 3),
      );
      expect(rollover?.correctedPosition(point(2, 193, 104)), isNull);
      expect(rollover?.correctedPosition(point(3, 68, 104)), isNull);
      expect(
        KugouRoomCarriedProgress.detect(
          previous: point(1, 59, 100),
          incoming: point(2, 1, 102),
          previousEnd: const Duration(seconds: 60),
        ),
        isNull,
      );
    },
  );

  test(
    'a direct song tap waits for the shared selection before loading',
    () async {
      final server = _RoomServer()..addGate = Completer<void>();
      final handler = MestingAudioHandler(
        tracks: [],
        player: DeterministicAudioPlayer(),
        prefixWarmer: (_) async {},
      );
      handler.configureTrackPlaybackResolver(
        (track) async =>
            track.copyWith(audioAsset: 'file:///synthetic-room-recording.m4a'),
      );
      final controller = KugouFriendListenController(
        _repository(server.send),
        MestingTogetherPlayback(handler),
        hasPublicRoom: () => false,
      )..room = _room;
      try {
        await controller.refresh();
        final previous = handler.mediaItem.value?.id;
        final selection = handler.playSingleTrack(_song(21).track);
        await server.firstAdd.future;
        expect(handler.mediaItem.value?.id, previous);
        expect(server.switches, isEmpty);
        server.addGate!.complete();
        await selection;
        expect(controller.error, isEmpty);
        expect(server.switches.single['is_auto'], 0);
        expect(server.additions.single['action'], 2);
        expect(server.songs, hasLength(9));
        expect(handler.mediaItem.value?.id, _song(21).track.id);
      } finally {
        if (!server.addGate!.isCompleted) server.addGate!.complete();
        controller.dispose();
        await handler.debugDispose();
      }
    },
  );

  test('natural completion is emitted only by the owner', () async {
    final server = _RoomServer();
    final playback = _Playback();
    final controller =
        KugouFriendListenController(
            _repository(server.send),
            playback,
            hasPublicRoom: () => false,
          )
          ..room = const KugouFriendRoom(
            id: 42,
            eventId: 'fixture-event',
            ownerId: '54321',
            listVersion: 'version-1',
          );
    try {
      await controller.next(automatic: true);
      expect(server.switches, isEmpty);
      controller.room = _room;
      expect(await controller.next(automatic: true), true);
      expect(server.switches.single['is_auto'], 1);
    } finally {
      controller.dispose();
      await playback.events.close();
    }
  });

  for (final accepted in [true, false]) {
    test(
      '30002 ${accepted ? 'accepted' : 'rejected'} switch is read back without repeated writes',
      () async {
        final server = _RoomServer()
          ..acceptSwitch = accepted
          ..rejectSwitchReceipt = true;
        final playback = _Playback();
        final controller = KugouFriendListenController(
          _repository(server.send),
          playback,
          hasPublicRoom: () => false,
        )..room = _room;
        try {
          expect(await controller.next(), accepted);
          expect(server.switches, hasLength(1));
          if (accepted) {
            expect(playback.playing, true);
            expect(playback.current?.platformSongId, '2');
          } else {
            expect(controller.error, contains('30002'));
            expect(playback.loads, 0);
            expect(server.plays, 0);
          }
        } finally {
          controller.dispose();
          await playback.events.close();
        }
      },
    );
  }

  test(
    'overlapping next and a delayed old poll do not overwrite confirmed playback',
    () async {
      final server = _RoomServer();
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      try {
        final old = _ok(server.snapshot());
        final delayed = Completer<http.Response>();
        server.delayedRead = delayed;
        final poll = controller.refresh();
        while (server.reads == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        final gate = Completer<void>();
        server.switchGate = gate;
        final next = controller.next();
        while (server.switches.isEmpty) {
          await Future<void>.delayed(Duration.zero);
        }
        expect(await controller.next(), false);
        gate.complete();
        expect(await next, true);
        delayed.complete(old);
        await poll;
        expect(playback.current?.platformSongId, '2');
        expect(playback.loads, 1);
        expect(server.switches, hasLength(1));
      } finally {
        controller.dispose();
        await playback.events.close();
      }
    },
  );

  test(
    'lost play acknowledgement is confirmed without a duplicate play write',
    () async {
      final server = _RoomServer()
        ..playing = true
        ..resetPlayingOnSwitch = true
        ..rejectPlayReceipt = true;
      final playback = _Playback();
      final controller = KugouFriendListenController(
        _repository(server.send),
        playback,
        hasPublicRoom: () => false,
      )..room = _room;
      try {
        expect(await controller.next(), true);
        expect(server.plays, 1);
        expect(playback.playing, true);
      } finally {
        controller.dispose();
        await playback.events.close();
      }
    },
  );

  test(
    'audio-service skip is owned by the room and queue metadata keeps the bound source',
    () async {
      final player = DeterministicAudioPlayer();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      // The deterministic decoder never opens this source. Keep the adapter
      // test independent of the platform cache/path-provider plugin.
      handler.configureTrackPlaybackResolver(
        (track) async =>
            track.copyWith(audioAsset: 'file:///synthetic-room-recording.m4a'),
      );
      final songs = List.generate(8, (index) => _song(index + 1));
      final audio = MestingTogetherPlayback(handler);
      await audio.load(
        songs.first,
        autoplay: false,
        position: const Duration(seconds: 17),
        queue: songs,
      );
      final loads = player.loads;
      final revision = handler.transportRevision;
      await audio.updateQueue([songs.first, ...songs.reversed.take(7)]);
      expect(player.loads, loads);
      expect(player.at, const Duration(seconds: 17));
      expect(handler.transportRevision, revision);
      expect(handler.persistedQueue, hasLength(8));
      final owner = Object();
      final directions = <bool>[];
      handler.bindTogetherAdvance(owner, (forward, automatic) async {
        expect(automatic, false);
        directions.add(forward);
        return true;
      });
      await handler.skipToNext();
      await handler.skipToPrevious();
      expect(directions, [true, false]);
      expect(player.loads, loads);
      handler.unbindTogetherAdvance(owner);
    },
  );

  test(
    'confirmed room editing updates the decoder queue without reloading audio',
    () async {
      final server = _RoomServer();
      final player = DeterministicAudioPlayer();
      final handler = MestingAudioHandler(
        tracks: [],
        player: player,
        prefixWarmer: (_) async {},
      );
      handler.configureTrackPlaybackResolver(
        (track) async =>
            track.copyWith(audioAsset: 'file:///synthetic-room-recording.m4a'),
      );
      final controller = KugouFriendListenController(
        _repository(server.send),
        MestingTogetherPlayback(handler),
        hasPublicRoom: () => false,
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await handler.debugDispose();
      });
      expect(await controller.refreshPlaylist(), isTrue);
      expect(await controller.selectSong(_song(1)), isTrue);
      final loads = player.loads;
      final selected = handler.mediaItem.value?.id;
      expect(
        await controller.editPlaylist(
          _song(2),
          after: _song(4),
          displayedVersion: controller.playlistVersion,
        ),
        isTrue,
      );
      expect(handler.persistedQueue.take(4).map((row) => row.platformSongId), [
        '1',
        '3',
        '4',
        '2',
      ]);
      expect(handler.mediaItem.value?.id, selected);
      expect(player.loads, loads);
    },
  );

  test(
    'empty confirmed room stops audio and accepts a fresh history selection',
    () async {
      final server = _RoomServer();
      final player = DeterministicAudioPlayer();
      final handler = MestingAudioHandler(
        tracks: [],
        player: player,
        prefixWarmer: (_) async {},
      );
      handler.configureTrackPlaybackResolver(
        (track) async =>
            track.copyWith(audioAsset: 'file:///synthetic-room-recording.m4a'),
      );
      final controller = KugouFriendListenController(
        _repository(server.send),
        MestingTogetherPlayback(handler),
        hasPublicRoom: () => false,
      )..room = _room;
      addTearDown(() async {
        controller.dispose();
        await handler.debugDispose();
      });
      expect(await controller.refreshPlaylist(), isTrue);
      expect(await controller.selectSong(_song(1)), isTrue);
      for (final song in List<TogetherSong>.of(server.songs).reversed) {
        expect(
          await controller.editPlaylist(
            song,
            displayedVersion: controller.playlistVersion,
          ),
          isTrue,
          reason: controller.error,
        );
      }
      expect(controller.songs, isEmpty);
      expect(handler.upcomingQueue, isEmpty);
      expect(player.active, isFalse);
      expect(
        await controller.queueHistorySong(_song(9).track),
        isTrue,
        reason: controller.error,
      );
      expect(controller.songs.single.mixId, '9');
      expect(handler.mediaItem.value?.id, _song(9).track.id);
    },
  );
}
