import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../core/cache/browse_response_cache.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../shared/widgets/beta_glass_controls.dart';
import '../../../shared/widgets/beta_glass_menu_item.dart';
import '../../../shared/widgets/beta_anchored_menu.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../../../shared/widgets/music_notice.dart';
import '../../../shared/widgets/track_artwork.dart';
import '../../../shared/models/track.dart';
import '../data/music_platform_api.dart';
import '../domain/platform_session.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../presentation/platform_feedback.dart';
import 'netease_music_repository.dart';
import 'netease_profile_cache.dart';
import 'netease_user_repository.dart';

class NeteaseProfileStatus {
  const NeteaseProfileStatus(this.type, this.content, this.icon, this.action);

  final Object type;
  final String content;
  final String? icon, action;

  String get title => NeteaseMusicRepository.clean(content);
  bool get listening =>
      title.startsWith('正在听') ||
      title.startsWith('在听') ||
      title == '最近在听歌' ||
      title == '听歌中';

  /// NetEase may reform the listening title. Where both records contain a
  /// song link, confirm the actual song instead of its formatted title.
  bool matchesReadback(NeteaseProfileStatus? status) {
    if (status == null || '${status.type}' != '$type') return false;
    final requestedSong = listening ? _linkedSong(action) : null;
    final returnedSong = status.listening ? _linkedSong(status.action) : null;
    if (requestedSong != null && returnedSong != null) {
      return requestedSong == returnedSong;
    }
    return status.title == title;
  }

  static String? _linkedSong(String? action) {
    final uri = action == null ? null : Uri.tryParse(action);
    if (uri?.path != '/song') return null;
    return uri!.queryParameters['id'];
  }

  Map<String, Object?> get payload => {
    'type': type,
    'content': content,
    if (icon != null) 'iconUrl': icon,
    if (action != null) 'actionUrl': action,
  };

  /// Both the supported list and the account state wrap the status in data.
  /// Only objects with an explicit server type and content can be submitted.
  static Iterable<NeteaseProfileStatus> parse(
    Object? value, [
    int depth = 0,
  ]) sync* {
    if (depth > 5) return;
    if (value is List) {
      for (final row in value.take(64)) {
        yield* parse(row, depth + 1);
      }
    } else if (value is Map) {
      final type = value['type'];
      final content = value['content'];
      if ((type is int || type is String) &&
          content is String &&
          content.trim().isNotEmpty) {
        yield NeteaseProfileStatus(
          type!,
          content,
          value['iconUrl'] is String ? value['iconUrl'] as String : null,
          value['actionUrl'] is String ? value['actionUrl'] as String : null,
        );
      }
      for (final child
          in value.values
              .where((item) => item is Map || item is List)
              .take(64)) {
        yield* parse(child, depth + 1);
      }
    }
  }
}

class NeteaseProfileStatusRepository {
  NeteaseProfileStatusRepository(this.music, {this.cache});
  final NeteaseMusicRepository music;
  final NeteaseProfileCache? cache;

  /// The repository belongs to one credential. Incomplete responses never
  /// replace that credential's last complete list.
  List<NeteaseProfileStatus> _lastCompleteChoices = const [];

  Future<_StatusChoices> _loadChoices() async {
    try {
      final choices = List<NeteaseProfileStatus>.unmodifiable(
        await supported(),
      );
      if (music.credential != music.api.session?.credentialId) {
        return const _StatusChoices([], '网易云账号已变化');
      }
      if (choices.any((choice) => !choice.listening)) {
        _lastCompleteChoices = choices;
        return _StatusChoices(choices);
      }
      return _StatusChoices(
        _lastCompleteChoices.isEmpty ? choices : _lastCompleteChoices,
        '网易云本次未返回其他可选状态',
      );
    } on Object {
      return _StatusChoices(
        music.credential == music.api.session?.credentialId
            ? _lastCompleteChoices
            : const [],
        '状态列表暂时无法加载',
      );
    }
  }

  Future<Map<String, dynamic>> _request(
    String action,
    Map<String, Object?> fields,
  ) => BrowseResponseCache.live(
    () => music.api.request(
      '/api/social/user/status$action',
      fields,
      expectedCredential: music.credential,
    ),
  );

