import 'dart:async';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/audio/playback_providers.dart';
import '../../../../shared/models/music_picker_results.dart';
import '../../../../shared/models/track.dart';
import '../../../../shared/widgets/beta_glass_controls.dart';
import '../../../../shared/widgets/liquid_glass_sheet.dart';
import '../../music_platform_providers.dart';
import '../../platform_backend_providers.dart';
import '../../platform_quality_providers.dart';
import '../../presentation/platform_feedback.dart';
import '../../../player/presentation/beta_playback_actions.dart';
import '../netease_fallback.dart';
import '../netease_track_sources.dart';
import '../together/netease_together_rights.dart';
import '../together/netease_together_controller.dart';
import '../../retained_kugou_scope.dart';
import '../../../themes/music_typography.dart';

typedef NeteaseSourceAvailability =
    Future<bool> Function(
      Track track,
      NeteaseTrackSource source,
      bool Function() current,
      Future<void> abort,
    );

/// Detection is a transport concern, separate from sheet state and selection.
/// It uses the same full-recording validation as actual playback.
final neteaseSourceAvailabilityProvider = Provider<NeteaseSourceAvailability>(
  (ref) => (track, source, current, abort) async {
    final song = await resolveNeteaseTrack(
      music: ref.read(neteaseMusicRepositoryProvider),
      fallback: ref.read(neteaseFallbackResolverProvider),
      allowFallback: true,
      current: current,
      track: track,
      quality: ref.read(platformQualityProvider).preferred,
      selectedSource: source,
      // A successful automatic rescue is not proof that this source works.
      fallbackOnSelectedFailure: false,
      abortTrigger: abort,
    );
    return song.isPlayable && !song.isPreview;
  },
);

final _sourcePickerResultsProvider = Provider<MusicPickerResults<bool>>(
  (_) => MusicPickerResults(capacity: 320),
);

Future<void> showNeteaseTrackSources(
  BuildContext context,
  WidgetRef ref,
  Track track,
) async {
  final room = ref.read(neteaseTogetherControllerProvider);
  final roomId = room?.sourceRoom;
  final owner = ref.read(neteaseMusicRepositoryProvider).credential;
  final kugou = ref.read(retainedKugouScopeProvider);
  final previous =
      ref.read(neteaseTrackSourcesProvider)[track.id] ??
      NeteaseTrackSource.automatic;
  final choice = await showLiquidGlassBottomSheet<NeteaseTrackSource>(
    context: context,
    desktopMaxWidth: 500,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) =>
        NeteaseSourcePicker(track, room: roomId == null ? null : room),
  );
  if (!context.mounted ||
      choice == null ||
      !identical(ref.read(retainedKugouScopeProvider), kugou) ||
      ref.read(neteaseMusicRepositoryProvider).credential != owner) {
    return;
  }
  if (roomId != null) {
    if (room?.sourceRoom != roomId) return;
    try {
      await room!.chooseRoomSource(track.platformSongId, choice);
    } catch (error) {
      if (context.mounted) showPlatformFailure(context, error);
    }
    return;
  }
  if (ref.read(neteaseTogetherControllerProvider)?.sourceRoom != null) return;
  ref.read(neteaseTrackSourcesProvider.notifier).select(track.id, choice);
  try {
    if (ref.read(currentTrackProvider).id == track.id) {
      await ref.read(audioHandlerProvider).refreshCurrentSource();
    } else {
      await playBetaSelection(context, ref, track);
    }
  } catch (error) {
    if (!context.mounted) return;
    if (ref.read(neteaseMusicRepositoryProvider).credential == owner) {
      ref.read(neteaseTrackSourcesProvider.notifier).select(track.id, previous);
    }
    if (context.mounted) showPlatformFailure(context, error);
  }
}

class NeteaseSourcePicker extends ConsumerStatefulWidget {
  const NeteaseSourcePicker(this.track, {this.room, super.key});
  final Track track;
  final NeteaseTogetherController? room;
  @override
  ConsumerState<NeteaseSourcePicker> createState() =>
      _NeteaseSourcePickerState();
}

class _NeteaseSourcePickerState extends ConsumerState<NeteaseSourcePicker> {
  final _results = <NeteaseTrackSource, bool>{
    NeteaseTrackSource.automatic: true,
  };
  final _abort = Completer<void>();
  int _revision = 0;
  late final Object _scope;

  // Keep the container cache stable during sheet mount. Its keys separate
  // results from different accounts and playback settings.
  // Read these identities only for the lifetime of this result cache.
  Object _sourceScope() => (
    ref.read(platformAccountProvider).value?.ownerId,
    ref.read(neteaseMusicRepositoryProvider).credential,
    ref.read(retainedKugouScopeProvider),
    ref.read(platformQualityProvider).preferred,
    ref.read(neteaseFallbackEnabledProvider),
    ref.read(neteaseSourceAvailabilityProvider),
  );
  late final String? _roomId;
  late final bool _limited;
  late final MusicPickerResults<bool> _cache;

