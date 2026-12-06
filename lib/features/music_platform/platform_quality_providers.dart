import 'qishui/qishui_providers.dart';
import 'platform_backend_providers.dart';
import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';
import '../../core/persistence/app_preferences.dart';
import '../../core/platform/windows_desktop.dart';
import 'domain/platform_audio_quality.dart';
import 'netease/together/netease_together_rights.dart';
import 'data/platform_quality_catalog.dart';
import 'music_platform_providers.dart';
import 'data/music_platform_api.dart';
import 'netease/netease_fallback.dart';
import 'data/platform_playback_resolver.dart';
import 'data/playback_quality_catalog.dart';
import '../../shared/models/track.dart';
import 'retained_kugou_scope.dart';
import 'cross_platform_music_scope.dart';
import 'domain/platform_session.dart';

/// Only successful provider states are retained. Each state still watches the
/// account future, so logout/login/token replacement invalidates its catalog.
/// A small FIFO bounds memory without persisting stale server capabilities.
final _qualityRetentionsProvider = Provider((ref) {
  final retentions = _QualityRetentions();
  ref.onDispose(retentions.clear);
  return retentions;
});

class _QualityRetentions {
  final _releases = <String, void Function()>{};
  void retain(String id, void Function() release) {
    _releases.remove(id)?.call();
    _releases[id] = release;
    while (_releases.length > 64) {
      _releases.remove(_releases.keys.first)?.call();
    }
  }

  void forget(String id, void Function() release) {
    if (identical(_releases[id], release)) _releases.remove(id);
  }

  void clear() {
    final releases = _releases.values.toList();
    _releases.clear();
    for (final release in releases) {
      release();
    }
  }
}

final platformSongQualitiesProvider = FutureProvider.autoDispose
    .family<Set<PlatformAudioQuality>, String>((ref, id) async {
      final session = await ref.watch(platformAccountProvider.future);
      if (id.startsWith('qishui_')) {
        return ref.watch(qishuiRepositoryProvider).qualities(id);
      }
      if (id.startsWith('netease_')) {
        final music = session?.platform == MusicPlatform.netease
            ? ref.watch(neteaseMusicRepositoryProvider)
            : await ref.watch(supplementaryNeteaseMusicProvider.future);
        if (!isWindowsDesktop) return music.qualities(id);
        final result = await music.playbackQualities(id);
        // A same-song source replacement changes the Track instance. Retain
        // resource metadata independently from the signed audio address.
        if (ref.mounted && result.isNotEmpty) {
          final retention = ref.read(_qualityRetentionsProvider);
          final close = ref.keepAlive().close;
          final expiry = Timer(const Duration(minutes: 2), close);
          retention.retain(id, close);
          ref.onDispose(() {
            expiry.cancel();
            retention.forget(id, close);
          });
        }
        return result;
      }
      // Song provenance, rather than the page's selected platform, owns the
      // quality request. Fusion must never send the current platform's jar to
      // another source or silently switch the library owner.
      final supplementary = session?.platform == MusicPlatform.netease;
      final api = supplementary
          ? await ref.watch(supplementaryKugouApiProvider.future)
          : ref.watch(musicPlatformApiProvider);
      final payload = await api.get(
        '/audio',
        query: {'hash': id.substring('kugou_'.length)},
        expectedSession: supplementary ? api.session : session,
      );
      final result = PlatformQualityCatalog.parse(payload);
      if (ref.mounted) {
        final retained = ref.read(_qualityRetentionsProvider);
        final release = ref.keepAlive().close;
        retained.retain(id, release);
        ref.onDispose(() => retained.forget(id, release));
      }
      return result;
    }, retry: (_, _) => null);