  Future<NeteaseProfileStatus?> read(String userId) async {
    NeteaseUserRepository.validateId(userId);
    final result = await _request('', {'visitorId': userId});
    if ('${result['code']}' != '200') {
      throw const MusicPlatformException('网易云状态暂不可用');
    }
    return NeteaseProfileStatus.parse(result['data']).firstOrNull;
  }

  Future<List<NeteaseProfileStatus>> supported() async {
    final result = await _request(
      '/support',
      const {},
    ).timeout(const Duration(seconds: 8));
    if ('${result['code']}' != '200') {
      throw const MusicPlatformException('网易云状态列表暂不可用');
    }
    final seen = <(Object, String)>{};
    return NeteaseProfileStatus.parse(result['data'])
        .where((choice) => seen.add((choice.type, choice.title)))
        .toList(growable: false);
  }

  Future<NeteaseProfileStatus?> select(
    String userId,
    NeteaseProfileStatus choice,
  ) async {
    if (music.api.session?.userId != userId) {
      throw const MusicPlatformException('请使用当前网易云账号重新打开');
    }
    final response = await _request('/edit', {
      'content': jsonEncode(choice.payload),
    });
    if ('${response['code']}' != '200') {
      throw const MusicPlatformException('网易云未接受这次状态修改');
    }
    final owner = 'netease:$userId';
    cache?.markStale(owner, NeteaseProfileField.status);
    // A successful write can precede the new value being visible on the
    // read endpoint. Retry only reads, with a bounded delay and timeout.
    for (final delay in const [0, 300, 700, 1300]) {
      if (delay > 0) await Future<void>.delayed(Duration(milliseconds: delay));
      if (music.api.session?.userId != userId) return null;
      try {
        final confirmed = await read(
          userId,
        ).timeout(const Duration(milliseconds: 1500));
        if (choice.matchesReadback(confirmed)) {
          cache?.store(owner, NeteaseProfileField.status, confirmed!.payload);
          return confirmed;
        }
      } on Exception {
        // A temporary read failure cannot undo the acknowledged write.
      }
    }
    return null;
  }
}

final neteaseProfileStatusRepositoryProvider = Provider(
  (ref) => NeteaseProfileStatusRepository(
    ref.watch(neteaseMusicRepositoryProvider),
    cache: ref.watch(neteaseProfileCacheProvider),
  ),
);
final neteaseProfileStatusProvider = FutureProvider.autoDispose
    .family<NeteaseProfileStatus?, String>((ref, id) {
      final repository = ref.watch(neteaseProfileStatusRepositoryProvider);
      final account = ref.watch(platformAccountProvider).value;
      Future<NeteaseProfileStatus?> fetch() => repository.read(id);
      final cache = repository.cache;
      if (cache == null ||
          account?.platform != MusicPlatform.netease ||
          account?.userId != id) {
        return fetch();
      }
      return cache.load(
        ref,
        account!.ownerId,
        NeteaseProfileField.status,
        decode: (value) => NeteaseProfileStatus.parse(value).firstOrNull,
        encode: (value) => value?.payload,
        fetch: fetch,
      );
    }, retry: (_, _) => null);

class _StatusChoices {
  const _StatusChoices(this.options, [this.message]);

  final List<NeteaseProfileStatus> options;
  final String? message;
}

enum _StatusMenuAction { retry }

final _neteaseStatusChoicesProvider = FutureProvider.autoDispose(
  (ref) => ref.watch(neteaseProfileStatusRepositoryProvider)._loadChoices(),
  retry: (_, _) => null,
);

/// The displayed track follows the playback owner. NetEase supplies the
/// account status type, icon and action for any preset sent to the service.
class NeteaseOwnStatusChip extends ConsumerStatefulWidget {
  const NeteaseOwnStatusChip({required this.account, super.key});

  final PlatformSession account;

  @override
  ConsumerState<NeteaseOwnStatusChip> createState() =>
      _NeteaseOwnStatusChipState();
}

class _NeteaseOwnStatusChipState extends ConsumerState<NeteaseOwnStatusChip> {
  final _anchor = GlobalKey();
  bool _opening = false, _loadingMenu = false;
  bool _busy = false, _localListening = false;
  bool _sendingTrack = false, _trackSyncFailed = false;
  Timer? _syncDelay;
  NeteaseProfileStatus? _listeningPreset;
  NeteaseProfileStatus? _unconfirmedChoice;
  String? _lastAttemptedSong;

