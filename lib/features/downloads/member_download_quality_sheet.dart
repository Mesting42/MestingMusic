import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/platform/windows_desktop.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../shared/models/track.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/liquid_glass_sheet.dart';
import '../music_platform/domain/platform_audio_quality.dart';
import '../music_platform/music_platform_providers.dart';
import '../music_platform/platform_backend_providers.dart';
import '../music_platform/netease/netease_fallback.dart';
import '../music_platform/netease/netease_track_sources.dart';
import '../music_platform/netease/netease_music_repository.dart';
import 'download_picker_results.dart';
import 'netease_download_options.dart';

/// Account/credential-scoped URL metadata discovery. Closing the sheet aborts
/// outstanding probes; no signed URL is cached in a durable task or preference.
final memberDownloadQualitiesProvider = FutureProvider.autoDispose
    .family<Set<PlatformAudioQuality>, Track>((ref, track) async {
      final account = await ref.watch(platformAccountProvider.future);
      if (account == null) return {};
      final music = ref.watch(neteaseMusicRepositoryProvider);
      final abort = Completer<void>();
      ref.onDispose(() {
        if (!abort.isCompleted) abort.complete();
      });
      bool current() =>
          ref.mounted &&
          !abort.isCompleted &&
          ref.read(platformAccountProvider).value?.ownerId == account.ownerId &&
          ref.read(platformAccountProvider).value?.token == account.token;
      final catalog = await music.playbackCatalog(
        track,
        abortTrigger: abort.future,
      );
      if (!current()) return {};
      return verifiedNeteaseDownloadQualities(
        track: catalog,
        current: current,
        request: (quality) => music.call('/song/download/url/v1', {
          'id': NeteaseMusicRepository.songId(track.id),
          'level': quality.neteaseLevel,
        }, abort.future),
      );
    });

/// Members confirm a preselected verified official tier, with an explicit
/// independent source override. Nonmembers retain the pre-existing sheet.
class MemberDownloadQualitySheet extends ConsumerStatefulWidget {
  const MemberDownloadQualitySheet({
    required this.tracks,
    this.accountScope,
    super.key,
  });
  final List<Track> tracks;
  final Object? accountScope;
  @override
  ConsumerState<MemberDownloadQualitySheet> createState() =>
      _MemberDownloadQualitySheetState();
}

