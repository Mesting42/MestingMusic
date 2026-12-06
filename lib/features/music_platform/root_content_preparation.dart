import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../library/library_providers.dart';
import 'data/platform_explore.dart';
import 'domain/platform_session.dart';
import 'guest_platform.dart';
import 'platform_catalog_providers.dart';
import 'platform_explore_providers.dart';
import 'qishui/qishui_browse_providers.dart';
import 'qishui/qishui_providers.dart';

/// Prepare secondary content after the latest destination's first frame.
/// Reuse its providers and in-flight reads alongside the routed page's own
/// subscriptions.
void prepareRootContent(WidgetRef ref, int index) {
  void warm(Future<Object?> Function() read) {
    try {
      unawaited(read().then<void>((_) {}, onError: (Object _) {}));
    } on Object {
      /* The destination owns visible retry/error presentation. */
    }
  }

  final guest = ref.read(activeGuestPlatformProvider);
  if (guest != null && index < 2) {
    if (guest == MusicPlatform.qishui) {
      warm(
        () => ref.read(
          guestQishuiBrowseProvider(index == 0 ? 'discover' : 'music').future,
        ),
      );
    } else if (index == 0) {
      warm(
        () =>
            ref.read(platformExploreProvider(PlatformExploreKind.rank).future),
      );
    }
    return;
  }
  if (ref.read(usesQishuiProvider)) {
    switch (index) {
      case 0:
        warm(() => ref.read(qishuiBrowseProvider('discover').future));
      case 1:
        warm(() => ref.read(qishuiBrowseProvider('music').future));
      case 3:
        warm(() => ref.read(qishuiBrowseProvider('playlists').future));
        warm(() => ref.read(qishuiBrowseProvider('profile').future));
        warm(() => ref.read(favoriteTracksProvider.future));
    }
    return;
  }
  switch (index) {
    case 0:
      warm(() => ref.read(platformDailyProvider.future));
      warm(
        () =>
            ref.read(platformExploreProvider(PlatformExploreKind.rank).future),
      );
    case 2:
      warm(() => ref.read(favoriteTracksProvider.future));
      warm(() => ref.read(playlistsProvider.future));
  }
}
