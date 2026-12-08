import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/mesting_audio_handler.dart'
    show TogetherQueueSelection;
import '../../core/audio/playback_providers.dart';
import '../../core/audio/playback_mode.dart';
import '../../core/network/kugou_playback_diagnostics.dart';
import '../../core/persistence/app_preferences.dart';
import '../../core/persistence/playback_persistence_controller.dart';
import '../../shared/models/track.dart';
import '../music_platform/data/kugou_message_center_store.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/data/platform_recommendations.dart';
import '../music_platform/data/platform_song_identity.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/music_platform_providers.dart';
import '../music_platform/platform_recommendation_providers.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_target.dart';
import 'kugou_friend_listen_repository.dart';
import 'kugou_concept_pair_repository.dart';
import 'kugou_friend_room_store.dart';
import 'kugou_room_initial_queue.dart';
import 'kugou_room_playback_policy.dart';
import 'kugou_room_personal_playback.dart';
import 'kugou_room_seek.dart';
import 'together_controller.dart';
import 'together_models.dart';
import 'kugou_voice_room.dart';

final kugouFriendListenControllerProvider =
    Provider<KugouFriendListenController?>((ref) {
      ref.watch(
        platformAccountProvider.select((state) {
          final owner = state.value;
          return (
            owner?.ownerId,
            owner?.token,
            owner?.kugouStandardToken,
            owner?.kugouBiCredential,
          );
        }),
      );
      final owner = ref.read(platformAccountProvider).value;
      if (owner == null || owner.platform != MusicPlatform.kugou) return null;
      final preferences = ref.watch(sharedPreferencesProvider);
      final handler = ref.watch(audioHandlerProvider);
      final controller = KugouFriendListenController(
        KugouConceptPairRepository(
          ref.watch(kugouSocialRepositoryProvider).api,
          owner,
          roomHints: () => ref
              .read(kugouMessageCenterStoreProvider(owner.ownerId))
              .togetherRoomHints(),
          invitationArtworkPreferences: preferences,
          recordingArt: (recordingId) async {
            final receipt = await ref
                .read(musicPlatformApiProvider)
                .get(
                  '/krm/audio',
                  query: {
                    'album_audio_id': recordingId,
                    'fields': 'base,album_info',
                  },
                  expectedSession: owner,
                );
            final data = receipt['data'];
            for (final raw in (data is List ? data : [data]).whereType<Map>()) {
              if (PlatformSongIdentity.albumRecording(raw) == recordingId) {
                final row = Map<String, dynamic>.from(raw);
                return TogetherSong.fromJson({
                  ...noticeMap(row['base']),
                  ...row,
                });
              }
            }
            return null;
          },
          roomMessages: (tag) async {
            final store = ref.read(
              kugouMessageCenterStoreProvider(owner.ownerId),
            );
            await store.restore();
            return store.messages(tag);
          },
        ),
        MestingTogetherPlayback(handler),
        hasPublicRoom: () => ref.read(togetherControllerProvider).active,
        loadRecommendations: (anchor) => ref
            .read(platformRecommendationsProvider)
            .personalFm(PlatformFmStation.heart, first: false, anchor: anchor),
        roomStore: KugouFriendRoomStore(preferences, owner),
        personalPlayback: KugouRoomPersonalPlayback(
          preferences: preferences,
          ownerId: owner.ownerId,
          audio: handler,
          prepareOwner: () => ref
              .read(playbackPersistenceControllerProvider)
              .activateOwner(owner.ownerId),
          savePersonalQueue: () => ref
              .read(playbackPersistenceControllerProvider)
              .savePersonalQueue(owner.ownerId),
        ),
      );
      ref.onDispose(controller.dispose);
      // Defer until the provider has published this account's controller. The
      // normal song route can then observe recovery through the same instance.
      unawaited(Future<void>.microtask(controller.restore));
      return controller;
    });

typedef _RoomRecommendationKey = ({KugouFriendRoom room, String anchor});

/// A batch belongs to an official recording in this room. Song switches can
/// update the service's list version even while the ordered rows stay intact.
class _RoomRecommendationBatch {
  _RoomRecommendationBatch(this.key);

  final _RoomRecommendationKey key;
  final Stopwatch _age = Stopwatch()..start();
  late final Future<List<TogetherSong>> result;
  List<TogetherSong>? ready;
  bool appendAttempted = false;

  bool get reusable =>
      ready == null ||
      _age.elapsed <
          (ready!.isEmpty
              ? const Duration(seconds: 20)
              : const Duration(minutes: 15));
}