class _MemberDownloadQualitySheetState
    extends ConsumerState<MemberDownloadQualitySheet> {
  late final _cache = ref.read(downloadPickerResultsProvider);
  late final _key = downloadPickerKey(
    widget.tracks,
    widget.accountScope ?? ref.read(platformAccountProvider).value,
    official: true,
  );
  Set<PlatformAudioQuality>? _initialOptions;
  late Future<Set<PlatformAudioQuality>> _options;
  NeteaseTrackSource _source = NeteaseTrackSource.official;
  PlatformAudioQuality? _selected;

  @override
  void initState() {
    super.initState();
    final cached = _initialOptions = _cache.read(_key);
    _options = cached == null ? _load() : Future.value(cached);
  }

  Future<Set<PlatformAudioQuality>> _load() async {
    Set<PlatformAudioQuality>? common;
    // Process songs sequentially: the per-song reader already allows three
    // concurrent probes. Batch selection remains the supported intersection.
    for (final track in widget.tracks) {
      if (!mounted) return {};
      final provider = memberDownloadQualitiesProvider(track);
      final subscription = ref.listenManual(provider, (_, _) {});
      try {
        final qualities = await ref.read(provider.future);
        common = common == null
            ? {...qualities}
            : common.intersection(qualities);
      } finally {
        subscription.close();
      }
    }
    final result = Set<PlatformAudioQuality>.unmodifiable(common ?? {});
    // A transient official-probe failure may also produce an empty result.
    if (mounted && result.isNotEmpty) _cache.write(_key, result);
    return result;
  }

  Future<void> _chooseSource() async {
    final selected = await showLiquidGlassBottomSheet<NeteaseTrackSource>(
      context: context,
      barrierColor: isWindowsDesktop ? Colors.transparent : null,
      useRootNavigator: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('选择下载音源', style: Theme.of(sheet).textTheme.titleLarge),
              for (final source in NeteaseTrackSource.values.where(
                (source) =>
                    source == NeteaseTrackSource.official ||
                    source.adapter != null,
              ))
                ListTile(
                  key: ValueKey('member-download-source-${source.name}'),
                  title: Text(source.label),
                  subtitle: Text(
                    source == NeteaseTrackSource.official
                        ? '按当前歌曲与网易云账号下载权限核验'
                        : '下载时核验同曲、完整音频及所选音质',
                  ),
                  trailing: source == _source ? const Icon(Icons.check) : null,
                  onTap: () => Navigator.pop(sheet, source),
                ),
              TextButton(
                onPressed: () => Navigator.pop(sheet),
                child: const Text('取消'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || selected == null || selected == _source) return;
    setState(() {
      _source = selected;
      _selected = null;
    });
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<Set<PlatformAudioQuality>>(
    key: ObjectKey(_options),
    future: _options,
    initialData: _initialOptions,
    builder: (context, snapshot) {
      final official = _source == NeteaseTrackSource.official;
      final loading =
          official &&
          !snapshot.hasData &&
          snapshot.connectionState != ConnectionState.done;
      final choices = official
          ? snapshot.data ?? <PlatformAudioQuality>{}
          : PlatformAudioQuality.values.take(4).toSet();
      final order = neteaseDownloadPreference.where(choices.contains).toList();
      final selected = choices.contains(_selected)
          ? _selected
          : order.firstOrNull;
      return SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * .8,
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('选择下载音质', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 8),
                Text(
                  widget.tracks.length == 1
                      ? widget.tracks.single.title
                      : '${widget.tracks.length} 首歌曲 · 共同支持的音质',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 12),
                BetaGlassButton(
                  key: const ValueKey('member-download-source'),
                  onPressed: ref.watch(neteaseFallbackEnabledProvider)
                      ? _chooseSource
                      : null,
                  child: Text('下载音源：${_source.label}'),
                ),
                const SizedBox(height: 12),
                if (loading)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(
                      child: BetaActivityIndicator(label: '正在核验官方可下载音质'),
                    ),
                  )
                else ...[
                  // Keep confirmation reachable even with all tiers and large
                  // text. Only the choices scroll; source and commit stay fixed.
                  Flexible(
                    fit: FlexFit.loose,
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (order.isEmpty) ...[
                            const Text('暂未确认可下载的官方音质，可重试或选择其他下载音源。'),
                            TextButton(
                              onPressed: () {
                                for (final track in widget.tracks) {
                                  ref.invalidate(
                                    memberDownloadQualitiesProvider(track),
                                  );
                                }
                                setState(() {
                                  _cache.remove(_key);
                                  _initialOptions = null;
                                  _selected = null;
                                  _options = _load();
                                });
                              },
                              child: const Text('重新核验'),
                            ),
                          ],
                          for (final quality in order)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: BetaGlassButton(
                                key: ValueKey(
                                  'member-download-quality-${quality.code}',
                                ),
                                onPressed: () =>
                                    setState(() => _selected = quality),
                                child: Row(
                                  children: [
                                    Icon(
                                      selected == quality
                                          ? Icons.radio_button_checked
                                          : Icons.radio_button_off,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(child: Text(quality.neteaseLabel)),
                                    if (official && quality == order.first)
                                      const Text(
                                        '最高可下载',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    official
                        ? '已按网易云官方账号与当前歌曲核验；下载时再次确认权限和完整音频。'
                        : '这是独立的下载音源选择，不会改变当前播放音源；不支持的音质不会静默降档。',
                  ),
                  const SizedBox(height: 16),
                  BetaGlassButton(
                    key: const ValueKey('member-download-confirm'),
                    onPressed: selected == null
                        ? null
                        : () => Navigator.pop(
                            context,
                            AudioDownloadSelection(selected, source: _source),
                          ),
                    child: Text(
                      selected == null
                          ? '暂无可下载音质'
                          : '下载 · ${selected.neteaseLabel}',
                    ),
                  ),
                ],
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
