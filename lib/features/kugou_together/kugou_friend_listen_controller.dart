import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';
import '../../shared/models/track.dart';
import '../music_platform/data/kugou_official_api.dart';
import '../music_platform/domain/platform_session.dart';
import '../music_platform/data/kugou_social_repository.dart';
import '../music_platform/music_platform_providers.dart';
import '../notifications/notification_models.dart';
import '../notifications/notification_target.dart';
import 'kugou_friend_listen_repository.dart';
import 'together_controller.dart';
import 'together_models.dart';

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
      final controller = KugouFriendListenController(
        KugouFriendListenRepository(
          ref.watch(kugouSocialRepositoryProvider).api,
          owner,
        ),
        MestingTogetherPlayback(ref.watch(audioHandlerProvider)),
        hasPublicRoom: () => ref.read(togetherControllerProvider).active,
      );
      ref.onDispose(controller.dispose);
      return controller;
    });

/// One account owns one official session. Failed or interrupted responses do
/// not replace a confirmed room, and room commands are serialized with close.
class KugouFriendListenController extends ChangeNotifier
    with WidgetsBindingObserver {
  KugouFriendListenController(
    this.repository,
    this.playback, {
    required this.hasPublicRoom,
  }) {
    WidgetsBinding.instance.addObserver(this);
    _commands = playback.commands.listen(_onCommand);
    final audio = playback;
    if (audio is MestingTogetherPlayback) {
      _trackChanges = audio.handler.mediaItem.listen((_) => _onTrackChanged());
    }
  }

  final KugouFriendListenRepository repository;
  final TogetherPlayback playback;
  final bool Function() hasPublicRoom;
  late final StreamSubscription<String> _commands;
  Timer? _timer, _commandTimer;
  StreamSubscription<Object?>? _trackChanges;
  bool? _pendingPlaying;
  bool _pendingPosition = false, _pendingTrack = false;
  String _publishedTrack = '';
  bool _disposed = false, _polling = false, _applying = false;
  bool _front = true;
  bool busy = false;
  String error = '', _listVersion = '', _sentTo = '';
  KugouFriendRoom? room;
  KugouContact? peer, _lastPeer;
  int atmosphere = 1;
  final _messages = <String, KugouNoticeRoomText>{};
  bool _readingChat = false;
  int _checks = 0;
  Duration _heartbeatInterval = const Duration(seconds: 20);
  final Stopwatch _heartbeatClock = Stopwatch();

  List<KugouNoticeRoomText> get messages => List.unmodifiable(_messages.values);
  String get pendingRecipient => _sentTo;

  Future<bool> _operation(Future<void> Function() action) async {
    if (busy || _disposed || _applying) return false;
    busy = true;
    error = '';
    notifyListeners();
    try {
      await action();
      return !_disposed;
    } on Object catch (failure) {
      if (!_disposed) {
        error = failure is KugouOfficialException
            ? failure.message
            : '酷狗一起听暂时无法连接';
      }
      return false;
    } finally {
      busy = false;
      if (!_disposed) {
        notifyListeners();
        _schedulePublish();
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
    final queue = playback.queue;
    final index = queue.indexWhere((item) => item.id == track.id);
    final upcoming = [
      if (index >= 0)
        for (final item in queue.skip(index + 1).take(40))
          ?TogetherSong.fromTrack(item),
    ];
    final created = await repository.create(
      song,
      playback.position,
      playback.playing,
      following: upcoming,
    );
    if (_disposed) return;
    _activate(created);
  }

  void _activate(KugouFriendRoom value) {
    room = value;
    _listVersion = value.listVersion;
    _sentTo = '';
    _lastPeer = peer = null;
    _messages.clear();
    atmosphere = 1;
    _publishedTrack = value.ownerId == repository.owner.userId
        ? playback.current?.id ?? ''
        : '';
    _pendingPlaying = null;
    _pendingPosition = _pendingTrack = false;
    _checks = 0;
    _heartbeatClock
      ..reset()
      ..start();
    _startPolling();
  }

  Future<bool> invite(Track track, KugouContact user) => _operation(() async {
    await _ensureRoom(track);
    final current = room;
    if (current == null || _disposed) return;
    if (current.ownerId != repository.owner.userId || peer != null) {
      throw const KugouOfficialException('当前双人会话已有听友');
    }
    if (_sentTo == user.id) return;
    if (!await repository.invite(current, user.id)) {
      throw const KugouOfficialException('酷狗未确认已发出邀请');
    }
    if (!_disposed) _sentTo = user.id;
  });

  Future<bool> join(KugouFriendInvitation invitation) => _operation(() async {
    if (hasPublicRoom() || room != null) {
      throw const KugouOfficialException('请先退出当前一起听会话');
    }
    final joined = await repository.join(invitation);
    if (!_disposed) _activate(joined);
  });

  Future<({String peerId, String roomId})?> leave() async {
    final current = room;
    if (current == null) return null;
    final other = _lastPeer;
    final success = await _operation(() async {
      await repository.leave(current);
      if (_disposed) return;
      _timer?.cancel();
      _heartbeatClock.stop();
      room = null;
      peer = _lastPeer = null;
      _sentTo = '';
      _messages.clear();
    });
    if (!success || other == null) return null;
    return (peerId: other.id, roomId: '${current.id}');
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
      if (!_isCurrent(current)) return;
      var changed = false;
      for (final row in rows) {
        if (_messages.containsKey(row.id)) continue;
        _messages[row.id] = KugouNoticeRoomText(
          row.id,
          row.sender,
          row.sender == repository.owner.userId
              ? repository.owner.nickname
              : peer?.displayName ?? '一起听好友',
          row.text,
        );
        changed = true;
      }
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

  Future<bool> send(String text) => _operation(() async {
    final current = room;
    if (current == null || peer == null) {
      throw const KugouOfficialException('等好友加入后就可以聊天');
    }
    final message = await repository.send(current, text);
    if (room == current && !_disposed) _messages[message.id] = message;
  });

  void _startPolling() {
    _timer?.cancel();
    if (room == null || _disposed) return;
    _timer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => unawaited(refresh()),
    );
    unawaited(refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _front = state == AppLifecycleState.resumed;
    // The official session keeps its heartbeat while playback continues in
    // the background. Paused background sessions can wait for foreground.
    _startPolling();
  }

  Future<void> refresh() async {
    final current = room;
    if (current == null ||
        busy ||
        _polling ||
        (!_front && !playback.playing) ||
        _disposed) {
      return;
    }
    _polling = true;
    try {
      // Check lifecycle more sparsely than members/player state so idle
      // sessions don't fetch the same full room details on every tick.
      if (_checks++ % 3 == 0) {
        final status = await repository.status(current);
        if (!_isCurrent(current) || busy) return;
        if (status.open == false) {
          _closedRemotely();
          return;
        }
        if (status.heartbeatSeconds case final seconds? when seconds > 0) {
          _heartbeatInterval = Duration(seconds: seconds);
        }
      }
      if (_heartbeatClock.elapsed >= _heartbeatInterval) {
        _heartbeatClock.reset();
        final dress = await repository.heartbeat(current);
        if (!_isCurrent(current) || busy) return;
        if (dress != null && dress >= 1 && dress <= 4 && atmosphere != dress) {
          atmosphere = dress;
          notifyListeners();
        }
      }
      final members = await repository.members(current);
      if (!_isCurrent(current) || busy) return;
      final other = members
          .where((user) => user.id != repository.owner.userId)
          .firstOrNull;
      final changed = peer?.id != other?.id || error.isNotEmpty;
      peer = other;
      if (other != null) _lastPeer = other;
      error = '';
      if (changed) notifyListeners();
      if (other != null && current.ownerId != repository.owner.userId) {
        final data = await repository.snapshot(current);
        if (_isCurrent(current) && !busy) await _applySnapshot(current, data);
      }
    } on Object catch (failure) {
      if (_isCurrent(current)) {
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
    _timer?.cancel();
    _heartbeatClock.stop();
    room = null;
    peer = null;
    _sentTo = '';
    error = '一起听已结束';
    notifyListeners();
  }

  bool _isCurrent(KugouFriendRoom current) => !_disposed && room == current;

  Future<void> _applySnapshot(
    KugouFriendRoom current,
    Map<String, dynamic> data,
  ) async {
    final progress = noticeMap(data['progress_info']);
    final hash = NoticeTarget.audioHash(progress['cur_song']);
    final mix = NoticeTarget.identifier(progress['album_audio_id']);
    final elapsed = int.tryParse('${progress['progress']}');
    final pause = int.tryParse('${data['pause']}');
    if (hash.isEmpty || elapsed == null || elapsed < 0 || pause == null) return;
    final position = Duration(seconds: elapsed.clamp(0, 864000));
    final remote = TogetherPlayerSnapshot(
      hash: hash,
      mixId: mix,
      playing: pause == 1,
      position: position,
      receivedAt: DateTime.now(),
    );
    final action = togetherFollowAction(
      remote: remote,
      local: playback.current == null
          ? null
          : TogetherSong.fromTrack(playback.current!),
      playing: playback.playing,
      position: playback.position,
      now: DateTime.now(),
      detached: false,
    );
    final version = noticeText(data['list_version']);
    if (version.isNotEmpty) _listVersion = version;
    if (action == TogetherFollowAction.none) return;
    final audio = playback;
    final target = audio is MestingTogetherPlayback
        ? audio.guarded(() => _isCurrent(current))
        : audio;
    _applying = true;
    try {
      switch (action) {
        case TogetherFollowAction.none:
          return;
        case TogetherFollowAction.load:
          final songRows = noticeRows(data['songs_info']);
          final row = songRows
              .where((row) => NoticeTarget.audioHash(row['hash']) == hash)
              .firstOrNull;
          final song = TogetherSong.fromJson({
            ...?row,
            'hash': hash,
            'album_audio_id': mix,
          });
          await target.load(song, autoplay: remote.playing, position: position);
        case TogetherFollowAction.pause:
          await target.setPlaying(false);
        case TogetherFollowAction.resume:
          await target.seek(position);
          if (_isCurrent(current)) await target.setPlaying(true);
        case TogetherFollowAction.seek:
          await target.seek(position);
      }
    } finally {
      _applying = false;
      _schedulePublish();
    }
  }

  Future<bool> next() => _operation(() async {
    final current = room;
    if (current == null ||
        peer == null ||
        current.ownerId != repository.owner.userId) {
      return;
    }
    await repository.next(current, _listVersion);
    final data = await repository.snapshot(current);
    if (_isCurrent(current)) await _applySnapshot(current, data);
  });

  Future<bool> seek(Duration value) => _operation(() async {
    final current = room;
    if (current == null || current.ownerId != repository.owner.userId) return;
    await repository.setPosition(current, value);
    if (!_isCurrent(current)) return;
    final audio = playback;
    final target = audio is MestingTogetherPlayback
        ? audio.guarded(() => _isCurrent(current))
        : audio;
    await target.seek(value);
  });

  void _onTrackChanged() {
    final current = room;
    final track = playback.current;
    if (_disposed ||
        _applying ||
        current == null ||
        current.ownerId != repository.owner.userId ||
        track == null ||
        track.id == _publishedTrack) {
      return;
    }
    _pendingTrack = true;
    _schedulePublish();
  }

  void _onCommand(String command) {
    final current = room;
    if (_disposed ||
        current == null ||
        current.ownerId != repository.owner.userId ||
        _applying) {
      return;
    }
    if (command == 'seek') {
      _pendingPosition = true;
    } else if (command == 'play' || command == 'pause') {
      _pendingPlaying = command == 'play';
    } else {
      return;
    }
    _schedulePublish();
  }

  // Transport commands can arrive while an invite or another command is
  // awaiting its response. Coalesce the latest explicit intent once, then
  // drain it after that transaction. An uncertain write isn't retried.
  void _schedulePublish() {
    if (_disposed ||
        busy ||
        _applying ||
        room == null ||
        !(_pendingPosition || _pendingTrack || _pendingPlaying != null)) {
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
        current == null ||
        current.ownerId != repository.owner.userId) {
      return;
    }
    final track = _pendingTrack ? playback.current : null;
    final playing = _pendingPlaying;
    final position = _pendingPosition ? playback.position : null;
    _pendingTrack = _pendingPosition = false;
    _pendingPlaying = null;
    await _operation(() async {
      if (track != null && track.id != _publishedTrack) {
        await repository.select(current, track, _listVersion);
        if (!_isCurrent(current)) return;
        _publishedTrack = track.id;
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
    _timer?.cancel();
    _commandTimer?.cancel();
    _heartbeatClock.stop();
    unawaited(_commands.cancel());
    unawaited(_trackChanges?.cancel());
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
