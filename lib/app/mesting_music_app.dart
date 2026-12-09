import '../core/cache/playback_disk_storage.dart';
import '../features/music_platform/kugou_official_pcm_providers.dart';
import '../features/kugou_together/kugou_friend_listen_controller.dart';
import '../features/kugou_together/kugou_room_personal_playback.dart';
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
import '../features/music_platform/netease/together/netease_together_rights.dart';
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
import '../core/audio/mesting_audio_handler.dart'
    show PlaybackCandidatePolicy, PlaybackContinuationException;
import '../core/audio/music_equalizer_providers.dart';
import '../core/platform/distribution_channel.dart';
import '../core/platform/windows_desktop.dart';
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
import '../core/persistence/app_preferences.dart';
import '../core/database/app_database.dart' show legacyLibraryOwnerId;
import '../features/library/library_providers.dart';
import '../features/recommendation/recommendation_providers.dart';
import '../features/search/search_providers.dart';
import 'router/app_router.dart';
import 'system_back_coordinator.dart';
import 'windows/desktop_window_chrome.dart';
import '../features/themes/personal_style.dart';
import '../features/music_platform/guest_catalogue.dart';
import '../features/music_platform/guest_platform.dart';
import '../features/music_platform/qishui/qishui_api.dart';
import '../features/auth/beta_account_choice.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