/// One account owns one official session. Failed or interrupted responses do
/// not replace a confirmed room, and room commands are serialized with close.
class KugouFriendListenController extends ChangeNotifier
    with WidgetsBindingObserver {
  KugouFriendListenController(
    this.repository,
    this.playback, {
    required this.hasPublicRoom,
    this.roomStore,
    this.personalPlayback,
    this.loadRecommendations,
    this.chatInterval = const Duration(seconds: 1),
  }) {
    voice.addListener(_voiceChanged);
    WidgetsBinding.instance.addObserver(this);
    final audio = playback;
    _commands =
        (audio is MestingTogetherPlayback
                ? audio.handler.togetherUserCommandStream
                : playback.commands)
            .listen(_onCommand);
    if (audio is MestingTogetherPlayback) {
      audio.handler.bindTogetherAdvance(
        this,
        (forward, automatic) async {
          final current = room;
          if (current == null) return false;
          if (!automatic) {
            await next(forward: forward);
            return true;
          }
          final recording = audio.current?.id;
          final intent = _intentRevision;
          final transport = audio.handler.transportRevision;
          bool stillCompleted() =>
              _isCurrent(current) &&
              recording != null &&
              audio.current?.id == recording &&
              intent == _intentRevision &&
              audio.handler.transportRevision == transport &&
              audio.handler.kugouRoomDecoderCompleted;
          if (!stillCompleted()) return true;
          final point = _roomPoint;
          final local = audio.current;
          final song = local == null ? null : TogetherSong.fromTrack(local);
          if (_roomAccess?.previewOnly == true &&
              point != null &&
              song != null &&
              point.matchesSong(song)) {
            // A clipped decoder may finish before the room clock reaches its
            // limit. The deadline leaves the selected recording in place.
            return true;
          }
          if (await _recoverPrematureEnd(audio)) return true;
          if (current.ownerId == repository.owner.userId && stillCompleted()) {
            await next(
              forward: forward,
              automatic: true,
              completionIsCurrent: stillCompleted,
            );
          }
          return true;
        },
        replaceQueue: _handleQueueSelection,
        selectSong: (track, playing, guard) => room == null
            ? null
            : queueHistorySong(
                track,
                playing: playing,
                stillCurrent: guard,
              ).then<void>((_) {}),
        canResume: _canResumeRoomPlayback,
        seek: (position) => room == null ? null : seek(position).then((_) {}),
      );
    }
  }

  final KugouFriendListenRepository repository;
  final TogetherPlayback playback;

  /// Resolve with this room's real service identity before ordinary playback.
  /// A response for a departed room/account cannot supply the next audio URL.
  Future<Track?> resolveRoomTrack(Track track) async {
    final current = room;
    if (current == null || track.source != TrackSource.kugou) return null;
    final result = await repository.resolveRoomTrack(current, track);
    if (!_isCurrent(current)) {
      throw const KugouOfficialException('一起听会话已变化，请重新选择歌曲');
    }
    return result;
  }

  final Future<List<Track>> Function(Track)? loadRecommendations;
  ({String event, String track})? _recoveringShortSource;
  ({String event, String track})? _retriedShortSource;
  ({String event, String track})? _heldShortSource;
  final voice = KugouVoiceRoom();
  void _voiceChanged() {
    if (!_disposed) notifyListeners();
  }

  Future<void> connectVoice() async {
    final current = room;
    if (current == null || peer == null || busy) return;
    await voice.connect(
      configuration: () => repository.voiceConfiguration(current),
      roomId: current.id,
      userId: repository.owner.userId,
      peerId: peer!.id,
      nickname: repository.owner.nickname,
      host: current.ownerId == repository.owner.userId,
      current: () => _isCurrent(current),
    );
  }

  final bool Function() hasPublicRoom;
  final KugouFriendRoomStore? roomStore;
  final KugouRoomPersonalPlayback? personalPlayback;
  Future<void>? _personalRestoration;

  /// A short paced FIFO lets the user type ahead while the service processes
  /// consecutive room messages. Audio controls retain their own transaction.
  final Duration chatInterval;
  Future<void> _chatTail = Future.value();
  DateTime? _lastChatSent;
  int _chatSequence = 0, _roomRevision = 0;
  String chatError = '';
  late final StreamSubscription<String> _commands;
  Timer? _timer, _commandTimer;
  bool? _pendingPlaying;
  bool _pendingPosition = false;
  List<TogetherSong> _songs = const [];
  String _songsVersion = '';
  _RoomRecommendationBatch? _officialPrefetch;
  static const roomPlaybackModes = [
    PlaybackMode.sequential,
    PlaybackMode.single,
    PlaybackMode.random,
  ];
  final _roomRandom = Random();
  final _shuffledPlayed = <String>{};
  final _heardRecordings = <String>{};
  bool _listRepeat = false;
  PlaybackMode roomPlaybackMode = PlaybackMode.sequential;

  List<PlaybackMode> get availableRoomModes =>
      room?.ownerId == repository.owner.userId
      ? [
          PlaybackMode.sequential,
          PlaybackMode.list,
          PlaybackMode.single,
          PlaybackMode.random,
        ]
      : roomPlaybackModes;

  PlaybackMode? _decodeRoomMode(Object? value) =>
      switch (int.tryParse('$value')) {
        1 => _listRepeat ? PlaybackMode.list : PlaybackMode.sequential,
        2 => PlaybackMode.single,
        3 => PlaybackMode.random,
        _ => null,
      };

  static String _recordingKey(TogetherSong song) =>
      song.mixId.isNotEmpty && song.mixId != '0'
      ? song.mixId
      : song.hash.toLowerCase();

  void _rememberRecording(TogetherSong song) {
    final key = _recordingKey(song);
    _shuffledPlayed.add(key);
    _heardRecordings.add(key);
  }

  void _setListRepeat(KugouFriendRoom current, bool value) {
    if (_listRepeat == value) return;
    _listRepeat = value;
    unawaited(
      roomStore?.writeListRepeat(current, value).catchError((Object _) {}),
    );
  }

  static bool _continuesOfficially(PlaybackMode mode) =>
      mode == PlaybackMode.sequential || mode == PlaybackMode.random;

  bool _pendingQueue = false;
  int _pollRevision = 0, _intentRevision = 0;
  KugouRoomSeek? _confirmedSeek;
  KugouRoomPlaybackPoint? _roomPoint;
  KugouRoomTrackAccess? _roomAccess;
  KugouRoomCarriedProgress? _carriedProgress, _attemptedClockReset;
  Timer? _previewTimer;
  bool _previewHeld = false;

  String get roomPlaybackNotice => _roomAccess?.previewOnly != true
      ? ''
      : _previewHeld
      ? '当前房间的试听已暂停，可手动切歌或拖回试听范围'
      : '当前房间仅可试听这首歌';
  bool _disposed = false, _polling = false, _applying = false;
  bool _front = true;
  bool restoring = false;
  bool _restorationComplete = false, _needsRestoredSnapshot = false;
  Future<void>? _restoration;
  bool busy = false;
  String error = '', _listVersion = '';
  KugouContact? pendingInvite;
  bool invitationConfirmed = false;
  KugouFriendRoom? room;
  KugouContact? peer, _lastPeer;
  KugouContact? _latestArrival;
  bool _rosterKnown = false;
  bool peerOffline = false;
  Duration? togetherTime;
  bool _heartbeatAccepted = false;
  int peerPresenceRevision = 0;
  int atmosphere = 1;
  final _messages = <String, KugouNoticeRoomText>{};
  final _unreadChatIds = <String>{};
  bool _chatVisible = false;
  BigInt _chatReadPosition = BigInt.zero;

  int get unreadChatCount => _unreadChatIds.length;

  /// The room owns incoming messages even while its chat sheet is closed.
  /// Opening chat consumes this room's messages. Visible incoming rows are
  /// read immediately, and closing the sheet resumes the unread counter.
  void setChatVisible(bool visible) {
    if (_disposed) return;
    _chatVisible = visible;
    if (visible) _markChatViewed();
    if (visible && _unreadChatIds.isNotEmpty) {
      _unreadChatIds.clear();
      notifyListeners();
    }
    if (visible) unawaited(refreshChat());
  }

  void _markChatViewed() {
    for (final message in _messages.values) {
      final id = BigInt.tryParse(message.id);
      if (id != null && id > _chatReadPosition) _chatReadPosition = id;
    }
    final current = room;
    if (current == null ||
        roomStore == null ||
        _chatReadPosition == BigInt.zero) {
      return;
    }
    unawaited(
      roomStore!.markChatViewed(current, '$_chatReadPosition').catchError((
        Object _,
      ) {
        if (_isCurrent(current)) {
          chatError = '本机聊天已读状态暂时无法保存';
          notifyListeners();
        }
      }),
    );
  }

  bool _readingChat = false;
  int _checks = 0;
  Duration _heartbeatInterval = const Duration(seconds: 20);
  final Stopwatch _heartbeatClock = Stopwatch();

  List<KugouNoticeRoomText> get messages => List.unmodifiable(_messages.values);
  String get pendingRecipient => pendingInvite?.id ?? '';
  List<TogetherSong> get songs => _songs;
  bool get hasJoinedPeer => peer != null || _lastPeer != null;
  KugouContact? get reportPeer => _lastPeer ?? peer;
  KugouContact? get latestArrival => _latestArrival;

  /// Recover only an already valid account membership. Discovery never creates
  /// a room or accepts an old invitation. In particular, a transport failure
  /// leaves the remembered hint available for the next active retry.
  Future<void> restore({bool force = false}) {
    if (_disposed || hasPublicRoom() || room != null) {
      return Future<void>.value();
    }
    final pending = _restoration;
    if (pending != null) return pending;
    if (_restorationComplete && !force) return Future<void>.value();
    final operation = Future<void>.microtask(
      _restore,
    ).whenComplete(() => _restoration = null);
    return _restoration = operation;
  }

  Future<void> _restore() async {
    if (_disposed || room != null || hasPublicRoom()) return;
    restoring = true;
    notifyListeners();
    try {
      final recovered = await repository.recover(roomStore?.read());
      if (_disposed || room != null || hasPublicRoom()) return;
      _restorationComplete = true;
      error = '';
      if (recovered == null) {
        await _rememberRoom(null);
        await _restorePersonalPlayback();
        return;
      }
      // A restarted host must read the remote song and progress too. Publishing
      // the locally restored queue first would overwrite the surviving room.
      _activate(recovered, startPolling: false, restorePlayback: true);
      notifyListeners();
      await refresh();
      if (!_disposed && room?.id == recovered.id) {
        _startPolling(refreshNow: false);
      }
    } on Object catch (failure) {
      if (!_disposed && room == null) {
        error = failure is KugouOfficialException
            ? failure.message
            : '暂时无法恢复一起听，请稍后重试';
      }
    } finally {
      restoring = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _rememberRoom(KugouFriendRoom? value) async {
    try {
      await roomStore?.write(value);
    } on Object {
      // A preference-write failure does not undo a server-accepted membership.
      // Existing message or listening history may still supply a room hint.
    }
  }

  Future<void> _restorePersonalPlayback() async {
    final checkpoint = personalPlayback;
    if (_personalRestoration case final pending?) return pending;
    if (checkpoint == null ||
        !checkpoint.hasCheckpoint ||
        _disposed ||
        room != null) {
      return;
    }
    final revision = _roomRevision;
    final restore = checkpoint
        .restore(
          () =>
              !_disposed &&
              room == null &&
              revision == _roomRevision &&
              !hasPublicRoom(),
        )
        .catchError((Object _) {
          if (!_disposed && room == null) {
            error = '已离开房间，暂时无法恢复个人播放';
            _restorationComplete = false;
          }
        })
        .whenComplete(() {
          _personalRestoration = null;
          if (!_disposed) notifyListeners();
        });
    await (_personalRestoration = restore);
  }

  Future<bool> _operation(
    Future<void> Function() action, {
    bool supersedeSnapshot = false,
  }) async {
    // Production controllers settle cold-start discovery before an explicit
    // create/join, so an in-flight lookup cannot race a second room into being.
    if (roomStore != null &&
        !_restorationComplete &&
        room == null &&
        !hasPublicRoom()) {
      await restore();
      if (_disposed || !_restorationComplete && roomStore?.read() != null) {
        return false;
      }
    } else if (_restoration case final pending?) {
      await pending;
    }
    if (_personalRestoration case final pending?) await pending;
    if (busy || _disposed || _applying && !supersedeSnapshot) return false;
    // A poll started before this explicit operation cannot apply its old state
    // after the operation finishes and busy becomes false again.
    _pollRevision++;
    final priorRoom = room;
    busy = true;
    error = '';
    notifyListeners();
    try {
      await action();
      return !_disposed;
    } on Object catch (failure) {
      if (!_disposed) {
        final cause = failure is KugouFriendPlaylistFailure
            ? failure.failure
            : failure;
        if (failure is KugouFriendPlaylistFailure && room == null) {
          _activate(failure.room);
        }
        error = cause is KugouOfficialException ? cause.message : '酷狗一起听暂时无法连接';
        if (room == null) await _restorePersonalPlayback();
      }
      return false;
    } finally {
      busy = false;
      if (!_disposed) {
        notifyListeners();
        _schedulePublish();
        if (room != null && !identical(room, priorRoom)) {
          unawaited(refresh());
        }
      }
    }
  }

  Future<void> _ensureRoom(Track track) async {
    if (room != null) return;
    if (hasPublicRoom()) {
      throw const KugouOfficialException('请先退出多人房间');
    }
    final now = playback.current;
    final song = TogetherSong.fromTrack(track);
    if (song == null || now?.id != track.id) {
      throw const KugouOfficialException('请先播放要邀请好友一起听的酷狗歌曲');
    }
    final audio = playback;
    final initial = await KugouRoomInitialQueue.prepare(
      currentTrack: track,
      currentSong: song,
      queue: audio is MestingTogetherPlayback
          ? audio.roomSeedQueue
          : audio.queue,
      discover: repository.initialRecommendations,
      current: () =>
          !_disposed && room == null && playback.current?.id == track.id,
    );
    if (_disposed || room != null) return;
    if (playback.current?.id != track.id) {
      throw const KugouOfficialException('歌曲已切换，请在当前歌曲重新邀请');
    }
    await personalPlayback?.capture();
    if (_disposed) return;
    if (playback.current?.id != track.id) {
      throw const KugouOfficialException('歌曲已切换，请在当前歌曲重新邀请');
    }
    final created = await repository.create(
      song,
      playback.position,
      playback.playing,
      preceding: initial.preceding,
      following: initial.following,
    );
    if (_disposed) return;
    _activate(created);
  }

  void _activate(
    KugouFriendRoom value, {
    bool startPolling = true,
    bool restorePlayback = false,
  }) {
    _roomRevision++;
    _resetPlaybackPolicy();
    _officialPrefetch = null;
    if (playback case final MestingTogetherPlayback audio) {
      audio.handler.clearTogetherPrefetch(this);
    }
    chatError = '';
    room = value;
    _restorationComplete = true;
    _needsRestoredSnapshot = restorePlayback;
    _listVersion = value.listVersion;
    _songs = const [];
    _songsVersion = '';
    _shuffledPlayed.clear();
    _heardRecordings.clear();
    _listRepeat =
        value.ownerId == repository.owner.userId &&
        roomStore?.listRepeat(value) == true;
    roomPlaybackMode = _listRepeat
        ? PlaybackMode.list
        : PlaybackMode.sequential;
    _clearInvitation();
    _lastPeer = peer = null;
    _latestArrival = null;
    _rosterKnown = false;
    peerOffline = false;
    togetherTime = null;
    _heartbeatAccepted = false;
    _messages.clear();
    _unreadChatIds.clear();
    _chatVisible = false;
    _chatReadPosition =
        BigInt.tryParse(roomStore?.readChatPosition(value) ?? '') ??
        BigInt.zero;
    atmosphere = 1;
    _pendingPlaying = null;
    _pendingPosition = _pendingQueue = false;
    _confirmedSeek = null;
    _checks = 0;
    _heartbeatInterval = const Duration(seconds: 20);
    _heartbeatClock
      ..reset()
      ..start();
    unawaited(_rememberRoom(value));
    if (playback case final MestingTogetherPlayback audio) {
      unawaited(audio.handler.syncKugouRoomPlaybackOrder());
    }
    if (startPolling) _startPolling();
  }

  Future<bool> invite(Track track, KugouContact user) => _operation(() async {
    await _ensureRoom(track);
    final current = room;
    if (current == null || _disposed) return;
    if (current.ownerId != repository.owner.userId || peer != null) {
      throw const KugouOfficialException('当前双人会话已有听友');
    }
    if (pendingRecipient == user.id && invitationConfirmed) return;
    bool confirmed;
    try {
      confirmed = await repository.invite(current, user.id);
    } on KugouOfficialException catch (failure) {
      if (failure.serviceCode != 30002) rethrow;
      // The receiving client can receive this invite despite an ambiguous
      // write receipt. Keep the pending room and let membership confirm it.
      confirmed = false;
    }
    if (_isCurrent(current)) {
      pendingInvite = user;
      invitationConfirmed = confirmed;
    }
  });

  Future<bool> join(KugouFriendInvitation invitation) => _operation(() async {
    if (hasPublicRoom()) {
      throw const KugouOfficialException('请先退出当前一起听会话');
    }
    // Validate the destination before changing any existing membership. An
    // explicit Join also authorizes switching away from our old pair room,
    // including an empty room created by an earlier outgoing invitation.
    final current = room;
    var host = invitation.inviter.id;
    if (current != null) {
      final invitedHost = await repository.invitationHost(invitation);
      if (_disposed) return;
      if (invitedHost == null) {
        throw const KugouOfficialException('该邀请已失效或无法加入');
      }
      host = invitedHost;
      final confirmed = await repository.verifyMembership(current);
      if (!_isCurrent(current)) return;
      if (confirmed != null &&
          confirmed.id == invitation.roomId &&
          confirmed.eventId == invitation.eventId &&
          confirmed.ownerId == host) {
        // Reopening an invitation for the room we already belong to must not
        // close that room or send a duplicate enter request.
        _activate(confirmed, restorePlayback: true);
        return;
      }
      if (confirmed != null) {
        // A rejected or lost leave receipt preserves the old room and hint.
        // Only a confirmed leave is followed by an enter into the new room.
        await repository.leave(confirmed);
        if (!_isCurrent(current)) return;
      }
      _clearRoom();
      await _rememberRoom(null);
    } else {
      await personalPlayback?.capture();
    }
    if (_disposed) return;
    try {
      final joined = await repository.join(invitation);
      if (!_disposed) _activate(joined, restorePlayback: true);
    } on Object catch (failure, stack) {
      if (_disposed) return;
      // An enter may have reached the server before its response was lost.
      // Read membership once; never replay an uncertain enter or resurrect
      // the old room after its leave was already accepted.
      final target = KugouFriendRoom(
        id: invitation.roomId,
        eventId: invitation.eventId,
        ownerId: host,
        listVersion: '',
      );
      KugouFriendRoom? recovered;
      try {
        recovered = await repository.verifyMembership(target);
      } on Object {
        // Keep the original enter error and leave local membership empty.
      }
      if (!_disposed &&
          recovered != null &&
          recovered.eventId == invitation.eventId &&
          recovered.ownerId == host) {
        _activate(recovered, restorePlayback: true);
        return;
      }
      Error.throwWithStackTrace(failure, stack);
    }
  });

  Future<({String peerId, String roomId})?> leave() async {
    final current = room;
    if (current == null) return null;
    final other = _lastPeer ?? peer;
    final success = await _operation(() async {
      await repository.leave(current);
      if (_disposed) return;
      _clearRoom();
      await _rememberRoom(null);
      await _restorePersonalPlayback();
    });
    if (!success) return null;
    // Successfully cancelling an unanswered invitation has no pair report.
    // Keep that distinct from an unconfirmed leave, which must retain state.
    return (peerId: other?.id ?? '', roomId: '${current.id}');
  }

  Future<bool> changeAtmosphere(int value) => _operation(() async {
    final current = room;
    if (current == null || value == atmosphere || value < 1 || value > 4) {
      return;
    }
    await repository.dress(current, value);
    if (room == current && !_disposed) atmosphere = value;
  });

  Future<Uri?> share(Track track) async {
    Uri? url;
    final ok = await _operation(() async {
      await _ensureRoom(track);
      final current = room;
      if (current != null && !_disposed) url = await repository.share(current);
    });
    return ok ? url : null;
  }

  Future<void> refreshChat() async {
    final current = room;
    if (current == null || _readingChat || !_front || _disposed) return;
    _readingChat = true;
    try {
      final rows = await repository.chat(current);
      if (!_isCurrent(current) || !_front) return;
      var changed = false;
      for (final row in rows) {
        if (_messages.containsKey(row.id)) continue;
        final roomRow = row is KugouFriendChatMessage ? row : null;
        final nickname = roomRow?.nickname ?? '';
        _messages[row.id] = KugouNoticeRoomText(
          row.id,
          row.sender,
          nickname.isNotEmpty
              ? nickname
              : row.sender == repository.owner.userId
              ? repository.owner.nickname
              : peer?.displayName ?? '一起听好友',
          row.text,
          image: row.image,
          avatar: roomRow?.avatar ?? '',
          system: roomRow?.system ?? false,
        );
        if (!_chatVisible &&
            row.sender != repository.owner.userId &&
            !(roomRow?.system ?? false) &&
            (BigInt.tryParse(row.id) ?? BigInt.zero) > _chatReadPosition) {
          _unreadChatIds.add(row.id);
        }
        changed = true;
      }
      if (_chatVisible && changed) _markChatViewed();
      if (changed) notifyListeners();
    } on Object catch (failure) {
      if (_isCurrent(current)) {
        error = failure is KugouOfficialException
            ? failure.message
            : '暂时无法读取一起听聊天';
        notifyListeners();
      }
    } finally {
      _readingChat = false;
    }
  }

  Future<bool> send(String text) {
    final current = room;
    final message = text.trim();
    if (_disposed || current == null || peer == null || message.isEmpty) {
      return Future.value(false);
    }
    final revision = _roomRevision;
    final id = 'pending:${++_chatSequence}';
    _messages[id] = KugouNoticeRoomText(
      id,
      repository.owner.userId,
      repository.owner.nickname,
      message,
      state: KugouRoomTextState.sending,
    );
    notifyListeners();
    // Native room sends are queued work instructions. A busy playback write
    // must not drop a new message, and each queued item owns a distinct receipt.
    final result = _chatTail.then(
      (_) => _sendChat(current.id, revision, id, message),
    );
    _chatTail = result.then((_) {});
    return result;
  }

  Future<bool> _sendChat(
    int roomId,
    int revision,
    String localId,
    String text,
  ) async {
    bool currentRoom() =>
        !_disposed && room?.id == roomId && _roomRevision == revision;
    if (!currentRoom()) return false;
    try {
      final last = _lastChatSent;
      if (last != null) {
        final remaining = chatInterval - DateTime.now().difference(last);
        if (remaining > Duration.zero) await Future<void>.delayed(remaining);
      }
      if (!currentRoom()) return false;
      var current = room!;
      // The official controller picks up the event identifier from get_status.
      // Resolve it before this write so a room reopened under the same ID
      // cannot send chat with its previous event identifier.
      final status = await repository.status(current);
      if (!currentRoom()) return false;
      if (status.open == false) {
        _closedRemotely();
        throw const KugouOfficialException('一起听已结束');
      }
      current = _acceptRoomEvent(current, status.eventId);
      final received = await repository.send(current, text);
      // Space consecutive requests after completion, including a slow first
      // upload. Measuring from its start can collapse the actual quiet gap.
      _lastChatSent = DateTime.now();
      if (!currentRoom()) return false;
      // Keep the queued order if a live echo already arrived before the HTTP
      // receipt. Never display a second copy for that same service message ID.
      final entries = _messages.entries.toList();
      _messages.clear();
      for (final entry in entries) {
        if (entry.key == localId) {
          _messages[received.id] = received;
        } else if (entry.value.id != received.id) {
          _messages[entry.key] = entry.value;
        }
      }
      chatError = '';
      notifyListeners();
      return true;
    } on Object catch (failure) {
      if (currentRoom()) {
        _lastChatSent = DateTime.now();
        chatError = failure is KugouOfficialException
            ? failure.message
            : '这条消息暂未确认发送，请核对后重试';
        _messages[localId] = KugouNoticeRoomText(
          localId,
          repository.owner.userId,
          repository.owner.nickname,
          text,
          state: KugouRoomTextState.failed,
        );
        notifyListeners();
      }
      // A lost reply does not authorize an automatic second write.
      return false;
    }
  }

  void _startPolling({bool refreshNow = true}) {
    _timer?.cancel();
    if (room == null || _disposed) return;
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      unawaited(refresh());
      unawaited(refreshChat());
    });
    if (refreshNow) {
      unawaited(refresh());
      unawaited(refreshChat());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _front = state == AppLifecycleState.resumed;
    if (!_front) unawaited(voice.speak(false));
    if (_front && room == null && roomStore != null) {
      unawaited(restore(force: true));
    }
    // The official session keeps its heartbeat while playback continues in
    // the background. Paused background sessions can wait for foreground.
    _startPolling();
  }

  Future<void> refresh() async {
    final roomAtStart = room;
    if (roomAtStart == null ||
        busy ||
        _polling ||
        (!_front && !playback.playing) ||
        _disposed) {
      return;
    }
    var current = roomAtStart;
    final revision = _pollRevision;
    bool canApply() =>
        _isCurrent(current) && !busy && revision == _pollRevision;
    _polling = true;
    try {
      // Check lifecycle more sparsely than members/player state so idle
      // sessions don't fetch the same full room details on every tick.
      if (_checks++ % 3 == 0) {
        final status = await repository.status(current);
        if (!canApply()) return;
        if (status.open == false) {
          _closedRemotely();
          return;
        }
        current = _acceptRoomEvent(current, status.eventId);
        if (status.heartbeatSeconds case final seconds? when seconds > 0) {
          _heartbeatInterval = Duration(seconds: seconds);
        }
      }
      final members = await repository.members(current);
      if (!canApply()) return;
      final others = members.where(
        (user) => user.id != repository.owner.userId,
      );
      // Member.b() in the Android client tests status == 1 for an entered
      // participant. The same userlist also contains pending invitations.
      final other = others.where((user) => user.roomStatus == 1).firstOrNull;
      final waiting = others.where((user) => user.roomStatus != 1).firstOrNull;
      final changed = peer?.id != other?.id;
      if (changed && other != null) _heartbeatAccepted = false;
      // A known roster transition records a real arrival. The first roster
      // after cold recovery can contain someone who was already in the room.
      if (changed &&
          other != null &&
          (_rosterKnown || !_needsRestoredSnapshot)) {
        _latestArrival = other;
      }
      _rosterKnown = true;
      // Only a successful server roster read changes presence. A transport
      // failure above cannot turn the last confirmed participant offline.
      // A generic online=0 also occurs for entered, active accounts. Match
      // the native membership state instead of treating that flag as offline.
      final offline = other == null && (peer != null || _lastPeer != null);
      final presenceChanged = peerOffline != offline;
      if (presenceChanged && offline) peerPresenceRevision++;
      peerOffline = offline;
      peer = other;
      final waitingChanged =
          other == null &&
          waiting != null &&
          (pendingInvite?.id != waiting.id ||
              pendingInvite?.avatar != waiting.avatar);
      if (waitingChanged) pendingInvite = waiting;
      // A server-side pending member also confirms that the recipient was
      // registered for this invitation, even when the write receipt was vague.
      final invitationRegistered =
          other == null &&
          waiting?.roomStatus == 0 &&
          pendingInvite?.id == waiting?.id &&
          !invitationConfirmed;
      if (invitationRegistered) invitationConfirmed = true;
      if (other == null) unawaited(voice.disconnect());
      if (other != null) {
        _lastPeer = other;
        _clearInvitation();
      }
      if (changed ||
          presenceChanged ||
          waitingChanged ||
          invitationRegistered) {
        notifyListeners();
      }
      if (!_heartbeatAccepted ||
          _heartbeatClock.elapsed >= _heartbeatInterval) {
        final heartbeat = await repository.heartbeat(current);
        if (!canApply()) return;
        _heartbeatClock.reset();
        _heartbeatAccepted = true;
        if (heartbeat.togetherTime != null &&
            togetherTime != heartbeat.togetherTime) {
          togetherTime = heartbeat.togetherTime;
          notifyListeners();
        }
        final dress = heartbeat.dressId;
        if (dress != null && dress >= 1 && dress <= 4 && atmosphere != dress) {
          atmosphere = dress;
          notifyListeners();
        }
      }
      // Both participants can manually change the shared song. The owner must
      // also consume those changes after its own explicit intents are drained.
      if (_needsRestoredSnapshot ||
          !_pendingPosition && !_pendingQueue && _pendingPlaying == null) {
        final data = await repository.snapshot(current);
        if (canApply()) {
          await _applySnapshot(current, data, pollRevision: revision);
          if (canApply()) _scheduleCarriedClockReset(current);
          if (canApply() && _needsRestoredSnapshot) {
            _needsRestoredSnapshot = false;
            _pendingPlaying = null;
            _pendingPosition = false;
          }
          if (canApply()) _scheduleConceptTailAppend(current);
        }
      }
      if (canApply() && error.isNotEmpty && _heldShortSource == null) {
        error = '';
        notifyListeners();
      }
    } on Object catch (failure) {
      if (canApply()) {
        if (failure is KugouOfficialException &&
            const {20004, 39007}.contains(failure.serviceCode)) {
          _closedRemotely();
        } else {
          final message = failure is KugouOfficialException
              ? failure.message
              : '一起听连接暂时中断';
          if (error != message) {
            error = message;
            notifyListeners();
          }
        }
      }
    } finally {
      _polling = false;
    }
  }

  void _closedRemotely() {
    _clearRoom();
    unawaited(_rememberRoom(null));
    error = '一起听已结束';
    notifyListeners();
    unawaited(_restorePersonalPlayback());
  }

  /// Tear down only local ownership after the service has confirmed the leave
  /// or a read has established that the old membership no longer exists.
  void _clearRoom() {
    _roomRevision++;
    chatError = '';
    _lastChatSent = null;
    _timer?.cancel();
    _commandTimer?.cancel();
    _heartbeatClock.stop();
    _pollRevision++;
    _intentRevision++;
    final leaving = room;
    if (leaving != null) _setListRepeat(leaving, false);
    room = null;
    _resetPlaybackPolicy();
    _officialPrefetch = null;
    if (playback case final MestingTogetherPlayback audio) {
      audio.handler.clearTogetherPrefetch(this);
      unawaited(audio.handler.syncKugouRoomPlaybackOrder());
    }
    _songs = const [];
    _songsVersion = '';
    _shuffledPlayed.clear();
    _heardRecordings.clear();
    roomPlaybackMode = PlaybackMode.sequential;
    _listVersion = '';
    _pendingPlaying = null;
    _pendingPosition = _pendingQueue = false;
    _confirmedSeek = null;
    _needsRestoredSnapshot = false;
    unawaited(voice.disconnect());
    peer = _lastPeer = null;
    _latestArrival = null;
    _rosterKnown = false;
    peerOffline = false;
    togetherTime = null;
    _heartbeatAccepted = false;
    _clearInvitation();
    _messages.clear();
    _unreadChatIds.clear();
    _chatVisible = false;
    _chatReadPosition = BigInt.zero;
  }

  void _clearInvitation() {
    pendingInvite = null;
    invitationConfirmed = false;
  }

  bool _isCurrent(KugouFriendRoom current) => !_disposed && room == current;

  KugouFriendRoom _acceptRoomEvent(KugouFriendRoom current, String? eventId) {
    if (eventId == null || eventId == current.eventId) return current;
    final updated = KugouFriendRoom(
      id: current.id,
      eventId: eventId,
      ownerId: current.ownerId,
      listVersion: _listVersion,
    );
    room = updated;
    _resetPlaybackPolicy();
    _unreadChatIds.clear();
    _chatReadPosition =
        BigInt.tryParse(roomStore?.readChatPosition(updated) ?? '') ??
        BigInt.zero;
    unawaited(_rememberRoom(updated));
    return updated;
  }

  void _resetPlaybackPolicy() {
    _previewTimer?.cancel();
    _previewTimer = null;
    _previewHeld = false;
    _roomPoint = null;
    _roomAccess = null;
    _carriedProgress = _attemptedClockReset = null;
  }

  KugouRoomTrackAccess? _accessFor(KugouRoomPlaybackPoint point) =>
      point.access ??
      (_roomPoint?.sameRecording(point) == true ? _roomAccess : null);

  Duration _observeRoomPlayback(
    KugouFriendRoom current,
    KugouRoomPlaybackPoint point,
    DateTime receivedAt, {
    required bool continuous,
  }) {
    final previous = _roomPoint;
    final notice = roomPlaybackNotice;
    final sameRecording = previous?.sameRecording(point) == true;
    if (!sameRecording) {
      _previewHeld = false;
      _carriedProgress = _attemptedClockReset = null;
      final track = playback.current;
      final song = track == null ? null : TogetherSong.fromTrack(track);
      if (continuous &&
          previous != null &&
          song != null &&
          previous.matchesSong(song)) {
        // An explicit preview cutoff, rather than the decoder length, explains
        // the observed 124s -> 65s carry across a 60s room entitlement.
        final end = _roomAccess?.previewOnly == true
            ? _roomAccess?.end
            : song.duration;
        if (end != null) {
          _carriedProgress = KugouRoomCarriedProgress.detect(
            previous: previous,
            incoming: point,
            previousEnd: end,
          );
        }
      }
    }
    _roomAccess = _accessFor(point);
    _roomPoint = point;
    final corrected = _carriedProgress?.correctedPosition(point);
    if (corrected == null) _carriedProgress = _attemptedClockReset = null;
    final position = corrected ?? point.position;
    final access = _roomAccess;
    final end = access?.end;
    if (access?.previewOnly != true ||
        end != null && position + _previewResumeMargin < end) {
      _previewHeld = false;
    }
    _schedulePreviewDeadline(current, point, position, receivedAt);
    if (notice != roomPlaybackNotice) notifyListeners();
    return position;
  }

  // The host needs time to verify the song and round-trip the shared pause.
  // A guest uses the end itself as a local cap while awaiting that pause.
  static const _previewPauseLead = Duration(seconds: 4);
  static const _previewResumeMargin = Duration(seconds: 6);

  bool _canResumeRoomPlayback() {
    if (room == null || _roomAccess?.previewOnly != true) return true;
    final end = _roomAccess?.end;
    if (end == null) return false;
    return _previewHeld
        ? playback.position + _previewResumeMargin < end
        : playback.position < end;
  }

  void _schedulePreviewDeadline(
    KugouFriendRoom current,
    KugouRoomPlaybackPoint point,
    Duration position,
    DateTime receivedAt,
  ) {
    _previewTimer?.cancel();
    _previewTimer = null;
    if (!point.playing || _roomAccess?.previewOnly != true) return;
    final host = current.ownerId == repository.owner.userId;
    if (!host && _previewHeld) return;
    final end = _roomAccess?.end ?? position;
    final lead = host ? _previewPauseLead : Duration.zero;
    final elapsed = DateTime.now().difference(receivedAt);
    final delay = end - position - lead - elapsed;
    _previewTimer = Timer(delay.isNegative ? Duration.zero : delay, () {
      _previewTimer = null;
      unawaited(_pausePreviewAtLimit(current, point));
    });
  }

  Future<void> _pausePreviewAtLimit(
    KugouFriendRoom current,
    KugouRoomPlaybackPoint scheduled,
  ) async {
    final intent = _intentRevision;
    bool valid() =>
        _isCurrent(current) &&
        intent == _intentRevision &&
        identical(_roomPoint, scheduled) &&
        _roomAccess?.previewOnly == true;
    if (!valid()) return;
    if (busy || _applying) {
      _previewTimer = Timer(const Duration(milliseconds: 150), () {
        _previewTimer = null;
        if (valid()) unawaited(_pausePreviewAtLimit(current, scheduled));
      });
      return;
    }
    if (current.ownerId != repository.owner.userId) {
      await _holdPreviewLocally(valid);
      return;
    }
    await _operation(() async {
      final currentSnapshot = await repository.snapshot(current);
      if (!valid()) return;
      final point = KugouRoomPlaybackPoint.read(currentSnapshot);
      if (point == null) return;
      final access = _accessFor(point);
      final end = access?.end;
      if (!point.sameRecording(scheduled) ||
          !point.playing ||
          access?.previewOnly != true ||
          end != null &&
              (point.position + _previewPauseLead + const Duration(seconds: 1) <
                  end)) {
        // A recent seek, a permission refresh, or a new selection supersedes
        // this timer. Apply only the newly confirmed room state.
        await _applySnapshot(current, currentSnapshot);
        return;
      }
      try {
        await repository.setPlaying(current, false);
      } finally {
        if (valid()) await _holdPreviewLocally(valid);
      }
      if (!valid()) return;
      final confirmed = await repository.snapshot(current);
      if (valid()) await _applySnapshot(current, confirmed);
    });
  }

  Future<void> _holdPreviewLocally(bool Function() valid) async {
    if (!valid()) return;
    if (!_previewHeld) {
      _previewHeld = true;
      notifyListeners();
    }
    final audio = playback;
    _applying = true;
    try {
      await (audio is MestingTogetherPlayback ? audio.guarded(valid) : audio)
          .setPlaying(false);
    } finally {
      _applying = false;
      _schedulePublish();
    }
  }

  void _scheduleCarriedClockReset(KugouFriendRoom current) {
    final carry = _carriedProgress;
    if (carry == null ||
        identical(carry, _attemptedClockReset) ||
        current.ownerId != repository.owner.userId) {
      return;
    }
    unawaited(
      _operation(() async {
        final intent = _intentRevision;
        bool valid() =>
            _isCurrent(current) &&
            intent == _intentRevision &&
            identical(carry, _carriedProgress);
        if (!valid()) return;
        _attemptedClockReset = carry;
        final latest = await repository.snapshot(current);
        if (!valid()) return;
        final point = KugouRoomPlaybackPoint.read(latest);
        final position = point == null ? null : carry.correctedPosition(point);
        if (position == null) {
          await _applySnapshot(current, latest);
          return;
        }
        await repository.setPosition(current, position);
        if (!valid()) return;
        final confirmed = await repository.snapshot(current);
        if (valid()) await _applySnapshot(current, confirmed);
      }),
    );
  }

  Future<void> _applySnapshot(
    KugouFriendRoom current,
    Map<String, dynamic> data, {
    int? pollRevision,
    bool queueAlreadyChanged = false,
    bool restartRecording = false,
  }) async {
    bool canApply() =>
        _isCurrent(current) &&
        (pollRevision == null || pollRevision == _pollRevision && !busy);
    final receivedAt = DateTime.now();
    final point = KugouRoomPlaybackPoint.read(data);
    final previousSongs = _songs;
    final fetchedQueueChange = await _readPlaylist(
      current,
      data,
      canCommit: canApply,
    );
    if (!canApply()) return;
    final previousMode = roomPlaybackMode;
    roomPlaybackMode = _decodeRoomMode(data['play_mode']) ?? roomPlaybackMode;
    if (roomPlaybackMode == PlaybackMode.single ||
        roomPlaybackMode == PlaybackMode.random) {
      _setListRepeat(current, false);
    }
    final queueChanged =
        queueAlreadyChanged ||
        fetchedQueueChange ||
        previousMode != roomPlaybackMode;
    final audio = playback;
    final target = audio is MestingTogetherPlayback
        ? audio.guarded(canApply)
        : audio;
    // An acknowledged empty shared list has no valid current recording.
    // Stop the local decoder before validating ordinary progress fields.
    if (_songs.isEmpty) {
      _resetPlaybackPolicy();
      _officialPrefetch = null;
      if (audio is MestingTogetherPlayback) {
        audio.handler.clearTogetherPrefetch(this);
      }
      _applying = true;
      try {
        await target.setPlaying(false);
        if (canApply() && target is MestingTogetherPlayback) {
          await target.updateQueue(const []);
        }
      } finally {
        _applying = false;
      }
      return;
    }
    if (point == null) {
      throw const KugouOfficialException('酷狗暂未返回有效的房间播放状态');
    }
    final hash = point.hash;
    final mix = point.mixId;
    final wrapped =
        !_needsRestoredSnapshot &&
        !queueAlreadyChanged &&
        _wrappedOrderedTail(data) != null &&
        (!fetchedQueueChange ||
            previousSongs.length == _songs.length &&
                previousSongs.indexed.every(
                  (row) => _songs[row.$1].matches(row.$2.hash, row.$2.mixId),
                ));
    if (pollRevision != null &&
        !queueChanged &&
        wrapped &&
        roomPlaybackMode == PlaybackMode.sequential &&
        (current.ownerId == repository.owner.userId ||
            point.position.inSeconds < 3)) {
      // Ordered playback and list repeat share wire mode 1. Give the host
      // time to append its prepared recommendations before following a
      // bare clock wrap. A follower can then accept a sustained head.
      return;
    }
    final restart = restartRecording || wrapped;
    final positionFromClock = _observeRoomPlayback(
      current,
      point,
      receivedAt,
      continuous: pollRevision != null && !_needsRestoredSnapshot && !restart,
    );
    final access = _roomAccess;
    final end = access?.end;
    var position = restart ? Duration.zero : positionFromClock;
    if (access?.previewOnly == true) {
      if (position < access!.start) position = access.start;
      if (end != null && position > end) position = end;
    }
    var remote = TogetherPlayerSnapshot(
      hash: hash,
      mixId: mix,
      playing:
          point.playing &&
          (access?.previewOnly != true ||
              end != null && position < end && !_previewHeld),
      position: position,
      receivedAt: receivedAt,
    );
    final confirmedSeek = _confirmedSeek;
    if (!restart &&
        access?.previewOnly != true &&
        confirmedSeek != null &&
        confirmedSeek.protects(current, remote)) {
      position = confirmedSeek.position;
      remote = TogetherPlayerSnapshot(
        hash: hash,
        mixId: mix,
        playing: remote.playing,
        position: position,
        receivedAt: remote.receivedAt,
      );
    } else {
      _confirmedSeek = null;
    }
    var action = restart
        ? TogetherFollowAction.load
        : togetherFollowAction(
            remote: remote,
            local: playback.current == null
                ? null
                : TogetherSong.fromTrack(playback.current!),
            playing: playback.playing,
            position: playback.position,
            now: DateTime.now(),
            detached: false,
          );
    final ordered = _queueFrom(hash, mix);
    final activeSong = ordered.firstOrNull;
    final incoming = activeSong?.track.id;
    // A selected media item can exist while no decoder is bound to it.
    if (activeSong != null &&
        remote.playing &&
        audio is MestingTogetherPlayback &&
        !audio.hasBoundSong(activeSong) &&
        !audio.handler.kugouRoomDecoderCompleted) {
      action = TogetherFollowAction.load;
    }
    final retried = _retriedShortSource;
    if (retried != null &&
        (retried.event != current.eventId ||
            (incoming != retried.track &&
                playback.current?.id != retried.track))) {
      _retriedShortSource = null;
    }
    final held = _heldShortSource;
    if (held?.event == current.eventId &&
        held?.track == ordered.firstOrNull?.track.id &&
        held?.track == playback.current?.id) {
      return;
    }
    _heldShortSource = null;
    if (kugouPlaybackDiagnosticsEnabled &&
        action != TogetherFollowAction.none) {
      traceKugouPlayback(
        'room follow action=${action.name} track=${incoming?.hashCode} '
        'localTrack=${playback.current?.id.hashCode} targetMs=${position.inMilliseconds} '
        'localMs=${playback.position.inMilliseconds} '
        'catalogMs=${ordered.firstOrNull?.duration.inMilliseconds} '
        'mode=${roomPlaybackMode.name} state=${remote.playing}',
      );
    }
    if (action == TogetherFollowAction.none) {
      if (activeSong != null && playback.playing) {
        _rememberRecording(activeSong);
      }
      if (queueChanged && target is MestingTogetherPlayback) {
        await target.updateQueue(ordered);
      }
      if (canApply()) _prepareRoomPlayback(current, activeSong);
      return;
    }
    _applying = true;
    try {
      switch (action) {
        case TogetherFollowAction.none:
          return;
        case TogetherFollowAction.load:
          final song = ordered.firstOrNull;
          if (song == null || !song.matches(hash, mix)) {
            throw const KugouOfficialException('酷狗当前歌曲尚未出现在房间歌单中');
          }
          await target.load(
            song,
            autoplay: remote.playing,
            position: position,
            queue: ordered,
          );
        case TogetherFollowAction.pause:
          await target.setPlaying(false);
          // A restarted host may have the same song at a different local
          // position. Apply the server's paused position before publishing
          // any subsequent local controls.
          if (canApply() &&
              (_needsRestoredSnapshot ||
                  (playback.position - position).abs() >
                      const Duration(seconds: 2))) {
            await target.seek(position);
          }
        case TogetherFollowAction.resume:
          await target.seek(position);
          if (canApply()) await target.setPlaying(true);
        case TogetherFollowAction.seek:
          await target.seek(position);
      }
      if (canApply()) {
        if (activeSong != null && playback.playing) {
          _rememberRecording(activeSong);
        }
        if (queueChanged &&
            action != TogetherFollowAction.load &&
            target is MestingTogetherPlayback) {
          await target.updateQueue(ordered);
        }
        if (canApply()) _prepareRoomPlayback(current, activeSong);
      }
    } finally {
      _applying = false;
      _schedulePublish();
    }
  }

  /// Keep the complete playlist outside player snapshots, whose songs_info is
  /// only a playback-rights window. Commit pagination atomically by version.
  Future<bool> _readPlaylist(
    KugouFriendRoom current,
    Map<String, dynamic> snapshot, {
    bool Function()? canCommit,
  }) async {
    if (!_isCurrent(current) || canCommit?.call() == false) return false;
    final version = noticeText(snapshot['list_version']);
    if (version.isEmpty) {
      throw const KugouOfficialException('酷狗尚未返回房间歌单版本');
    }
    if (_songsVersion == version && _songs.isNotEmpty) {
      _listVersion = version;
      return false;
    }
    final list = await repository.playlist(current);
    if (!_isCurrent(current) || canCommit?.call() == false) return false;
    if (list.version != version) {
      throw const KugouOfficialException('酷狗房间歌单正在更新，请稍后刷新');
    }
    _songs = list.songs;
    _songsVersion = _listVersion = list.version;
    unawaited(
      _rememberRoom(
        KugouFriendRoom(
          id: current.id,
          eventId: current.eventId,
          ownerId: current.ownerId,
          listVersion: _listVersion,
        ),
      ),
    );
    return true;
  }

  List<TogetherSong> _queueFrom(String hash, String mix) {
    final index = _songs.indexWhere((song) => song.matches(hash, mix));
    if (index < 0) return const [];
    return [
      ..._songs.skip(index),
      if (roomPlaybackMode == PlaybackMode.list) ..._songs.take(index),
    ];
  }

  static const _wrapWindow = Duration(seconds: 12);
  static const _tailEndTolerance = Duration(seconds: 6);

  bool _isPlayingAtRoomHead(Map<String, dynamic> snapshot, TogetherSong head) {
    final progress = int.tryParse(
      '${noticeMap(snapshot['progress_info'])['progress']}',
    );
    return int.tryParse('${snapshot['pause']}') == 1 &&
        progress != null &&
        progress >= 0 &&
        progress <= _wrapWindow.inSeconds &&
        _snapshotHasSong(snapshot, head);
  }

  /// Both ordered modes can report the head while the local decoder still
  /// holds the tail. Confirm the same list version and a real tail boundary.
  TogetherSong? _wrappedOrderedTail(Map<String, dynamic> snapshot) {
    final mode = _decodeRoomMode(snapshot['play_mode']);
    if (_songs.isEmpty ||
        noticeText(snapshot['list_version']) != _songsVersion ||
        (mode != PlaybackMode.sequential && mode != PlaybackMode.list) ||
        !_isPlayingAtRoomHead(snapshot, _songs.first)) {
      return null;
    }
    final track = playback.current;
    final tail = _songs.last;
    final local = track == null ? null : TogetherSong.fromTrack(track);
    if (local == null ||
        track!.isPreview ||
        !tail.matches(local.hash, local.mixId)) {
      return null;
    }
    final audio = playback;
    final decoded = audio is MestingTogetherPlayback
        ? audio.handler.currentDecodedDuration
        : null;
    final length = tail.duration > Duration.zero ? tail.duration : decoded;
    if (length == null ||
        length <= _wrapWindow ||
        playback.position + _tailEndTolerance < length) {
      return null;
    }
    return tail;
  }

  Future<bool> next({
    bool forward = true,
    bool automatic = false,
    bool Function()? completionIsCurrent,
  }) => _operation(() async {
    final current = room;
    if (current == null ||
        _needsRestoredSnapshot ||
        automatic && current.ownerId != repository.owner.userId) {
      return;
    }
    bool valid() => _isCurrent(current) && completionIsCurrent?.call() != false;
    if (!valid()) return;
    final previousVersion = _songsVersion;
    final data = await repository.snapshot(current);
    if (!valid()) return;
    await _readPlaylist(current, data, canCommit: valid);
    if (!valid()) return;
    final progress = noticeMap(data['progress_info']);
    final hash = NoticeTarget.audioHash(progress['cur_song']);
    final mix = NoticeTarget.identifier(progress['album_audio_id']);
    final wrappedTail = automatic && previousVersion == _songsVersion
        ? _wrappedOrderedTail(data)
        : null;
    final index = wrappedTail != null
        ? _songs.length - 1
        : _songs.indexWhere((song) => song.matches(hash, mix));
    if (index < 0 || _songs.isEmpty) {
      throw const KugouOfficialException('酷狗当前歌曲尚未出现在房间歌单中');
    }
    roomPlaybackMode = _decodeRoomMode(data['play_mode']) ?? roomPlaybackMode;
    if (!automatic) {
      _heldShortSource = null;
      _retriedShortSource = null;
    }
    final active = _songs[index];
    final activePoint = KugouRoomPlaybackPoint.read(data);
    if (automatic &&
        activePoint != null &&
        _accessFor(activePoint)?.previewOnly == true) {
      await _applySnapshot(current, data);
      return;
    }
    // An old decoder callback must not advance a song the other listener
    // selected while this client was waiting for the shared snapshot.
    if (automatic &&
        !(TogetherSong.fromTrack(
              playback.current ?? active.track,
            )?.matches(active.hash, active.mixId) ??
            false)) {
      return;
    }
    _rememberRecording(active);
    // Shuffle draws from the room's unheard recordings. At exhaustion it
    // follows the same official refill as an ordered queue.
    if (roomPlaybackMode == PlaybackMode.random && forward) {
      final remaining = _songs
          .where((song) => !_shuffledPlayed.contains(_recordingKey(song)))
          .toList(growable: false);
      if (remaining.isEmpty) {
        await _continueOfficialQueue(
          current,
          active,
          automatic: automatic,
          currentCompletion: completionIsCurrent,
        );
      } else {
        final selected = remaining[_roomRandom.nextInt(remaining.length)];
        await _selectSong(
          current,
          selected.track,
          data,
          automatic: automatic,
          playingOverride: true,
        );
      }
      return;
    }
    final repeatCurrent = roomPlaybackMode == PlaybackMode.single && automatic;
    final nextIndex = repeatCurrent ? index : index + (forward ? 1 : -1);
    if (roomPlaybackMode == PlaybackMode.sequential) {
      if (nextIndex < 0) return;
      if (nextIndex == _songs.length) {
        await _continueOfficialQueue(
          current,
          active,
          automatic: automatic,
          currentCompletion: completionIsCurrent,
        );
        return;
      }
    }
    final selected = _songs[nextIndex % _songs.length];
    final wrapsList =
        roomPlaybackMode == PlaybackMode.list && nextIndex == _songs.length;
    await _selectSong(
      current,
      selected.track,
      data,
      automatic: automatic,
      playingOverride: true,
      restartRecording: repeatCurrent || wrapsList,
    );
  });

  /// A short local source does not authorize changing the shared song.
  /// Reopen from the current position once, with direct transport and fresh
  /// same-account resolution. A failed retry leaves the other listener's
  /// stream alone, unless this client is responsible for the room clock.
  Future<bool> _recoverPrematureEnd(MestingTogetherPlayback audio) async {
    final current = room;
    final track = audio.current;
    if (current == null || track == null) return false;
    final local = TogetherSong.fromTrack(track);
    if (local == null) return false;
    final canonical =
        _songs
            .where((song) => song.matches(local.hash, local.mixId))
            .firstOrNull ??
        local;
    final at = audio.position;
    final expected = _fullDuration(canonical, track);
    final decoded = audio.handler.currentDecodedDuration;
    if (kugouPlaybackDiagnosticsEnabled) {
      traceKugouPlayback(
        'room end track=${track.id.hashCode} positionMs=${at.inMilliseconds} '
        'catalogMs=${expected.inMilliseconds} decodedMs=${decoded?.inMilliseconds} '
        'preview=${track.isPreview}',
      );
    }
    bool tooShort(Duration elapsed) =>
        expected > _tailEndTolerance && elapsed + _tailEndTolerance < expected;
    if (!track.isPreview &&
        !tooShort(at) &&
        (decoded == null || !tooShort(decoded))) {
      return false;
    }

    final key = (event: current.eventId, track: track.id);
    if (_recoveringShortSource == key || _heldShortSource == key) return true;
    final intent = _intentRevision;
    bool stillCurrent() =>
        _isCurrent(current) &&
        intent == _intentRevision &&
        audio.current?.id == track.id;
    _recoveringShortSource = key;
    try {
      if (_retriedShortSource != key) {
        _retriedShortSource = key;
        await audio.handler.recoverKugouRoomSource(
          track.copyWith(
            audioAsset: 'mesting-platform://kugou/${track.id}',
            platformSongId: canonical.mixId.isEmpty
                ? track.platformSongId
                : canonical.mixId,
            duration: expected > Duration.zero ? expected : track.duration,
            isPreview: false,
            availabilityMessage: '',
            audioHeaders: const {},
            clearAudioOrigin: true,
          ),
          _queueFrom(
            canonical.hash,
            canonical.mixId,
          ).map((song) => song.track).toList(growable: false),
          position: at,
          current: stillCurrent,
        );
        if (!stillCurrent()) return true;
        final retryLength = audio.handler.currentDecodedDuration;
        if (audio.current?.isPreview == false &&
            retryLength != null &&
            !tooShort(retryLength) &&
            audio.playing) {
          return true;
        }
      }
      if (!stillCurrent()) return true;
      _heldShortSource = key;
      await audio.guarded(stillCurrent).setPlaying(false);
      if (stillCurrent()) {
        error = '当前设备的酷狗音源提前结束，请重新选择歌曲或音质';
        notifyListeners();
      }
    } on Object {
      if (stillCurrent()) {
        _heldShortSource = key;
        error = '当前设备的酷狗音源提前结束，重新加载未成功';
        notifyListeners();
      }
    } finally {
      if (_recoveringShortSource == key) _recoveringShortSource = null;
    }
    return true;
  }

  void _prepareRoomPlayback(
    KugouFriendRoom current,
    TogetherSong? active, {
    bool discover = true,
  }) {
    if (!_isCurrent(current) || active == null) return;
    final index = _songs.indexWhere(
      (row) => row.matches(active.hash, active.mixId),
    );
    if (index < 0) return;
    final mode = roomPlaybackMode;
    final host = current.ownerId == repository.owner.userId;
    final anchor = mode == PlaybackMode.single ? active : _songs.last;
    final key = _recommendationKey(current, anchor);
    final existing = _officialPrefetch;
    final cached =
        host && existing != null && existing.key == key && existing.reusable
        ? existing
        : null;
    final recommendations = (cached?.ready ?? const <TogetherSong>[])
        .where(_roomRecommendationAvailable)
        .toList(growable: false);
    final next = switch (mode) {
      PlaybackMode.single => active,
      PlaybackMode.list => _songs[(index + 1) % _songs.length],
      PlaybackMode.sequential =>
        index + 1 < _songs.length
            ? _songs[index + 1]
            : recommendations.firstOrNull,
      PlaybackMode.random => null,
    };
    if (playback case final MestingTogetherPlayback audio) {
      audio.handler.prefetchTogetherTracks(
        this,
        next: next?.track,
        recommendations: recommendations.map((song) => song.track),
      );
    }

    // Recommendation discovery has no side effects on the shared playlist.
    // The host may reuse this batch after the loop exits or at an ordered tail.
    if (!discover ||
        !host ||
        mode == PlaybackMode.random ||
        cached != null ||
        loadRecommendations == null ||
        !playback.playing) {
      return;
    }
    final batch = _RoomRecommendationBatch(key);
    _officialPrefetch = batch;
    batch.result = _loadOfficialRecommendations(current, anchor).then((songs) {
      batch.ready = songs;
      if (identical(_officialPrefetch, batch) &&
          _isCurrent(current) &&
          playback.playing) {
        final track = playback.current;
        _prepareRoomPlayback(
          current,
          track == null ? null : TogetherSong.fromTrack(track),
          discover: false,
        );
      }
      return songs;
    });
  }

  _RoomRecommendationKey _recommendationKey(
    KugouFriendRoom current,
    TogetherSong anchor,
  ) => (room: current, anchor: _recordingKey(anchor));

  bool _roomRecommendationAvailable(TogetherSong song) =>
      !_heardRecordings.contains(_recordingKey(song)) &&
      !_songs.any((row) => row.matches(song.hash, song.mixId));

  /// Publish the prepared batch while the last song is playing. Concept's
  /// clock can wrap to the head before the host receives local completion.
  /// Adding upcoming rows early leaves the current song and clock untouched.
  void _scheduleConceptTailAppend(KugouFriendRoom current) {
    final batch = _officialPrefetch;
    final ready = batch?.ready;
    final tail = _songs.lastOrNull;
    final track = playback.current;
    final local = track == null ? null : TogetherSong.fromTrack(track);
    final point = _roomPoint;
    if (!KugouConceptPairRepository.owns(current) ||
        current.ownerId != repository.owner.userId ||
        roomPlaybackMode != PlaybackMode.sequential ||
        !playback.playing ||
        _roomAccess?.previewOnly == true ||
        point == null ||
        tail == null ||
        track == null ||
        local == null ||
        !point.matchesSong(tail) ||
        !tail.matches(local.hash, local.mixId) ||
        batch == null ||
        batch.key != _recommendationKey(current, tail) ||
        batch.appendAttempted ||
        ready == null ||
        ready.isEmpty) {
      return;
    }
    final length = _fullDuration(tail, track);
    // Close to the boundary the existing completion path owns this write.
    if (length - playback.position < const Duration(seconds: 20)) return;
    final intent = _intentRevision;
    final version = _songsVersion;
    unawaited(
      _operation(() async {
        bool valid() => _isCurrent(current) && intent == _intentRevision;
        final latest = await repository.snapshot(current);
        if (!valid() ||
            noticeText(latest['list_version']) != version ||
            _decodeRoomMode(latest['play_mode']) != PlaybackMode.sequential ||
            !_snapshotHasSong(latest, tail) ||
            KugouRoomPlaybackPoint.read(latest)?.playing != true) {
          return;
        }
        final candidates = ready.where(_roomRecommendationAvailable).toList();
        if (candidates.isEmpty) return;
        batch.appendAttempted = true;
        await repository.appendRecommendedSongs(
          current,
          candidates,
          version,
          snapshot: latest,
        );
        if (!valid()) return;
        final confirmed = await repository.snapshot(current);
        if (!valid()) return;
        await _applySnapshot(current, confirmed);
      }),
    );
  }

  Future<List<TogetherSong>> _loadOfficialRecommendations(
    KugouFriendRoom current,
    TogetherSong anchor,
  ) async {
    final load = loadRecommendations;
    if (load == null) return const [];
    try {
      final tracks = await load(
        anchor.track,
      ).timeout(const Duration(seconds: 12));
      if (!_isCurrent(current)) return const [];
      final candidates = <TogetherSong>[];
      for (final track in tracks) {
        final song = TogetherSong.fromTrack(track);
        if (song == null ||
            (int.tryParse(song.mixId) ?? 0) <= 0 ||
            !track.isPlayable ||
            track.isPreview ||
            !_roomRecommendationAvailable(song) ||
            candidates.any((row) => row.matches(song.hash, song.mixId))) {
          continue;
        }
        candidates.add(song);
        if (candidates.length == 10) break;
      }
      return candidates;
    } on Object {
      // A speculative failure leaves both the published list and clock intact.
      return const [];
    }
  }

  /// At the room queue boundary ask the same official recommender used by
  /// ordinary playback and append the server-confirmed recordings once.
  Future<void> _continueOfficialQueue(
    KugouFriendRoom current,
    TogetherSong tail, {
    required bool automatic,
    bool Function()? currentCompletion,
  }) async {
    bool valid() => _isCurrent(current) && currentCompletion?.call() != false;
    if (current.ownerId != repository.owner.userId || !valid()) return;
    final versionAtCompletion = _songsVersion;
    final originalHead = _songs.first;
    if (kugouPlaybackDiagnosticsEnabled) {
      traceKugouPlayback(
        'room continue track=${tail.track.id.hashCode} automatic=$automatic',
      );
    }
    final candidates = <TogetherSong>[];
    final batch = _officialPrefetch;
    if (batch != null &&
        batch.key == _recommendationKey(current, tail) &&
        batch.reusable) {
      candidates.addAll(
        (await batch.result).where(_roomRecommendationAvailable),
      );
      if (!valid()) return;
    }
    for (
      var attempt = 0;
      loadRecommendations != null && attempt < 2 && candidates.isEmpty;
      attempt++
    ) {
      candidates.addAll(await _loadOfficialRecommendations(current, tail));
      if (!valid()) return;
    }
    // The peer may have advanced or edited the room during discovery.
    final latest = await repository.snapshot(current);
    if (!valid()) return;
    await _readPlaylist(current, latest);
    if (!valid()) return;
    final mode = _decodeRoomMode(latest['play_mode']) ?? roomPlaybackMode;
    final wrapped = automatic && _songsVersion == versionAtCompletion
        ? _wrappedOrderedTail(latest)
        : null;
    if ((!_snapshotHasSong(latest, tail) &&
            (wrapped == null || !wrapped.matches(tail.hash, tail.mixId))) ||
        !_continuesOfficially(mode)) {
      await _applySnapshot(current, latest);
      return;
    }
    final tailIndex = _songs.indexWhere(
      (song) => song.matches(tail.hash, tail.mixId),
    );
    if (tailIndex < 0) return;
    final nextAvailable = mode == PlaybackMode.random
        ? _songs
              .where((song) => !_shuffledPlayed.contains(_recordingKey(song)))
              .firstOrNull
        : _songs.skip(tailIndex + 1).firstOrNull;
    if (nextAvailable != null) {
      await _selectSong(
        current,
        nextAvailable.track,
        latest,
        automatic: automatic,
        playingOverride: true,
      );
      return;
    }
    if (candidates.isEmpty) {
      if (automatic) {
        await repository.setPlaying(current, false);
        if (valid()) await playback.setPlaying(false);
      }
      throw const KugouOfficialException('暂时没有收到酷狗续播推荐，请稍后重试');
    }
    // An intervening append can overlap the recommendation batch.
    candidates.removeWhere((song) => !_roomRecommendationAvailable(song));
    if (candidates.isEmpty) return;
    final addedVersion = await repository.appendRecommendedSongs(
      current,
      candidates,
      _songsVersion,
      snapshot: latest,
    );
    if (!valid()) return;
    final after = await repository.snapshot(current);
    if (!valid()) return;
    await _readPlaylist(current, after);
    if (!valid()) return;
    final returnedToHead =
        automatic &&
        mode == PlaybackMode.sequential &&
        noticeText(after['list_version']) == addedVersion &&
        _isPlayingAtRoomHead(after, originalHead);
    if (!_snapshotHasSong(after, tail) && !returnedToHead) {
      await _applySnapshot(current, after);
      return;
    }
    final first = candidates.first;
    final confirmed = _songs
        .where((row) => row.matches(first.hash, first.mixId))
        .firstOrNull;
    if (confirmed == null) {
      throw const KugouOfficialException('酷狗续播歌单尚未同步，请稍后重试');
    }
    await _selectSong(
      current,
      confirmed.track,
      after,
      automatic: automatic,
      playingOverride: true,
    );
  }

  /// Read the service's complete ordered list for the room sheet, including
  /// tracks outside the small playable-rights window in a player snapshot.
  Future<bool> refreshPlaylist() => _operation(() async {
    final current = room;
    if (current == null) return;
    final snapshot = await repository.snapshot(current);
    if (!_isCurrent(current)) return;
    await _readPlaylist(current, snapshot);
    if (_isCurrent(current)) {
      roomPlaybackMode =
          _decodeRoomMode(snapshot['play_mode']) ?? roomPlaybackMode;
    }
  });

  Future<bool> setRoomMode(PlaybackMode mode) => _operation(() async {
    final current = room;
    if (current == null || _needsRestoredSnapshot) return;
    if (mode == PlaybackMode.list &&
        current.ownerId != repository.owner.userId) {
      throw const KugouOfficialException('列表循环由房主设置');
    }
    final wireMode = switch (mode) {
      PlaybackMode.sequential || PlaybackMode.list => 1,
      PlaybackMode.single => 2,
      PlaybackMode.random => 3,
    };
    final snapshot = await repository.snapshot(current);
    if (!_isCurrent(current)) return;
    // The friend-room mode is shared. Other room types restrict mode changes
    // to the host in the official player.
    final roomType = snapshot['room_type'] ?? snapshot['live_mode'];
    if (roomType != null &&
        '$roomType' != '1' &&
        current.ownerId != repository.owner.userId) {
      throw const KugouOfficialException('仅房主可以更改当前房间播放模式');
    }
    var confirmed = snapshot;
    Object? failure;
    if (int.tryParse('${snapshot['play_mode']}') != wireMode) {
      try {
        await repository.setRoomPlaybackMode(current, wireMode);
      } on Object catch (error) {
        failure = error;
      }
      if (!_isCurrent(current)) return;
      confirmed = await repository.snapshot(current);
      if (!_isCurrent(current)) return;
    }
    if (int.tryParse('${confirmed['play_mode']}') != wireMode) {
      roomPlaybackMode =
          _decodeRoomMode(confirmed['play_mode']) ?? roomPlaybackMode;
      throw failure ?? const KugouOfficialException('酷狗尚未确认播放模式');
    }
    _setListRepeat(current, mode == PlaybackMode.list);
    roomPlaybackMode = mode;
    final track = playback.current;
    final song = track == null ? null : TogetherSong.fromTrack(track);
    final audio = playback;
    if (song != null && audio is MestingTogetherPlayback) {
      await audio
          .guarded(() => _isCurrent(current))
          .updateQueue(_queueFrom(song.hash, song.mixId));
    }
    _prepareRoomPlayback(current, song);
  });

  /// Edit the last displayed version only. Re-read the whole list even after
  /// an uncertain write so the next tap never replays a stale version.
  Future<bool> editPlaylist(
    TogetherSong source, {
    TogetherSong? after,
    required String displayedVersion,
  }) => _operation(() async {
    final current = room;
    if (current == null || _needsRestoredSnapshot) return;
    if (displayedVersion.isEmpty || displayedVersion != _songsVersion) {
      throw const KugouOfficialException('房间歌单已更新，请重试');
    }
    final before = await repository.snapshot(current);
    if (!_isCurrent(current)) return;
    await _readPlaylist(current, before);
    if (!_isCurrent(current)) return;
    if (_songsVersion != displayedVersion) {
      throw const KugouOfficialException('房间歌单已更新，请重试');
    }
    final index = _songs.indexWhere(
      (row) => row.matches(source.hash, source.mixId),
    );
    final destination = after == null
        ? -1
        : _songs.indexWhere((row) => row.matches(after.hash, after.mixId));
    if (index < 0 ||
        after != null && (destination < 0 || index == destination)) {
      throw const KugouOfficialException('这首歌曲已不在房间歌单中');
    }
    final expected = List<TogetherSong>.of(_songs);
    final moved = expected.removeAt(index);
    if (after != null) {
      expected.insert(
        destination < index ? destination + 1 : destination,
        moved,
      );
    }
    Object? writeFailure;
    try {
      await repository.editPlaylist(
        current,
        displayedVersion,
        moved,
        after: after,
      );
    } on Object catch (failure) {
      writeFailure = failure;
    }
    if (!_isCurrent(current)) return;
    final confirmed = await repository.playlist(current);
    if (!_isCurrent(current)) return;
    _songs = confirmed.songs;
    _songsVersion = _listVersion = confirmed.version;
    if (expected.length != _songs.length ||
        Iterable<int>.generate(
          expected.length,
        ).any((i) => !_songs[i].matches(expected[i].hash, expected[i].mixId))) {
      throw writeFailure ?? const KugouOfficialException('酷狗尚未确认房间歌单修改');
    }
    final updated = await repository.snapshot(current);
    if (!_isCurrent(current)) return;
    await _applySnapshot(current, updated, queueAlreadyChanged: true);
  });

  String get playlistVersion => _songsVersion;

  /// Manual selection uses the same confirmed shared write as Next. Both
  /// roles are allowed; a stale sheet row cannot insert a foreign recording.
  Future<bool> selectSong(TogetherSong requested) => _operation(() async {
    final current = room;
    if (current == null || _needsRestoredSnapshot) return;
    final before = await repository.snapshot(current);
    if (!_isCurrent(current)) return;
    await _readPlaylist(current, before);
    if (!_isCurrent(current)) return;
    final song = _songs
        .where((row) => row.matches(requested.hash, requested.mixId))
        .firstOrNull;
    if (song == null) throw const KugouOfficialException('这首歌曲已不在一起听列表中');
    await _selectSong(current, song.track, before);
  });

  Future<void>? _handleQueueSelection(TogetherQueueSelection selection) {
    if (room == null || _disposed) return null;
    return replaceSharedQueue(
      selection.tracks,
      initialIndex: selection.initialIndex,
      position: selection.position,
      playing: selection.playing,
      stillCurrent: selection.current,
    ).then<void>((_) {});
  }

  /// Play All goes through the service before either player opens the selected
  /// recording. A page guard may cancel before the write, but once a batch is
  /// submitted the active room must reconcile it even if that page closes.
  Future<bool> replaceSharedQueue(
    List<Track> tracks, {
    int initialIndex = 0,
    Duration position = Duration.zero,
    bool playing = true,
    bool Function()? stillCurrent,
  }) async {
    final current = room;
    if (current == null || tracks.isEmpty || stillCurrent?.call() == false) {
      return false;
    }
    final start = TogetherSong.fromTrack(
      tracks[initialIndex.clamp(0, tracks.length - 1)],
    );
    return _operation(() async {
      if (!_isCurrent(current) || stillCurrent?.call() == false) return;
      if (_needsRestoredSnapshot) {
        throw const KugouOfficialException('房间正在恢复，请稍后再播放歌单');
      }
      if (start == null) {
        throw const KugouOfficialException('当前歌曲缺少酷狗录音信息');
      }
      final requested = <TogetherSong>[];
      final recordings = <String>{};
      for (final track in tracks) {
        final song = TogetherSong.fromTrack(track);
        if (song == null || (int.tryParse(song.mixId) ?? 0) <= 0) {
          throw const KugouOfficialException('歌单中有歌曲缺少酷狗录音信息');
        }
        if (recordings.add(_recordingKey(song))) requested.add(song);
      }
      final selected = requested.firstWhere(
        (song) => _recordingKey(song) == _recordingKey(start),
      );
      final before = await repository.snapshot(current);
      if (!_isCurrent(current) || stillCurrent?.call() == false) return;
      await _readPlaylist(current, before);
      if (!_isCurrent(current) || stillCurrent?.call() == false) return;
      Object? writeFailure;
      try {
        await repository.replaceSongs(
          current,
          requested,
          _songsVersion,
          start: selected,
          position: position,
          playing: playing,
          mode: int.tryParse('${before['play_mode']}') ?? 1,
        );
      } on Object catch (failure) {
        writeFailure = failure;
      }
      if (!_isCurrent(current)) return;
      var confirmed = await repository.snapshot(current);
      if (!_isCurrent(current)) return;
      await _readPlaylist(current, confirmed);
      if (!_isCurrent(current)) return;
      if (_songs.length != requested.length ||
          Iterable<int>.generate(requested.length).any(
            (index) => !_songs[index].matches(
              requested[index].hash,
              requested[index].mixId,
            ),
          )) {
        throw writeFailure ?? const KugouOfficialException('酷狗尚未确认替换房间歌单');
      }
      _shuffledPlayed.clear();
      _heldShortSource = _retriedShortSource = null;
      if (!_snapshotHasSong(confirmed, selected)) {
        // Some existing rooms only commit the list in the add receipt. Send
        // the ordinary select command once the requested queue is confirmed.
        await _selectSong(
          current,
          selected.track,
          confirmed,
          playingOverride: playing,
          restartRecording: true,
        );
        return;
      }
      final reported = int.tryParse(
        '${noticeMap(confirmed['progress_info'])['progress']}',
      );
      if (reported != null &&
          (reported - position.inSeconds).abs() > (playing ? 3 : 0)) {
        await repository.setPosition(
          current,
          position.isNegative ? Duration.zero : position,
        );
        if (!_isCurrent(current)) return;
        confirmed = await _confirmSong(current, selected);
        if (!_isCurrent(current)) return;
      }
      if (int.tryParse('${confirmed['pause']}') != (playing ? 1 : 2)) {
        await repository.setPlaying(current, playing);
        if (!_isCurrent(current)) return;
        confirmed = await _confirmSong(current, selected);
        if (!_isCurrent(current)) return;
        if (int.tryParse('${confirmed['pause']}') != (playing ? 1 : 2)) {
          throw const KugouOfficialException('酷狗尚未确认歌单的播放状态');
        }
      }
      await _applySnapshot(
        current,
        confirmed,
        queueAlreadyChanged: true,
        restartRecording: true,
      );
    });
  }

  bool _snapshotHasSong(Map<String, dynamic> state, TogetherSong song) {
    final progress = noticeMap(state['progress_info']);
    return song.matches(
      NoticeTarget.audioHash(progress['cur_song']),
      NoticeTarget.identifier(progress['album_audio_id']),
    );
  }

  /// A song selected outside the room is added and confirmed before either
  /// player loads it. A full collection selection replaces the queue.
  Future<bool> queueHistorySong(
    Track track, {
    List<Track>? playAll,
    bool? playing,
    bool Function()? stillCurrent,
  }) {
    if (playAll != null) {
      final selected = playAll.indexWhere((song) => song.id == track.id);
      return replaceSharedQueue(
        playAll,
        initialIndex: selected < 0 ? 0 : selected,
        playing: playing ?? playback.playing,
        stillCurrent: stillCurrent,
      );
    }
    return _operation(() async {
      if (stillCurrent?.call() == false) return;
      final current = room;
      final requested = TogetherSong.fromTrack(track);
      if (current == null || _needsRestoredSnapshot || requested == null) {
        throw const KugouOfficialException('当前房间无法播放这首酷狗歌曲');
      }
      var snapshot = await repository.snapshot(current);
      if (!_isCurrent(current) || stillCurrent?.call() == false) return;
      await _readPlaylist(current, snapshot);
      if (!_isCurrent(current) || stillCurrent?.call() == false) return;
      TogetherSong? find() => _songs
          .where((song) => song.matches(requested.hash, requested.mixId))
          .firstOrNull;
      if (find() == null) {
        Object? failure;
        try {
          await repository.addSongs(
            current,
            [requested],
            _songsVersion,
            snapshot: snapshot,
            initializeIfEmpty: _songs.isEmpty,
          );
        } on Object catch (error) {
          failure = error;
        }
        if (!_isCurrent(current)) return;
        snapshot = await repository.snapshot(current);
        if (!_isCurrent(current)) return;
        await _readPlaylist(current, snapshot);
        if (!_isCurrent(current)) return;
        if (find() == null) {
          throw failure ?? const KugouOfficialException('酷狗尚未确认房间新增歌曲');
        }
      }
      final song = find();
      if (song == null) throw const KugouOfficialException('这首歌曲已不在一起听列表中');
      await _selectSong(
        current,
        song.track,
        snapshot,
        playingOverride: playing,
      );
    });
  }

  /// Reconcile an uncertain write by reading its selected song. Read retries
  /// never replay the switch, preventing duplicate Next actions on lost ACKs.
  Future<Map<String, dynamic>> _confirmSong(
    KugouFriendRoom current,
    TogetherSong song,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final data = await repository.snapshot(current);
      if (!_isCurrent(current)) return data;
      if (_snapshotHasSong(data, song)) return data;
    }
    throw const KugouOfficialException('酷狗暂未确认切歌结果，请稍后刷新');
  }

  Future<void> _selectSong(
    KugouFriendRoom current,
    Track track,
    Map<String, dynamic> before, {
    bool automatic = false,
    bool? playingOverride,
    bool restartRecording = false,
  }) async {
    final song = TogetherSong.fromTrack(track);
    if (song == null) throw const KugouOfficialException('请先选择酷狗歌曲');
    final intent = _intentRevision;
    if (!automatic) {
      _heldShortSource = null;
      _retriedShortSource = null;
    }
    final previous = noticeMap(before['progress_info']);
    final shouldPlay =
        playingOverride ??
        (automatic || int.tryParse('${before['pause']}') != 2);
    final expectedPause = shouldPlay ? 1 : 2;
    if (kugouPlaybackDiagnosticsEnabled) {
      traceKugouPlayback(
        'room select track=${track.id.hashCode} automatic=$automatic',
      );
    }
    final clock = Stopwatch()..start();
    KugouOfficialException? uncertain;
    try {
      final receipt = await repository.select(
        current,
        track,
        _listVersion,
        previousMixId: NoticeTarget.identifier(previous['album_audio_id']),
        automatic: automatic,
      );
      if (!_isCurrent(current)) return;
      final version = noticeText(receipt['list_version']);
      if (version.isNotEmpty) _listVersion = version;
    } on KugouOfficialException catch (failure) {
      if (failure.loginRequired) rethrow;
      uncertain = failure;
    }
    if (!_isCurrent(current)) return;
    Map<String, dynamic> confirmed;
    try {
      confirmed = await _confirmSong(current, song);
    } on Object {
      if (uncertain != null) throw uncertain;
      rethrow;
    }
    if (!_isCurrent(current) || intent != _intentRevision) return;
    // The service may reset transport state when it changes the song. Reapply
    // the original intent before using the snapshot on either participant.
    if (int.tryParse('${confirmed['pause']}') != expectedPause) {
      KugouOfficialException? playFailure;
      try {
        await repository.setPlaying(current, shouldPlay);
      } on KugouOfficialException catch (failure) {
        playFailure = failure;
      }
      if (!_isCurrent(current) || intent != _intentRevision) return;
      confirmed = await _confirmSong(current, song);
      if (int.tryParse('${confirmed['pause']}') != expectedPause) {
        throw playFailure ?? const KugouOfficialException('酷狗暂未确认新歌曲的播放状态');
      }
    }
    if (!_isCurrent(current) || intent != _intentRevision) return;
    final seconds = int.tryParse(
      '${noticeMap(confirmed['progress_info'])['progress']}',
    );
    final resetClock =
        seconds != null &&
        (restartRecording && seconds > 0 ||
            seconds > clock.elapsed.inSeconds + 4);
    if (resetClock) {
      // The selected recording has just been confirmed. Its elapsed time
      // cannot exceed the round trip and a small service-clock tolerance.
      await repository.setPosition(current, Duration.zero);
      if (!_isCurrent(current) || intent != _intentRevision) return;
      confirmed = await _confirmSong(current, song);
      if (!_isCurrent(current) || intent != _intentRevision) return;
      _confirmedSeek = KugouRoomSeek(
        current,
        song,
        Duration.zero,
        playing: shouldPlay,
      );
    }
    await _applySnapshot(
      current,
      confirmed,
      restartRecording: restartRecording || resetClock,
    );
  }

  Duration _fullDuration(TogetherSong song, Track track) =>
      song.duration > track.duration ? song.duration : track.duration;

  Future<bool> seek(Duration value) {
    final requestedRoom = room;
    final track = playback.current;
    final song = track == null ? null : TogetherSong.fromTrack(track);
    if (requestedRoom == null || track == null || song == null) {
      return Future.value(false);
    }
    return _operation(
      () => _seekSong(requestedRoom, song, track, value),
      supersedeSnapshot: true,
    );
  }

  Future<void> _seekSong(
    KugouFriendRoom current,
    TogetherSong song,
    Track track,
    Duration requested,
  ) async {
    if (!_isCurrent(current) ||
        _needsRestoredSnapshot ||
        playback.current?.id != track.id) {
      return;
    }
    final intent = ++_intentRevision;
    bool valid() =>
        _isCurrent(current) &&
        intent == _intentRevision &&
        playback.current?.id == track.id;

    // playerAction has no song precondition on the wire. Read the current
    // recording before sending a one-shot position change.
    final before = await repository.snapshot(current);
    if (!valid()) return;
    if (!_snapshotHasSong(before, song)) {
      await _applySnapshot(current, before);
      throw const KugouOfficialException('房间已切歌，请在当前歌曲重新拖动');
    }
    await _readPlaylist(current, before, canCommit: valid);
    if (!valid()) return;
    final active =
        _songs.where((row) => row.matches(song.hash, song.mixId)).firstOrNull ??
        song;
    final length = _fullDuration(active, track);
    final point = KugouRoomPlaybackPoint.read(before);
    final access = point == null ? null : _accessFor(point);
    if (access?.previewOnly == true &&
        (access!.end == null ||
            requested < access.start ||
            requested >= access.end!)) {
      throw const KugouOfficialException('当前房间仅可拖动到试听范围内');
    }
    final lastPlayable = length - const Duration(seconds: 1);
    final position = requested.isNegative
        ? Duration.zero
        : lastPlayable > Duration.zero && requested > lastPlayable
        ? lastPlayable
        : requested;
    final playing = int.tryParse('${before['pause']}') == 1;
    final audio = playback;
    if (audio is MestingTogetherPlayback) {
      final decoded = audio.handler.currentDecodedDuration;
      if (track.isPreview ||
          !audio.hasBoundSong(active) ||
          decoded != null && decoded <= position) {
        // Reopen the recording before publishing the seek, so seeking past a
        // short local source cannot generate a shared completion.
        await audio.handler.recoverKugouRoomSource(
          track.copyWith(
            audioAsset: 'mesting-platform://kugou/${track.id}',
            duration: length,
            audioHeaders: const {},
            isPreview: false,
            availabilityMessage: '',
            clearAudioOrigin: true,
          ),
          _queueFrom(
            active.hash,
            active.mixId,
          ).map((row) => row.track).toList(),
          position: position,
          current: valid,
          autoplay: playing,
        );
        if (!valid()) return;
        if (!audio.hasBoundSong(active) ||
            audio.current?.isPreview == true ||
            (audio.handler.currentDecodedDuration ?? length) <= position) {
          throw const KugouOfficialException('当前酷狗音源未能定位，请稍后重试');
        }
      } else {
        await audio.guarded(valid).seek(position);
      }
    } else {
      // Room-supplied changes aren't outgoing user events, even when the
      // playback adapter shares a command stream for both operations.
      final wasApplying = _applying;
      _applying = true;
      try {
        await audio.seek(position);
      } finally {
        _applying = wasApplying;
      }
    }
    if (!valid()) return;

    await repository.setPosition(current, position);
    if (!valid()) return;
    _confirmedSeek = KugouRoomSeek(current, song, position, playing: playing);
    if (kugouPlaybackDiagnosticsEnabled) {
      traceKugouPlayback(
        'seek committed recording=${song.mixId} targetMs=${position.inMilliseconds} '
        'localMs=${playback.position.inMilliseconds}',
      );
    }
  }

  void _onCommand(String command) {
    final current = room;
    if (_disposed ||
        current == null ||
        _needsRestoredSnapshot ||
        _applying && playback is! MestingTogetherPlayback) {
      return;
    }
    if (command == 'seek') {
      _pendingPosition = true;
    } else if (command == 'play' || command == 'pause') {
      _pendingPlaying = command == 'play';
    } else if (command == 'appendUpcoming') {
      _pendingQueue = true;
    } else {
      return;
    }
    _intentRevision++;
    _pollRevision++;
    _schedulePublish();
  }

  // Transport commands can arrive while an invite or another command is
  // awaiting its response. Coalesce the latest explicit intent once, then
  // drain it after that transaction. An uncertain write isn't retried.
  void _schedulePublish() {
    if (_disposed ||
        busy ||
        _applying ||
        _needsRestoredSnapshot ||
        room == null ||
        !(_pendingPosition || _pendingQueue || _pendingPlaying != null)) {
      return;
    }
    _commandTimer?.cancel();
    _commandTimer = Timer(const Duration(milliseconds: 160), _publish);
  }

  Future<void> _publish() async {
    final current = room;
    if (_disposed ||
        busy ||
        _applying ||
        _needsRestoredSnapshot ||
        current == null) {
      return;
    }

    final playing = _pendingPlaying;
    final position = _pendingPosition ? playback.position : null;
    final queue = _pendingQueue ? playback.queue : const <Track>[];
    _pendingQueue = false;
    _pendingPosition = false;
    _pendingPlaying = null;
    await _operation(() async {
      if (queue.isNotEmpty) {
        final before = await repository.snapshot(current);
        if (!_isCurrent(current)) return;
        await _readPlaylist(current, before);
        if (!_isCurrent(current)) return;
        final missing = <TogetherSong>[];
        for (final candidate in queue) {
          final song = TogetherSong.fromTrack(candidate);
          if (song != null &&
              !_songs.any((item) => item.matches(song.hash, song.mixId)) &&
              !missing.any((item) => item.matches(song.hash, song.mixId))) {
            missing.add(song);
          }
        }
        if (missing.isNotEmpty) {
          _listVersion = await repository.addSongs(
            current,
            missing,
            _listVersion,
            snapshot: before,
            initializeIfEmpty: _songs.isEmpty,
          );
          if (!_isCurrent(current)) return;
        }
      }
      if (position != null) {
        await repository.setPosition(current, position);
        if (!_isCurrent(current)) return;
      }
      if (playing != null) await repository.setPlaying(current, playing);
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _resetPlaybackPolicy();
    _officialPrefetch = null;
    voice.removeListener(_voiceChanged);
    voice.dispose();
    _timer?.cancel();
    _commandTimer?.cancel();
    _heartbeatClock.stop();
    unawaited(_commands.cancel());

    final audio = playback;
    if (audio is MestingTogetherPlayback) {
      audio.handler.unbindTogetherAdvance(this);
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