/// The active recording and transport are part of this provider's key. Login,
/// retained-account replacement and source changes invalidate all pending work.
final platformPlaybackQualitiesProvider = FutureProvider.autoDispose
    .family<VerifiedPlaybackQualities, Track>((ref, track) async {
      final owner = await ref.watch(platformAccountProvider.future);
      final origin = playbackAudioOrigin(track);
      // Only the retained Concept adapter depends on the other saved login.
      // Official/direct playback must not initiate unrelated secure-store IO.
      final usesRetained = origin?.adapter == '酷狗概念版账号';
      final retained = usesRetained
          ? ref.watch(retainedKugouSessionProvider)
          : null;
      var cancelled = false;
      final abort = Completer<void>();
      void cancel() {
        cancelled = true;
        if (!abort.isCompleted) abort.complete();
      }

      ref.onDispose(cancel);
      bool current() =>
          !cancelled &&
          ref.mounted &&
          ref.read(platformAccountProvider).value?.ownerId == owner?.ownerId &&
          ref.read(platformAccountProvider).value?.token == owner?.token &&
          (!usesRetained ||
              ref.read(retainedKugouSessionProvider)?.token == retained?.token);
      final fallback =
          track.source == TrackSource.netease &&
              origin != null &&
              !origin.isNetease &&
              origin.recordingId.isNotEmpty
          ? ref.watch(neteaseFallbackResolverProvider)
          : null;
      final foreignNetease =
          track.source == TrackSource.netease &&
          owner?.platform != MusicPlatform.netease;
      final foreignKugou =
          track.source == TrackSource.kugou &&
          owner?.platform == MusicPlatform.netease;
      final music = foreignNetease
          ? await ref.watch(supplementaryNeteaseMusicProvider.future)
          : ref.watch(neteaseMusicRepositoryProvider);
      final api = foreignKugou
          ? await ref.watch(supplementaryKugouApiProvider.future)
          : ref.watch(musicPlatformApiProvider);
      Future<Track?> resolveTier(
        PlatformAudioQuality tier,
        Future<void> abortTrigger,
        bool Function() valid,
      ) async {
        if (!valid() || origin == null) return null;
        if (origin.adapter == AudioOrigin.qishui) {
          return ref
              .read(qishuiRepositoryProvider)
              .resolve(track, quality: tier, abortTrigger: abortTrigger);
        }
        if (origin.isNetease) {
          return music.resolve(
            track,
            tier,
            requireQuality: true,
            abortTrigger: abortTrigger,
          );
        }
        if (origin.adapter == AudioOrigin.kugou) {
          return PlatformPlaybackResolver(api).resolve(
            track,
            quality: tier,
            requireRequestedQuality: true,
            abortTrigger: abortTrigger,
          );
        }
        return fallback?.resolve(
          track.copyWith(playbackQuality: tier.code),
          current: valid,
          requiredQuality: tier.code,
          onlySource: origin.adapter,
          requiredRecordingId: origin.recordingId,
          abortTrigger: abortTrigger,
        );
      }

      // Desktop menus show catalogue metadata without waiting for media
      // verification. The NetEase menu can warm two slow resource addresses.
      final deferred =
          isWindowsDesktop &&
          (origin?.isNetease == true || origin?.adapter == AudioOrigin.kugou);
      final timer = deferred
          ? null
          : Timer(const Duration(seconds: 35), () {
              if (!abort.isCompleted) abort.complete();
            });
      try {
        Iterable<PlatformAudioQuality> candidates = const [];
        if (origin?.isNetease == true ||
            origin?.adapter == AudioOrigin.kugou ||
            origin?.adapter == AudioOrigin.qishui) {
          try {
            final metadata = ref.watch(
              platformSongQualitiesProvider(track.id).future,
            );
            candidates = deferred
                ? await metadata.timeout(const Duration(seconds: 5))
                : await metadata;
          } on Object {
            if (!deferred || origin?.isNetease != true) rethrow;
            // Leave common tiers selectable even when resource metadata is
            // late. The selected exact stream is still checked below.
            candidates = const [
              PlatformAudioQuality.standard,
              PlatformAudioQuality.high,
              PlatformAudioQuality.lossless,
            ];
          }
        } else if (origin != null &&
            origin.recordingId.isNotEmpty &&
            fallback != null) {
          candidates = PlatformAudioQuality.values.where(
            (tier) => !tier.neteaseOnly,
          );
        }
        final values = await verifyPlaybackQualities(
          track: track,
          candidates: deferred ? const [] : candidates,
          current: current,
          resolve: (tier) => resolveTier(
            tier,
            abort.future,
            () => current() && !abort.isCompleted,
          ),
        );
        if (!current()) {
          throw const MusicPlatformException('歌曲、音源或账号已变化，请重新打开音质选择');
        }
        // The selected row returns after the dialog closes. A Windows master
        // may still be staging; an account identity change revokes the lease.
        final lease = ref.keepAlive();
        Timer? expiry;
        void armExpiry() {
          expiry?.cancel();
          expiry = Timer(Duration(seconds: deferred ? 120 : 45), lease.close);
        }

        armExpiry();
        ref.onCancel(armExpiry);
        ref.onResume(() => expiry?.cancel());
        ref.onDispose(() => expiry?.cancel());
        final catalog = VerifiedPlaybackQualities(
          track,
          values,
          current: current,
          verifyOnSelection: deferred,
          reloadTier: (tier, valid) async {
            // Preflight's cancellation signal is already complete. Give the
            // one selected tier its own bounded, account-bound request.
            final reloadAbort = Completer<void>();
            try {
              return await resolveTier(
                tier,
                reloadAbort.future,
                valid,
              ).timeout(const Duration(seconds: 8));
            } finally {
              reloadAbort.complete();
            }
          },
          candidates: deferred || origin?.isNetease == true
              ? {...candidates, ...values.keys}
              : values.keys,
        );
        if (deferred && origin?.isNetease == true) {
          catalog.warmSelection(const [
            PlatformAudioQuality.vivid,
            PlatformAudioQuality.jyMaster,
          ]);
        }
        return catalog;
      } finally {
        timer?.cancel();
        if (!abort.isCompleted) abort.complete();
      }
    }, retry: (_, _) => null);