  Object _cacheKey(NeteaseTrackSource source) =>
      (_scope, widget.track.id, _roomId, _limited, source);
  bool get _current =>
      mounted &&
      !_abort.isCompleted &&
      _sourceScope() == _scope &&
      (widget.room == null ||
          (_roomId != null &&
              widget.room?.sourceRoom == _roomId &&
              ref.read(neteaseTogetherLimitedProvider) == _limited));
  @override
  void initState() {
    super.initState();
    _scope = _sourceScope();
    _roomId = widget.room?.sourceRoom;
    _limited = ref.read(neteaseTogetherLimitedProvider);
    _cache = ref.read(_sourcePickerResultsProvider);
    for (final source in NeteaseTrackSource.values.skip(1)) {
      final available = _cache.read(_cacheKey(source));
      if (available != null) _results[source] = available;
    }
    if (_results.length < NeteaseTrackSource.values.length) {
      Future.microtask(_detect);
    }
  }

  @override
  void dispose() {
    if (!_abort.isCompleted) _abort.complete();
    super.dispose();
  }

  Future<void> _detect() async {
    if (!_current) return;
    final revision = ++_revision;
    var cursor = 0;
    final choices = NeteaseTrackSource.values
        .where((source) => !_results.containsKey(source))
        .toList(growable: false);
    Future<void> worker() async {
      while (_current && revision == _revision && cursor < choices.length) {
        final source = choices[cursor++];
        var available = false;
        var completed = false;
        try {
          bool current() => _current && revision == _revision;
          if (_roomId == null) {
            available = await ref.read(neteaseSourceAvailabilityProvider)(
              widget.track,
              source,
              current,
              _abort.future,
            );
          } else {
            final track = await resolveNeteaseRoomPlayback(
              ref,
              widget.track,
              ref.read(platformQualityProvider).preferred,
              limited: _limited,
              onlySource: source,
              allowPreview: false,
              current: current,
              abort: _abort.future,
            );
            available = track.isPlayable && !track.isPreview;
          }
          completed = true;
        } catch (_) {
          /* Transient errors remain retryable, never advertised as supported. */
        }
        if (_current && revision == _revision) {
          if (completed) _cache.write(_cacheKey(source), available);
          setState(() => _results[source] = available);
        }
      }
    }

    await Future.wait([worker(), worker()]);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(platformAccountProvider.select((state) => state.value?.ownerId));
    ref.watch(neteaseMusicRepositoryProvider);
    ref.watch(retainedKugouScopeProvider);
    ref.watch(platformQualityProvider.select((state) => state.preferred));
    ref.watch(neteaseFallbackEnabledProvider);
    if (_roomId != null) ref.watch(neteaseTogetherLimitedProvider);
    if (!_current) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Text('账号已变化，请关闭后重新打开音乐来源'),
      );
    }
    final selected =
        widget.room?.roomSourceFor(widget.track.platformSongId) ??
        ref.watch(neteaseTrackSourcesProvider)[widget.track.id] ??
        NeteaseTrackSource.automatic;
    final scheme = Theme.of(context).colorScheme;
    final detecting = _results.length < NeteaseTrackSource.values.length;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * .8,
      ),
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 18, 12, 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text(
                  '选择音乐来源',
                  style: TextStyle(
                    fontSize: MusicTypography.sectionTitleSize,
                    fontWeight: MusicTypography.titleWeight,
                  ),
                ),
                subtitle: Text(
                  widget.track.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (_roomId != null)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text('选择后，房间好友也会优先尝试此音源。'),
                ),
              for (final source in NeteaseTrackSource.values)
                ListTile(
                  key: ValueKey('song-source-${source.name}'),
                  enabled: _current && _results[source] == true,
                  title: Text(
                    source.label,
                    style: TextStyle(
                      color: _results[source] == true
                          ? scheme.onSurface
                          : scheme.onSurfaceVariant,
                    ),
                  ),
                  subtitle: Text(
                    source == NeteaseTrackSource.automatic
                        ? '保留自动补源'
                        : !_results.containsKey(source)
                        ? '正在检测完整音频…'
                        : _results[source] == true
                        ? '可用 · 同一录音完整音频'
                        : '暂不可用或未找到同一录音，可重新检测',
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                  trailing: !_results.containsKey(source)
                      ? BetaActivityIndicator(
                          radius: 8,
                          color: scheme.onSurfaceVariant,
                        )
                      : selected == source
                      ? const Icon(CupertinoIcons.check_mark, size: 18)
                      : null,
                  onTap: _current && _results[source] == true
                      ? () => Navigator.pop(context, source)
                      : null,
                ),
              const SizedBox(height: 12),
              BetaGlassButton(
                onPressed: detecting ? null : _detect,
                loading: detecting,
                child: const Text('重新检测'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
