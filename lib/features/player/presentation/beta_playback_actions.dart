import '../../kugou_together/kugou_friend_listen_controller.dart';
import '../../music_platform/data/music_platform_api.dart';
import '../../downloads/downloaded_playback.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/audio/playback_providers.dart';
import '../../../core/audio/playback_mode.dart';
import '../../../shared/models/track.dart';
import '../../music_platform/presentation/platform_feedback.dart';
import '../../music_platform/presentation/source_login_prompt.dart';
import '../../music_platform/music_platform_providers.dart';
import '../../music_platform/domain/platform_session.dart';
import '../../queue/kugou_queue_history.dart';

/// Snapshot the order and its starting track before any source login or I/O.
Future<bool> playBetaCollection(
  BuildContext context,
  WidgetRef ref,
  List<Track> tracks,
  PlaybackOrder order, {
  KugouQueueCollection? collection,
  bool Function()? stillCurrent,
}) async {
  if (tracks.isEmpty) return false;
  return playBetaSelection(
    context,
    ref,
    tracks[order.startIndex(tracks.length)],
    playAll: tracks,
    playbackOrder: order,
    collection: collection,
    stillCurrent: stillCurrent,
  );
}

/// Plays a selection immediately. Single tracks retain the manual upcoming
/// queue, and Play All replaces it with a snapshot of the selected collection.
Future<bool> playBetaSelection(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  List<Track>? playAll,
  bool resetSingleRepeat = false,
  PlaybackOrder? playbackOrder,
  KugouQueueCollection? collection,
  bool Function()? stillCurrent,
  bool retrySourceLogin = true,
}) async {
  try {
    if (stillCurrent?.call() == false) return false;
    final handler = ref.read(audioHandlerProvider);
    var downloaded = false;
    if (track.source != TrackSource.local) {
      final revision = handler.transportRevision;
      downloaded = await ref
          .read(downloadedPlaybackResolverProvider)
          .contains(
            track,
            current: () =>
                context.mounted &&
                stillCurrent?.call() != false &&
                handler.transportRevision == revision,
          );
      if (!context.mounted ||
          stillCurrent?.call() == false ||
          handler.transportRevision != revision) {
        return false;
      }
    }
    // Local audio has no source credential or transport preflight. Keep this
    // path usable before account restoration and without starting login state.
    if (!downloaded &&
        !track.hasLocalAudio &&
        (track.source == TrackSource.kugou ||
            track.source == TrackSource.netease)) {
      final owner = ref.read(platformAccountProvider).value;
      if (owner != null && owner.platform.name != track.source.name) {
        final revision = handler.transportRevision;
        if (!await ensureSourceLogin(context, ref, track.source)) return false;
        if (!context.mounted ||
            stillCurrent?.call() == false ||
            handler.transportRevision != revision) {
          return false;
        }
      }
    }
    bool current() => context.mounted && stillCurrent?.call() != false;
    if (playAll == null && track.source == TrackSource.kugou && current()) {
      final controller = ref.read(kugouFriendListenControllerProvider);
      if (controller?.room != null) {
        return controller!.queueHistorySong(track, playing: true);
      }
    }
    if (playAll != null) {
      final selected = playAll.indexWhere((row) => row.id == track.id);
      final owner = track.source == TrackSource.kugou
          ? ref.read(platformAccountProvider).value
          : null;
      await handler.replaceQueue(
        [...playAll],
        initialIndex: selected < 0 ? 0 : selected,
        resetSingleRepeat: resetSingleRepeat,
        playbackOrder: playbackOrder,
        togetherGuard: current,
      );
      if (current() &&
          owner?.platform == MusicPlatform.kugou &&
          ref.read(platformAccountProvider).value?.ownerId == owner!.ownerId &&
          handler.mediaItem.value?.id == track.id) {
        try {
          ref
              .read(kugouQueueHistoryProvider.notifier)
              .save(playAll, track.id, collection: collection);
        } on Object {
          // Metadata persistence cannot undo an accepted playback selection.
          // The audio handler remains authoritative even when storage fails.
        }
      }
    } else {
      await handler.playSingleTrack(
        track,
        playbackContext: [track],
        discardRecommendations: true,
        isCurrent: current,
      );
    }
    return true;
  } catch (error) {
    if (context.mounted &&
        stillCurrent?.call() != false &&
        retrySourceLogin &&
        error is MusicPlatformException &&
        (error.code == 'source_login_kugou' ||
            error.code == 'source_login_netease')) {
      final handler = ref.read(audioHandlerProvider);
      final revision = handler.transportRevision;
      final source = error.code == 'source_login_kugou'
          ? TrackSource.kugou
          : TrackSource.netease;
      if (await ensureSourceLogin(context, ref, source) &&
          context.mounted &&
          stillCurrent?.call() != false &&
          handler.transportRevision == revision) {
        return playBetaSelection(
          context,
          ref,
          track,
          playAll: playAll,
          resetSingleRepeat: resetSingleRepeat,
          playbackOrder: playbackOrder,
          collection: collection,
          stillCurrent: stillCurrent,
          retrySourceLogin: false,
        );
      }
      return false;
    }
    if (context.mounted && stillCurrent?.call() != false) {
      showPlatformFailure(context, error);
    }
    return false;
  }
}
