import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/cache/cached_browse_provider.dart';
import '../../../core/platform/windows_desktop.dart';
import 'qishui_models.dart';
import '../music_platform_providers.dart';
import 'qishui_providers.dart';
import '../guest_catalogue.dart';

/// One typed provider per display surface keeps disk hydration and the routed
/// page on the same element. A cache publication refreshes only its consumers.
final qishuiBrowseProvider = FutureProvider.autoDispose.family<Object, String>((
  ref,
  page,
) {
  final music = ref.watch(qishuiRepositoryProvider);
  final abort = Completer<void>();
  ref.onDispose(() {
    if (!abort.isCompleted) abort.complete();
  });
  // Keep successful discovery data through Windows tab remounts; dependencies
  // still dispose this state when the active owner or repository changes.
  return cachedBrowse(
    ref,
    () => switch (page) {
      'discover' => music.discover(abortTrigger: abort.future),
      'music' => ref.watch(qishuiFeedScopeProvider).load(),
      'playlists' => music.playlists(abortTrigger: abort.future),
      'history' => music.recent(abortTrigger: abort.future),
      'profile' => music.profile(),
      _ => throw ArgumentError.value(page, 'page'),
    },
  ).then((value) {
    if (isWindowsDesktop && page == 'discover' && ref.mounted) ref.keepAlive();
    return value;
  });
}, retry: (_, _) => null);

/// Only public reads back the guest version of the regular Soda roots.
final guestQishuiBrowseProvider = FutureProvider.autoDispose
    .family<Object, String>((ref, page) {
      final music = ref.watch(guestQishuiRepositoryProvider);
      final abort = Completer<void>();
      ref.onDispose(abort.complete);
      return switch (page) {
        'discover' => music.discover(abortTrigger: abort.future).then((lists) {
          if (isWindowsDesktop && ref.mounted) ref.keepAlive();
          return lists.where((list) => list.isPrivate != true).toList();
        }),
        'music' => music.feed(abortTrigger: abort.future),
        _ => throw ArgumentError.value(page, 'page'),
      };
    }, retry: (_, _) => null);

/// Account-scoped profile artwork shared by the desktop sidebar and My page.
final qishuiAvatarUrlsProvider = Provider.autoDispose<List<String>>((ref) {
  final account = ref.watch(platformAccountProvider).value;
  if (!ref.watch(usesQishuiProvider) || account == null) return const [];
  final profile = ref.watch(qishuiBrowseProvider('profile'));
  final user = qishuiProfileUser(profile.isReloading ? null : profile.value);
  final userId = user['id'] ?? user['user_id'];
  final owned = userId == null || userId.toString() == account.userId;
  return qishuiAvatarUrls(owned ? user : const {}, account.avatarUrl);
});

/// Discovery and Music share one request for the mode catalogue. The desktop
/// menu can reuse the successful response while its existing lens opens.
final qishuiDesktopModesProvider = FutureProvider.autoDispose
    .family<List<QishuiFeedMode>, bool>((ref, guest) async {
      final music = ref.watch(
        guest ? guestQishuiRepositoryProvider : qishuiRepositoryProvider,
      );
      final abort = Completer<void>();
      ref.onDispose(abort.complete);
      final modes = await music.modes(abortTrigger: abort.future);
      if (modes.isNotEmpty && ref.mounted) ref.keepAlive();
      return modes;
    }, retry: (_, _) => null);
