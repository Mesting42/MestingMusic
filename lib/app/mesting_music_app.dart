import '../features/kugou_together/kugou_friend_listen_controller.dart';
import '../features/themes/theme_pack/theme_pack.dart';
import '../features/themes/theme_pack/theme_pack_host.dart';
import '../features/music_platform/default_playback_quality.dart';
import '../core/audio/playback_preferences.dart';
import '../features/kugou_together/together_controller.dart';
import '../features/music_platform/qishui/qishui_effects.dart';
import '../features/music_platform/qishui/qishui_history_providers.dart';
import '../features/music_platform/qishui/qishui_listening_binding.dart';
import '../features/music_platform/qishui/qishui_providers.dart';
import '../features/music_platform/qishui/qishui_download_playback.dart';
import '../features/music_platform/qishui/qishui_playback_recovery.dart';
import '../features/downloads/audio_downloads.dart';
import '../features/downloads/downloaded_playback.dart';
import '../shared/widgets/beta_scroll_behavior.dart';
import '../shared/widgets/beta_control_scope.dart';
import '../features/music_platform/domain/platform_session.dart';
import '../features/music_platform/netease/netease_fallback.dart';
import '../features/music_platform/netease/netease_playback_options.dart';
import '../features/music_platform/netease/netease_track_sources.dart';
import '../features/music_platform/retained_kugou_scope.dart';
import '../features/music_platform/domain/platform_audio_quality.dart';
import '../features/downloads/download_source_coordinator.dart';
import '../features/music_platform/netease/netease_listening_reporter.dart';
import '../features/music_platform/netease/together/netease_together_controller.dart';
import 'dart:async';
import '../core/haptics/app_haptics.dart';
import '../features/notifications/notification_coordinator.dart';

import 'package:flutter/material.dart';
import '../features/music_platform/presentation/song_list_tools_host.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/themes/app_theme.dart';
import '../features/themes/music_application_theme.dart';
import '../features/themes/theme_controller.dart';
import '../features/themes/glass_rendering_mode.dart';
import '../features/auth/presentation/first_launch_auth_coordinator.dart';
import '../features/auth/beta_entry_back_state.dart';
import '../features/legal/presentation/disclaimer_dialog.dart';
import '../features/lyrics/presentation/lyrics_overlay_coordinator.dart';
import '../features/app_update/presentation/app_update_coordinator.dart';
import '../core/audio/playback_providers.dart';
import '../core/audio/mesting_audio_handler.dart' show PlaybackCandidatePolicy;
import '../core/audio/music_equalizer_providers.dart';
import '../core/platform/distribution_channel.dart';
import '../features/music_platform/data/embedded_kugou_music_source.dart';
import '../features/music_platform/data/music_platform_api.dart';
import '../features/music_platform/music_platform_providers.dart';
import '../features/music_platform/cross_platform_music_scope.dart';
import '../features/music_platform/platform_quality_providers.dart';
import '../features/music_platform/platform_recommendation_providers.dart';
import '../features/music_platform/listening_sync/listening_sync_providers.dart';
import '../features/audiobooks/audiobook_repository.dart';
import '../features/audiobooks/audiobook_models.dart';
import '../features/audiobooks/audiobook_playback.dart';
import '../shared/models/track.dart';
import '../core/persistence/playback_persistence_controller.dart';
import '../core/database/app_database.dart' show legacyLibraryOwnerId;
import '../features/library/library_providers.dart';
import '../features/recommendation/recommendation_providers.dart';
import '../features/search/search_providers.dart';
import 'router/app_router.dart';
import 'system_back_coordinator.dart';
import '../features/themes/personal_style.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Fire on first mount as well as switches; a guest may never emit a login
/// change, but still needs a playback owner for durable daily listening data.
final playbackOwnerBindingProvider = Provider<void>((ref) {
  final persistence = ref.watch(playbackPersistenceControllerProvider);
  final accounts = ref.read(platformAccountProvider.notifier);
  Future<void> activate(PlatformSession? account) =>
      persistence.activateOwner(account?.ownerId ?? legacyLibraryOwnerId);
  accounts.preparePlatformSwitch = (ownerId) =>
      persistence.preparePlatformSwitch(ownerId);
  accounts.restorePlaybackAfterSwitch = activate;
  ref.onDispose(() {
    accounts.preparePlatformSwitch = null;
    accounts.restorePlaybackAfterSwitch = null;
  });
  ref.listen(platformAccountProvider, (previous, next) {
    // A slow credential read can now finish after the routed app is mounted.
    // Only a settled account may select a playback snapshot. A legitimate
    // guest still activates once AsyncData(null) arrives.
    if (next.isLoading || next.hasError) return;
    // Use the identity that was just published. A derived owner provider
    // may still hold its previous value during this notification.
    if (previous is AsyncData<PlatformSession?> &&
        previous.value?.ownerId == next.value?.ownerId) {
      return;
    }
    unawaited(activate(next.value));
  }, fireImmediately: true);
});