class PlatformQualityState {
  const PlatformQualityState(
    this.preferred, {
    this.switching = false,
    this.switchingTrackId,
    this.roomLimited = false,
  });
  final bool roomLimited;
  final PlatformAudioQuality preferred;
  final bool switching;
  final String? switchingTrackId;
}

/// Preferences and operation state are shared across every player appearance.
/// The audio handler owns source replacement and stale-command protection.
class PlatformQualityController extends Notifier<PlatformQualityState> {
  static const preferenceKey = 'beta_platform_audio_quality';
  String get _key => ref.read(usesQishuiProvider)
      ? '${preferenceKey}_qishui'
      : ref.read(usesNeteaseProvider)
      ? '${preferenceKey}_netease'
      : preferenceKey;
  @override
  PlatformQualityState build() {
    // Rebuild even when switching between two users of the same platform, so
    // an old in-flight quality change cannot leave the new account busy.
    ref.watch(
      platformAccountProvider.select((a) => (a.value?.ownerId, a.value?.token)),
    );
    final netease = ref.watch(usesNeteaseProvider);
    final prefs = ref.watch(sharedPreferencesProvider);
    final saved = PlatformAudioQuality.fromCode(
      prefs.getString(
            ref.watch(usesQishuiProvider)
                ? '${preferenceKey}_qishui'
                : netease
                ? '${preferenceKey}_netease'
                : preferenceKey,
          ) ??
          prefs.getString(preferenceKey),
    );
    return PlatformQualityState(
      saved == null || (!netease && saved.neteaseOnly)
          ? PlatformAudioQuality.standard
          : saved,
    );
  }

  Future<bool> select(
    PlatformAudioQuality quality, {
    VerifiedPlaybackQualities? catalog,
  }) async {
    if (state.switching) return false;
    final handler = ref.read(audioHandlerProvider);
    final currentTrack = handler.trackForId(handler.mediaItem.value?.id ?? '');
    final limited =
        currentTrack?.source == TrackSource.netease &&
        ref.read(neteaseTogetherLimitedProvider);
    if (limited && (!togetherFreeQuality(quality) || catalog != null)) {
      throw const MusicPlatformException('一起听房间当前按非会员音质播放');
    }
    if (catalog != null &&
        (!catalog.current() ||
            currentTrack == null ||
            currentTrack.id != catalog.track.id ||
            currentTrack.audioAsset != catalog.track.audioAsset ||
            !catalog.canSelect(quality))) {
      return false;
    }
    final needsWindowsOutputCheck =
        isWindowsDesktop && catalog?.origin?.isNetease == true;
    if (catalog != null &&
        currentTrack?.playbackQuality == quality.code &&
        !needsWindowsOutputCheck) {
      return true;
    }
    final owner = ref.read(platformAccountProvider).value;
    bool ownerCurrent() {
      if (!ref.mounted) return false;
      final active = ref.read(platformAccountProvider).value;
      return active?.ownerId == owner?.ownerId &&
          active?.token == owner?.token &&
          (currentTrack?.source != TrackSource.netease ||
              ref.read(neteaseTogetherLimitedProvider) == limited);
    }

    final preference = _key;
    final previous = state.preferred;
    var saved = previous;
    final operation = PlatformQualityState(
      quality,
      switching: true,
      switchingTrackId: currentTrack?.id ?? ref.read(currentTrackProvider).id,
      roomLimited: limited,
    );
    state = operation;
    try {
      final applied = catalog == null
          ? await handler.refreshCurrentSource()
          : await handler.refreshVerifiedSource(
              (original) async {
                if (!catalog.current() ||
                    original.id != catalog.track.id ||
                    playbackAudioOrigin(original) != catalog.origin) {
                  throw const MusicPlatformException('歌曲、音源或账号已变化，请重新打开音质选择');
                }
                final resolved = await catalog.forSelection(
                  quality,
                  ownerCurrent,
                );
                if (resolved == null) {
                  throw const MusicPlatformException('当前账号与音源暂未提供此歌曲的该档音质');
                }
                return resolved;
              },
              stillCurrent: () => ownerCurrent() && catalog.current(),
              retry: (active) => catalog.retry(quality, active),
            );
      // A cancelled/stale request is not an applied choice. Read the audio owner
      // synchronously: the StreamProvider may still hold the previous item.
      if (!applied ||
          !ownerCurrent() ||
          (catalog != null && !catalog.current())) {
        return false;
      }
      final activeHandler = ref.read(audioHandlerProvider);
      final actual = activeHandler.trackForId(
        activeHandler.mediaItem.value?.id ?? '',
      );
      if (actual?.playbackQuality != quality.code) {
        throw const MusicPlatformException('未能切换到所选音质，已保留原音源');
      }
      if (!limited) {
        await ref
            .read(sharedPreferencesProvider)
            .setString(preference, quality.code);
        saved = quality;
      }
      return true;
    } finally {
      if (ref.mounted && identical(state, operation)) {
        state = PlatformQualityState(saved);
      }
    }
  }
}

final platformQualityProvider =
    NotifierProvider<PlatformQualityController, PlatformQualityState>(
      PlatformQualityController.new,
    );