/// Fire on first mount as well as switches; a guest may never emit a login
/// change, but still needs a playback owner for durable daily listening data.
final playbackOwnerBindingProvider = Provider<void>((ref) {
  final persistence = ref.watch(playbackPersistenceControllerProvider);
  final preferences = ref.watch(sharedPreferencesProvider);
  persistence.protectPersonalQueue = (ownerId) =>
      preferences.containsKey(KugouRoomPersonalPlayback.keyFor(ownerId));
  final accounts = ref.read(platformAccountProvider.notifier);
  NeteaseTogetherActivationCheckpoint? suspendedRoom;

  Future<void> activate(PlatformSession? account) async {
    await persistence.activateOwner(
      account?.ownerId ??
          guestPlaybackOwner(
            ref.read(betaAccountChoiceProvider) == BetaAccountChoice.guest
                ? ref.read(guestPlatformProvider)
                : null,
            legacyLibraryOwnerId,
          ),
    );
    // Restore from the stable audio owner. Otherwise a late local checkpoint
    // can replace the room's newer song while the switch finishes.
    if (isWindowsDesktop &&
        ref.mounted &&
        account?.platform == MusicPlatform.netease &&
        ref.read(platformAccountProvider).value?.ownerId == account?.ownerId) {
      final room = ref.read(neteaseTogetherControllerProvider);
      if (room != null) {
        unawaited(room.restoreOnActivation(checkpoint: suspendedRoom));
        suspendedRoom = null;
      }
    }
  }

  accounts.preparePlatformSwitch = (ownerId) {
    final departing = ref.read(platformAccountProvider).value;
    if (isWindowsDesktop &&
        departing?.platform == MusicPlatform.netease &&
        departing?.ownerId != ownerId) {
      // Keep a room clock only for a reversible platform switch in this
      // process. The destination controller verifies the exact credential.
      suspendedRoom =
          ownerId.startsWith('kugou:') || ownerId.startsWith('qishui:')
          ? ref
                .read(neteaseTogetherControllerProvider)
                ?.checkpointForPlatformSwitch()
          : null;
    }
    return persistence.preparePlatformSwitch(ownerId);
  };
  accounts.restorePlaybackAfterSwitch = activate;
  accounts.holdPreparedDecoderRelease = () =>
      ref.read(audioHandlerProvider).holdPreparedDecoderRelease();
  ref.onDispose(() {
    accounts.preparePlatformSwitch = null;
    accounts.restorePlaybackAfterSwitch = null;
    accounts.holdPreparedDecoderRelease = null;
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
    final audioHandler = ref.read(audioHandlerProvider);
    audioHandler.configureDiskStorage(
      ref.watch(playbackDiskStorageProvider),
      () => ref.read(platformAccountProvider).value?.ownerId,
    );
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
      NeteaseTogetherController? roomSourceOwner(Track track) {
        if (track.source != TrackSource.netease ||
            ref.read(platformAccountProvider).value?.platform !=
                MusicPlatform.netease) {
          return null;
        }
        final room = ref.read(neteaseTogetherControllerProvider);
        return room?.sourceRoom == null ? null : room;
      }

      bool explicitlySelectingQuality(
        Track track,
        PlatformQualityState quality,
      ) =>
          quality.switching &&
          quality.switchingTrackId == track.id &&
          (track.source != TrackSource.netease ||
              quality.roomLimited == ref.read(neteaseTogetherLimitedProvider));

      PlatformAudioQuality requestedQualityFor(Track track) {
        final quality = ref.read(platformQualityProvider);
        return explicitlySelectingQuality(track, quality)
            ? quality.preferred
            : preferredPlaybackQuality(
                ref.read(defaultPlaybackQualityProvider),
                track.source,
              );
      }

      audioHandler.configureSynchronizedAddressWarmup(
        () =>
            isWindowsDesktop &&
            ref.read(platformAccountProvider).value?.platform ==
                MusicPlatform.netease &&
            ref.read(neteaseTogetherControllerProvider)?.sourceRoom != null,
        kugouRoom: () =>
            ref.read(platformAccountProvider).value?.platform ==
                MusicPlatform.kugou &&
            ref.read(kugouFriendListenControllerProvider)?.room != null,
        neteasePlayIntent: () =>
            ref.read(neteaseTogetherControllerProvider)?.playingIntent,
      );

      Future<Track> resolveTrack(
        Track track,
        bool Function() current, {
        required bool speculative,
        bool officialPreparation = false,
      }) async {
        final requestedQuality = requestedQualityFor(track);
        final quality = ref.read(platformQualityProvider);
        final explicitQuality = explicitlySelectingQuality(track, quality);
        // Soda's decoded temporary file belongs to a specific credential.
        // A restored media item must revalidate the active official account.
        if (track.hasLocalAudio &&
            track.source != TrackSource.qishui &&
            !(track.source == TrackSource.netease &&
                ref.read(neteaseTogetherLimitedProvider))) {
          return track;
        }
        if (track.source == TrackSource.kugou ||
            track.source == TrackSource.netease ||
            track.source == TrackSource.qishui) {
          await ref.read(platformAccountProvider.future);
          final guest = ref.read(activeGuestPlatformProvider);
          if (guest != null) {
            if (track.source.name != guest.name) {
              throw const MusicPlatformException('游客平台已切换，请重新选择歌曲');
            }
            bool guestCurrent() =>
                current() &&
                ref.read(activeGuestPlatformProvider) == guest &&
                !ref.read(guestPlatformProvider.notifier).switching;
            if (!guestCurrent()) {
              throw const MusicPlatformException('游客平台正在切换，请稍后重试');
            }
            try {
              final resolved = await switch (guest) {
                MusicPlatform.kugou =>
                  explicitQuality
                      ? ref
                            .read(guestKugouSourceProvider)
                            .resolveTrack(
                              track,
                              quality: requestedQuality,
                              requireRequestedQuality: true,
                            )
                      : ref
                            .read(guestKugouSourceProvider)
                            .resolveGuestTrack(track, current: guestCurrent),
                MusicPlatform.netease =>
                  ref
                      .read(guestNeteaseRepositoryProvider)
                      .resolve(track, requestedQuality, guest: true),
                MusicPlatform.qishui =>
                  ref
                      .read(guestQishuiRepositoryProvider)
                      .resolve(
                        track,
                        requireQuality: false,
                        stillCurrent: guestCurrent,
                      ),
              };
              if (!guestCurrent()) {
                throw const MusicPlatformException('播放选择已变化，请重新选择歌曲');
              }
              if (!resolved.isPlayable) {
                throw MusicPlatformException(resolved.availabilityMessage);
              }
              return resolved;
            } on MusicPlatformException catch (error) {
              if (guestCurrent() &&
                  {'20017', '20018', '301', '302'}.contains(error.code)) {
                throw GuestPlatformLoginRequired(guest);
              }
              rethrow;
            } on QishuiException catch (error) {
              if (guestCurrent() &&
                  error.kind == QishuiFailureKind.authentication) {
                throw const GuestPlatformLoginRequired(MusicPlatform.qishui);
              }
              rethrow;
            }
          }
        }
        if (track.source == TrackSource.netease ||
            track.source == TrackSource.kugou) {
          final identity = await ref.read(platformAccountProvider.future);
          if (identity?.platform != MusicPlatform.qishui &&
              (identity?.platform.name ?? 'kugou') != track.source.name) {
            if (officialPreparation) {
              throw const MusicPlatformException('当前平台与歌曲来源不同');
            }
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
                  prepareQueuedEncryptedAudio: speculative,
                ),
          );
        }
        if (track.source == TrackSource.netease) {
          final identity = await ref.read(platformAccountProvider.future);
          if (identity?.platform != MusicPlatform.netease) {
            throw const MusicPlatformException('请先切换到网易云账号播放这首歌');
          }
          try {
            final room = roomSourceOwner(track);
            return await resolveNeteasePlayback(
              ref,
              track,
              requestedQuality,
              requireQuality: explicitQuality,
              ownerCurrent: current,
              officialPreparation: officialPreparation,
              speculative: speculative,
              joinedRoom: room != null,
              roomSource:
                  room?.roomSourceFor(track.platformSongId) ??
                  NeteaseTrackSource.automatic,
            );
          } on MusicPlatformException catch (error) {
            if (error.code.startsWith('together_')) {
              throw PlaybackContinuationException(error.message);
            }
            rethrow;
          }
        }
        if (track.source != TrackSource.kugou) return track;
        final source = ref.read(kugouMusicSourceProvider);
        if (source is! EmbeddedKugouMusicSource) return track;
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
        final friendRoomTrack = await ref
            .read(kugouFriendListenControllerProvider)
            ?.resolveRoomTrack(track);
        if (friendRoomTrack != null) return friendRoomTrack;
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
        restoreResolver: (track, current, {required speculative}) =>
            resolveTrack(
              track,
              current,
              speculative: speculative,
              // The saved NetEase song uses the same source choice and access
              // checks as manual playback, including an allowed alternate.
              officialPreparation: track.source != TrackSource.netease,
            ),
        localResolver: (track, current) =>
            (track.isRemote && ref.read(activeGuestPlatformProvider) != null) ||
                (track.source == TrackSource.netease &&
                    ref.read(neteaseTogetherLimitedProvider))
            ? Future.value(null)
            : ref
                  .read(downloadedPlaybackResolverProvider)
                  .resolve(track, current: current),
        sourceScope: (track) {
          final identity = ref.read(platformAccountProvider).value;
          final room = roomSourceOwner(track);
          final quality = ref.read(platformQualityProvider);
          final guest = ref.read(activeGuestPlatformProvider);
          if (guest != null) {
            return (
              guest,
              quality.switching && quality.switchingTrackId == track.id
                  ? quality.preferred
                  : null,
            );
          }
          return (
            ref.read(downloadedPlaybackResolverProvider).revision,
            identity?.ownerId,
            identity?.token,
            requestedQualityFor(track),
            explicitlySelectingQuality(track, quality),
            track.source == TrackSource.netease
                ? (
                    ref.read(neteaseTrackSourcesProvider)[track.id],
                    ref.read(neteasePlaybackOptionsProvider),
                    ref.read(neteaseFallbackEnabledProvider),
                    ref.read(neteaseTogetherLimitedProvider),
                    room?.sourceRoom,
                    room?.roomSourceFor(track.platformSongId),
                  )
                : null,
            track.source == TrackSource.kugou
                ? ref.read(kugouFriendListenControllerProvider)?.room?.id
                : null,
            ref.read(retainedKugouScopeProvider),
            ref.read(retainedNeteaseEpochProvider),
          );
        },
        skipUnplayableTrack: qishuiCanSkipPlaybackFailure,
        candidatePolicy: (track) {
          final room = roomSourceOwner(track);
          if (room != null) {
            final scope = room.sourceRoom;
            final selection = room.roomSourceFor(track.platformSongId);
            final quality = ref.read(platformQualityProvider);
            final strict = explicitlySelectingQuality(track, quality);
            final requested = requestedQualityFor(track);
            bool owns() =>
                room.current &&
                room.sourceRoom == scope &&
                room.roomSourceFor(track.platformSongId) == selection;
            return PlaybackCandidatePolicy(
              allowRecoveredPreview: false,
              refresh: (failed, current) => resolveNeteasePlayback(
                ref,
                track,
                requested,
                requireQuality: strict,
                ownerCurrent: () => current() && owns(),
                refreshSource: failed,
                joinedRoom: true,
                roomSource: selection,
                allowRoomPreview: false,
              ),
              next: (excluded, current) => resolveNeteasePlayback(
                ref,
                track,
                requested,
                requireQuality: strict,
                ownerCurrent: () => current() && owns(),
                excludedPlaybackAdapters: excluded,
                joinedRoom: true,
                roomSource: selection,
                allowRoomPreview: false,
              ),
            );
          }
          if (track.source != TrackSource.netease ||
              ref.read(neteaseTogetherLimitedProvider) ||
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
          final strict = explicitlySelectingQuality(track, quality);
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
          if (roomSourceOwner(track) != null) {
            rejectNeteaseRoomAddress(ref, track);
          }
          if (track.source == TrackSource.netease &&
              ref.read(activeGuestPlatformProvider) == null) {
            ref.read(neteaseFallbackResolverProvider).rejectCachedUrl(track);
          }
        },
        cancelResolution: () =>
            ref.read(neteasePlaybackRequestsProvider).cancel(),
      );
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

    const presentation = _MusicPresentation();
    if (!DistributionChannel.isBeta) return presentation;
    return Consumer(
      child: presentation,
      builder: (context, ref, child) {
        // Active-account services follow their own providers. Their changes
        // neither recreate the presentation nor rebind the playback resolver
        // and invalidate a decoder just prepared for the new owner.
        ref.watch(qishuiEffectsProvider);
        ref.watch(qishuiHistorySyncProvider);
        ref.watch(qishuiListeningSyncProvider);
        ref.watch(musicEqualizerProvider);
        ref.watch(kugouOfficialPcmProvider);
        ref.watch(platformRecommendationBindingProvider);
        ref.watch(audiobookProgressBindingProvider);
        ref.watch(platformListeningSyncProvider);
        ref.watch(neteaseListeningReporterProvider);
        ref.watch(neteaseTogetherControllerProvider);
        return child!;
      },
    );
  }
}

class _MusicPresentation extends ConsumerWidget {
  const _MusicPresentation();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(glassHapticsBindingProvider);
    final musicTheme = ref.watch(effectiveMusicThemeProvider);
    final captionStyle = isWindowsDesktop
        ? ref.watch(desktopCaptionStyleProvider)
        : DesktopCaptionStyle.macOS;
    final application = MaterialApp.router(
      // Native Cupertino pickers use these delegates too; the product is
      // Chinese even when Android's current system language is English.
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      title: DistributionChannel.isBeta ? 'Mesting Music' : 'Mesting 音乐',
      debugShowCheckedModeBanner: false,
      scrollBehavior: isWindowsDesktop
          ? const MaterialScrollBehavior().copyWith(scrollbars: false)
          : DistributionChannel.isBeta
          ? const BetaScrollBehavior()
          : null,
      theme: applyAppThemePack(
        applyPersonalPalette(
          buildMestingTheme(musicTheme),
          ref.watch(personalStyleProvider),
        ),
        ref.watch(appThemePackProvider),
      ),
      // Flutter interpolates the palette and its glass theme extensions while
      // keeping the router, playback chrome and scroll positions mounted.
      themeAnimationDuration:
          MediaQuery.maybeDisableAnimationsOf(context) == true
          ? Duration.zero
          : const Duration(milliseconds: 260),
      themeAnimationCurve: Curves.easeInOutCubic,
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
        final framed = isWindowsDesktop
            ? ListenableBuilder(
                listenable: appRouter.routeInformationProvider,
                child: themed,
                builder: (context, child) {
                  final path =
                      appRouter.routeInformationProvider.value.uri.path;
                  return DesktopWindowChrome(
                    style: captionStyle,
                    navigatorKey: appRootNavigatorKey,
                    preferences: ref.watch(sharedPreferencesProvider),
                    overPlayer: appRootCaptionOverPlayer,
                    integrated:
                        path == '/player' ||
                        path == '/music' ||
                        path.startsWith('/music/') ||
                        path == '/profile' ||
                        path == '/profile/edit' ||
                        path == '/profile/listening' ||
                        path == '/legal' ||
                        path.startsWith('/legal/') ||
                        path == '/auth',
                    child: child!,
                  );
                },
              )
            : themed;
        return DistributionChannel.isBeta
            ? GlassMotionPreferences(child: framed)
            : framed;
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