class MestingMusicApp extends ConsumerWidget {
  const MestingMusicApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(glassHapticsBindingProvider);
    final musicTheme = ref.watch(effectiveMusicThemeProvider);
    final audioHandler = ref.read(audioHandlerProvider);
    audioHandler.configurePlaybackPreferences(
      ref.watch(playbackPreferencesProvider),
    );
    audioHandler.configureSynchronizedPlayback(() {
      final platform = ref.read(platformAccountProvider).value?.platform;
      if (platform == MusicPlatform.netease) {
        return ref.read(neteaseTogetherControllerProvider)?.active ?? false;
      }
      if (platform == MusicPlatform.kugou) {
        return ref.read(togetherControllerProvider).active ||
            ref.read(kugouFriendListenControllerProvider)?.room != null;
      }
      return false;
    });
    if (DistributionChannel.isBeta) {
      final source = ref.watch(kugouMusicSourceProvider);
      PlatformAudioQuality requestedQualityFor(Track track) {
        final quality = ref.read(platformQualityProvider);
        return quality.switching && quality.switchingTrackId == track.id
            ? quality.preferred
            : preferredPlaybackQuality(
                ref.read(defaultPlaybackQualityProvider),
                track.source,
              );
      }

      Future<Track> resolveTrack(
        Track track,
        bool Function() current, {
        required bool speculative,
      }) async {
        final requestedQuality = requestedQualityFor(track);
        // Soda's decoded temporary file belongs to a specific credential.
        // A restored media item must revalidate the active official account.
        if (track.hasLocalAudio && track.source != TrackSource.qishui) {
          return track;
        }
        if (track.source == TrackSource.netease ||
            track.source == TrackSource.kugou) {
          final identity = await ref.read(platformAccountProvider.future);
          if (identity?.platform != MusicPlatform.qishui &&
              (identity?.platform.name ?? 'kugou') != track.source.name) {
            final quality = ref.read(platformQualityProvider);
            return resolveSupplementaryMusic(
              ref,
              track,
              requestedQuality,
              requireQuality:
                  quality.switching && quality.switchingTrackId == track.id,
            );
          }
        }
        if (track.source == TrackSource.qishui) {
          final identity = await ref.read(platformAccountProvider.future);
          if (identity == null || identity.platform != MusicPlatform.qishui) {
            throw const MusicPlatformException('请先切换到汽水账号播放这首歌');
          }
          final quality = ref.read(platformQualityProvider);
          final downloads = track.hasLocalAudio
              ? ref.read(audioDownloadManagerProvider)
              : null;
          return resolveQishuiPlaybackSource(
            track: track,
            owner: identity.ownerId,
            downloads: downloads?.tasks ?? const [],
            restoringDownloads: downloads?.restoring ?? false,
            official: () => ref
                .read(qishuiRepositoryProvider)
                .resolve(
                  track,
                  quality: requestedQuality,
                  requireQuality:
                      quality.switching && quality.switchingTrackId == track.id,
                  stillCurrent: current,
                  allowEncryptedPreparation: !speculative,
                ),
          );
        }
        if (track.source == TrackSource.netease) {
          final identity = await ref.read(platformAccountProvider.future);
          if (identity?.platform != MusicPlatform.netease) {
            throw const MusicPlatformException('请先切换到网易云账号播放这首歌');
          }
          return resolveNeteasePlayback(
            ref,
            track,
            requestedQuality,
            requireQuality:
                ref.read(platformQualityProvider).switching &&
                ref.read(platformQualityProvider).switchingTrackId == track.id,
            ownerCurrent: current,
          );
        }
        if (source is! EmbeddedKugouMusicSource ||
            track.source != TrackSource.kugou) {
          return track;
        }
        final activeKugou = await ref.read(platformAccountProvider.future);
        if (activeKugou != null &&
            activeKugou.platform != MusicPlatform.kugou) {
          throw const MusicPlatformException('请先切换到酷狗账号播放这首歌');
        }
        // Playback restored from disk must use the current platform account,
        // rather than a signed URL left over from a previous login/session.
        if (bookIdentity(track) != null) {
          return ref.read(audiobookRepositoryProvider).resolve(track);
        }
        final roomTrack = await ref
            .read(togetherControllerProvider)
            .resolveRoomTrack(track);
        if (roomTrack != null) return roomTrack;
        final resolved = await source.resolveTrack(
          track,
          quality: requestedQuality,
          requireRequestedQuality:
              ref.read(platformQualityProvider).switching &&
              ref.read(platformQualityProvider).switchingTrackId == track.id,
        );
        if (!resolved.isPlayable) {
          throw MusicPlatformException(resolved.availabilityMessage);
        }
        return resolved;
      }

      audioHandler.configureTrackPlaybackResolver(
        (track) {
          final intent = audioHandler.transportRevision;
          return resolveTrack(
            track,
            () => audioHandler.transportRevision == intent,
            speculative: false,
          );
        },
        ownedResolver: resolveTrack,
        localResolver: (track, current) => ref
            .read(downloadedPlaybackResolverProvider)
            .resolve(track, current: current),
        sourceScope: (track) {
          final identity = ref.read(platformAccountProvider).value;
          final quality = ref.read(platformQualityProvider);
          return (
            ref.read(downloadedPlaybackResolverProvider).revision,
            identity?.ownerId,
            identity?.token,
            requestedQualityFor(track),
            quality.switching && quality.switchingTrackId == track.id,
            track.source == TrackSource.netease
                ? (
                    ref.read(neteaseTrackSourcesProvider)[track.id],
                    ref.read(neteasePlaybackOptionsProvider),
                    ref.read(neteaseFallbackEnabledProvider),
                  )
                : null,
            ref.read(retainedKugouScopeProvider),
            ref.read(retainedNeteaseEpochProvider),
          );
        },
        skipUnplayableTrack: qishuiCanSkipPlaybackFailure,
        candidatePolicy: (track) {
          if (track.source != TrackSource.netease ||
              track.hasLocalAudio ||
              ref.read(platformAccountProvider).value?.platform !=
                  MusicPlatform.netease) {
            return null;
          }
          final selected =
              ref.read(neteaseTrackSourcesProvider)[track.id] ??
              NeteaseTrackSource.automatic;
          final preferred = requestedQualityFor(track);
          final quality = ref.read(platformQualityProvider);
          final strict =
              quality.switching && quality.switchingTrackId == track.id;
          final automatic = selected == NeteaseTrackSource.automatic;
          return PlaybackCandidatePolicy(
            manualLabel: automatic ? null : selected.label,
            refresh: (failed, current) => resolveNeteasePlayback(
              ref,
              track,
              preferred,
              requireQuality: strict,
              ownerCurrent: current,
              refreshSource: failed,
            ),
            next: automatic && ref.read(neteaseFallbackEnabledProvider)
                ? (excluded, current) => resolveNeteasePlayback(
                    ref,
                    track,
                    preferred,
                    requireQuality: strict,
                    ownerCurrent: current,
                    excludedPlaybackAdapters: excluded,
                  )
                : null,
          );
        },
        rejectCachedSource: (track) {
          if (track.source == TrackSource.netease) {
            ref.read(neteaseFallbackResolverProvider).rejectCachedUrl(track);
          }
        },
        cancelResolution: () =>
            ref.read(neteasePlaybackRequestsProvider).cancel(),
      );
    }
    if (DistributionChannel.isBeta) {
      ref.watch(qishuiEffectsProvider);
      ref.watch(qishuiHistorySyncProvider);
      ref.watch(qishuiListeningSyncProvider);
      ref.watch(musicEqualizerProvider);
      ref.watch(platformRecommendationBindingProvider);
      ref.watch(audiobookProgressBindingProvider);
      ref.watch(platformListeningSyncProvider);
      ref.watch(neteaseListeningReporterProvider);
      ref.watch(neteaseTogetherControllerProvider);
    }
    final radioController = DistributionChannel.isBeta
        ? null
        : ref.watch(endlessRadioControllerProvider);
    final playbackPersistence = ref.read(playbackPersistenceControllerProvider);
    playbackPersistence.configureLibrarySynchronizer((ownerId) {
      final repository = ref.read(libraryRepositoryProvider);
      if (repository.ownerId != ownerId) return Future.value(false);
      return repository.synchronize();
    });
    if (radioController != null) {
      audioHandler.configureRadioTrackLoader(radioController.loadMore);
    }
    // Start secure local account restoration with the app rather than waiting
    // until the user opens the profile tab or side panel.
    ref.watch(playbackOwnerBindingProvider);
    if (!DistributionChannel.isBeta) {
      ref.listen(hotMusicControllerProvider, (previous, next) {
        next.whenData((snapshot) {
          audioHandler.updateOnlineFallbackTracks(
            snapshot.recommendationTracks,
          );
          unawaited(audioHandler.prefetchRadioTracks());
        });
      });
    }
    if (!DistributionChannel.isBeta) {
      ref.listen(favoriteTracksProvider, (previous, next) {
        if (next.hasValue && previous?.value != next.value) {
          audioHandler.invalidateRadioRecommendations();
          unawaited(audioHandler.prefetchRadioTracks());
        }
      });
    }
    final application = MaterialApp.router(
      // Native Cupertino pickers use these delegates too; the product is
      // Chinese even when Android's current system language is English.
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: DistributionChannel.isBeta ? 'Mesting Music' : 'Mesting 音乐',
      debugShowCheckedModeBanner: false,
      scrollBehavior: DistributionChannel.isBeta
          ? const BetaScrollBehavior()
          : null,
      theme: applyAppThemePack(
        applyPersonalPalette(
          buildMestingTheme(musicTheme),
          ref.watch(personalStyleProvider),
        ),
        ref.watch(appThemePackProvider),
      ),
      routerConfig: appRouter,
      builder: (context, child) {
        final themed = MusicApplicationTheme(
          data: Theme.of(context),
          child: ThemePackHost(
            child: SystemBackCoordinator(
              // Entry is above Router and owns Back while its overlay is visible.
              canPop: () =>
                  ref.read(betaEntryBackStateProvider).canHandlePop ??
                  appRouter.canPop(),
              navigationChanges: appRouter.routerDelegate,
              child: FirstLaunchDisclaimerCoordinator(
                child: FirstLaunchAuthCoordinator(
                  betaBackDispatcher: appRouter.backButtonDispatcher,
                  onBetaLogout: () => appRouter.go('/music/recommend'),
                  child: AppUpdateCoordinator(
                    navigatorKey: appRootNavigatorKey,
                    child: DownloadSourceCoordinator(
                      navigatorKey: appRootNavigatorKey,
                      enabled: DistributionChannel.isBeta,
                      child: LyricsOverlayCoordinator(
                        child: SongListToolsHost(
                          child: DistributionChannel.isBeta
                              ? MusicNotificationCoordinator(
                                  child: child ?? const SizedBox.shrink(),
                                )
                              : child ?? const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        return DistributionChannel.isBeta
            ? GlassMotionPreferences(child: themed)
            : themed;
      },
    );
    final presentation = BetaControlScope(
      apple: DistributionChannel.isBeta && !ref.watch(qishuiNavigationProvider),
      child: GlassRenderingPreferences(child: application),
    );
    return DistributionChannel.isBeta
        ? LiquidGlassWidgets.wrap(
            brightnessResolver: Theme.maybeBrightnessOf,
            // User-selected full glass must keep its optical quality. The
            // performance mode selects its material explicitly at each surface.
            adaptiveQuality: false,
            child: presentation,
          )
        : presentation;
  }
}