  bool? _profileVisible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!isWindowsDesktop) return;
    final visible =
        BetaTabVisibility.selectedOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    final revisiting = _profileVisible == false && visible;
    _profileVisible = visible;
    if (!revisiting) return;
    final owner = widget.account.ownerId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _profileVisible != true ||
          widget.account.ownerId != owner ||
          !_current) {
        return;
      }
      final cache = ref.read(neteaseProfileCacheProvider);
      if (cache?.isStale(owner, NeteaseProfileField.status) == true) {
        ref.invalidate(neteaseProfileStatusProvider(widget.account.userId));
      }
    });
  }

  @override
  void dispose() {
    _syncDelay?.cancel();
    super.dispose();
  }

  String? _songId(Track track) {
    if (track.source != TrackSource.netease || track.title.trim().isEmpty) {
      return null;
    }
    final id = track.platformSongId.isNotEmpty
        ? track.platformSongId
        : track.id.replaceFirst('netease_', '');
    return RegExp(r'^[1-9][0-9]*$').hasMatch(id) ? id : null;
  }

  NeteaseProfileStatus _withSong(
    NeteaseProfileStatus preset,
    Track track,
    String id,
  ) => NeteaseProfileStatus(
    preset.type,
    '在听：${track.title}',
    preset.icon,
    Uri.https('music.163.com', '/song', {'id': id}).toString(),
  );

  void _queueTrack(Track track) {
    final song = _songId(track);
    final preset = _listeningPreset;
    if (song == null ||
        preset == null ||
        song == _lastAttemptedSong ||
        !_playing) {
      return;
    }
    _syncDelay?.cancel();
    _syncDelay = Timer(const Duration(milliseconds: 900), () {
      unawaited(_syncTrack(preset, track, song));
    });
  }

  bool get _playing =>
      shouldAnimateVinyl(ref.read(playbackStateProvider).value);

  Future<void> _syncTrack(
    NeteaseProfileStatus preset,
    Track track,
    String song,
  ) async {
    if (!_current ||
        _opening ||
        _busy ||
        _sendingTrack ||
        !identical(preset, _listeningPreset)) {
      return;
    }
    if (!_playing || _songId(ref.read(currentTrackProvider)) != song) return;
    _sendingTrack = true;
    _lastAttemptedSong = song;
    final repository = ref.read(neteaseProfileStatusRepositoryProvider);
    try {
      final active = await repository.read(widget.account.userId);
      if (!_current || !identical(preset, _listeningPreset)) return;
      // Respect a status the user changed in the official app.
      if (active == null ||
          !active.listening ||
          '${active.type}' != '${preset.type}') {
        setState(() => _listeningPreset = null);
        ref.invalidate(neteaseProfileStatusProvider(widget.account.userId));
        return;
      }
      if (!_playing || _songId(ref.read(currentTrackProvider)) != song) return;
      final confirmed = await repository.select(
        widget.account.userId,
        _withSong(preset, track, song),
      );
      if (_current) {
        setState(() => _trackSyncFailed = confirmed == null);
        ref.invalidate(neteaseProfileStatusProvider(widget.account.userId));
      }
    } catch (_) {
      if (_current) setState(() => _trackSyncFailed = true);
    } finally {
      _sendingTrack = false;
      if (_current && _listeningPreset != null) {
        _queueTrack(ref.read(currentTrackProvider));
      }
    }
  }

  bool get _current {
    if (!mounted) return false;
    final active = ref.read(platformAccountProvider).value;
    return active?.ownerId == widget.account.ownerId &&
        active?.token == widget.account.token;
  }

  Future<void> _choose() async {
    if (_opening || _busy || _sendingTrack || !_current) return;
    final trigger = _anchor.currentContext;
    if (trigger == null) return;
    _opening = true;
    final repository = ref.read(neteaseProfileStatusRepositoryProvider);
    final account = widget.account;
    bool stillCurrent() =>
        _current &&
        widget.account.ownerId == account.ownerId &&
        widget.account.token == account.token;
    try {
      Object? choice;
      var retry = false;
      do {
        final ready = retry
            ? null
            : ref.read(_neteaseStatusChoicesProvider).value;
        final _StatusChoices menuChoices;
        if (ready == null) {
          setState(() => _loadingMenu = true);
          menuChoices = await (retry
              ? ref.refresh(_neteaseStatusChoicesProvider.future)
              : ref.read(_neteaseStatusChoicesProvider.future));
          if (!stillCurrent()) return;
          setState(() => _loadingMenu = false);
          // Measure the restored chip, including its real label and lens.
          await WidgetsBinding.instance.endOfFrame;
        } else {
          menuChoices = ready;
        }
        if (!stillCurrent()) return;
        final anchor = _anchor.currentContext;
        if (anchor == null || !anchor.mounted) return;
        final current = ref
            .read(neteaseProfileStatusProvider(account.userId))
            .value;
        final track = ref.read(currentTrackProvider);
        choice = await showBetaPlatformSelector<Object>(
          trigger: anchor,
          width: 356,
          centerHorizontally: true,
          maxHeight: MediaQuery.sizeOf(anchor).height * .55,
          blurInShader: true,
          label: '关闭状态菜单',
          builder: (_) => _StatusMenu(
            available: menuChoices,
            current: current,
            track: _songId(track) == null ? null : track,
            localListening: _localListening,
            trackSyncFailed: _trackSyncFailed,
          ),
        );
        if (!stillCurrent() || choice == null) return;
        retry = choice == _StatusMenuAction.retry;
      } while (retry);
      if (choice case final bool local) {
        _syncDelay?.cancel();
        setState(() {
          _localListening = local;
          _listeningPreset = null;
          _unconfirmedChoice = null;
        });
      } else if (choice case final NeteaseProfileStatus status) {
        setState(() => _busy = true);
        final track = status.listening ? ref.read(currentTrackProvider) : null;
        final song = track == null || !_playing ? null : _songId(track);
        final requested = song == null
            ? status
            : _withSong(status, track!, song);
        final confirmed = await repository.select(
          widget.account.userId,
          requested,
        );
        if (!stillCurrent()) return;
        _syncDelay?.cancel();
        setState(() {
          _localListening = false;
          _listeningPreset = confirmed != null && status.listening
              ? status
              : null;
          _unconfirmedChoice = confirmed == null ? requested : null;
          _lastAttemptedSong = song;
          _trackSyncFailed = false;
        });
        ref.invalidate(neteaseProfileStatusProvider(widget.account.userId));
        if (confirmed == null && mounted) {
          showMusicNotice(
            context,
            icon: Icons.schedule_rounded,
            title: '状态已提交',
            message: '网易云仍在同步，回读确认后会更新。',
          );
        }
      }
    } catch (error) {
      if (mounted && _current) showPlatformFailure(context, error);
    } finally {
      _opening = false;
      if (mounted && (_busy || _loadingMenu)) {
        setState(() => _busy = _loadingMenu = false);
      }
      if (_current && _listeningPreset != null) {
        _queueTrack(ref.read(currentTrackProvider));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // Start the catalog as the profile appears. Opening the menu captures a
    // complete snapshot so the shared glass spring has stable endpoints.
    if (_current) ref.watch(_neteaseStatusChoicesProvider);
    final statusProvider = neteaseProfileStatusProvider(widget.account.userId);
    ref.listen(statusProvider, (_, next) {
      final pending = _unconfirmedChoice;
      if (pending == null ||
          !pending.matchesReadback(next.value) ||
          !_current) {
        return;
      }
      // A refresh can confirm the write after the bounded check has ended.
      setState(() {
        _unconfirmedChoice = null;
        if (pending.listening) _listeningPreset = pending;
      });
      _queueTrack(ref.read(currentTrackProvider));
    });
    if (_listeningPreset != null) {
      ref.listen(currentTrackProvider, (_, track) => _queueTrack(track));
      ref.listen(
        playbackStateProvider.select(
          (state) => shouldAnimateVinyl(state.value),
        ),
        (_, playing) {
          if (playing) _queueTrack(ref.read(currentTrackProvider));
        },
      );
    }
    final status = ref.watch(statusProvider).value;
    final listening =
        _localListening ||
        _listeningPreset != null ||
        status?.listening == true;
    final track = listening ? ref.watch(currentTrackProvider) : null;
    final song =
        track != null &&
            (_localListening
                ? track.id != 'empty_player'
                : _songId(track) != null)
        ? track
        : null;
    final waiting = _unconfirmedChoice?.matchesReadback(status) == false;
    final label = _busy
        ? '状态同步中…'
        : _loadingMenu
        ? '正在读取状态…'
        : waiting
        ? '状态等待确认'
        : song != null
        ? '在听：${song.title}'
        : _localListening
        ? '在听'
        : status?.title ?? '设置状态';
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 270),
      // Measure the glass button itself so the route can borrow its lens
      // and return the same visible foreground as the platform selector.
      child: Builder(
        key: _anchor,
        builder: (_) => BetaGlassButton(
          key: const ValueKey('netease-own-status'),
          height: 42,
          interactionEnabled: !_busy && !_loadingMenu,
          onPressed: _choose,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_busy || _loadingMenu)
                const BetaActivityIndicator()
              else
                _StatusIcon(status: status, track: song, size: 18),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Measure the rows themselves. The anchored menu caps the available height,
/// and the scroll view handles the remaining rows on short screens.
class _StatusMenu extends StatelessWidget {
  const _StatusMenu({
    required this.available,
    required this.current,
    required this.track,
    required this.localListening,
    required this.trackSyncFailed,
  });

  final _StatusChoices available;
  final NeteaseProfileStatus? current;
  final Track? track;
  final bool localListening, trackSyncFailed;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    key: const ValueKey('netease-status-menu'),
    primary: false,
    padding: const EdgeInsets.fromLTRB(6, 12, 6, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
          child: Text('选择状态', style: Theme.of(context).textTheme.titleMedium),
        ),
        if (trackSyncFailed)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Text('上次曲目同步暂未确认，可重新选择状态。'),
          ),
        if (available.message case final String message)
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 0, 10, 8),
            child: Text(message, style: Theme.of(context).textTheme.bodySmall),
          ),
        ..._statusRows(context, available.options),
        if (localListening) _row(context, label: '清除本机状态', value: false),
        if (available.message != null)
          _row(context, label: '重试读取状态', value: _StatusMenuAction.retry),
      ],
    ),
  );

  List<Widget> _statusRows(
    BuildContext context,
    List<NeteaseProfileStatus> choices,
  ) {
    final listening = choices.where((status) => status.listening).toList();
    final grid = choices
        .where((status) => !status.listening && status.title != '做公益')
        .toList();
    return [
      for (final status in listening) _option(context, status),
      if (listening.isEmpty)
        _row(
          context,
          label: '在听（仅本机）',
          track: track,
          value: true,
          selected: localListening,
        ),
      for (final status in choices.where((status) => status.title == '做公益'))
        _option(context, status),
      // Using ordinary rows keeps one scroll owner. Text can grow at large
      // font scales without a fixed grid-cell height clipping the controls.
      for (var index = 0; index < grid.length; index += 2)
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _option(context, grid[index])),
              Expanded(
                child: index + 1 < grid.length
                    ? _option(context, grid[index + 1])
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
    ];
  }

  Widget _option(BuildContext context, NeteaseProfileStatus status) => _row(
    context,
    label: status.listening && track != null
        ? '在听：${track!.title}'
        : status.title,
    status: status,
    track: status.listening ? track : null,
    selected:
        !localListening && current?.type.toString() == status.type.toString(),
    value: status,
  );

  Widget _row(
    BuildContext context, {
    required String label,
    required Object value,
    NeteaseProfileStatus? status,
    Track? track,
    bool selected = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      selected: selected,
      child: BetaGlassMenuItem(
        onTap: () => Navigator.pop(context, value),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: selected
                ? colors.primary.withValues(alpha: .10)
                : colors.onSurface.withValues(alpha: .04),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  _StatusIcon(status: status, track: track, size: 24),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (selected) const Icon(Icons.check_rounded, size: 17),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({
    required this.status,
    required this.track,
    required this.size,
  });

  final NeteaseProfileStatus? status;
  final Track? track;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = Icon(
      status == null || status!.listening
          ? Icons.headphones_rounded
          : Icons.mood_outlined,
      size: size,
    );
    final uri = Uri.tryParse(status?.icon?.trim() ?? '');
    return SizedBox.square(
      dimension: size,
      child: track != null && track!.coverAsset.isNotEmpty
          ? ClipOval(
              child: TrackArtwork(track: track!, width: size, height: size),
            )
          : uri != null &&
                uri.host.isNotEmpty &&
                (uri.scheme == 'https' || uri.scheme == 'http')
          ? Image.network(
              uri.toString(),
              // Decode only the pixels this small status icon can display.
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                  .ceil(),
              fit: BoxFit.contain,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => fallback,
            )
          : fallback,
    );
  }
}
