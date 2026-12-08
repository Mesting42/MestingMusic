import 'dart:async';

import 'qishui/qishui_providers.dart';
import 'qishui/qishui_profile_repository.dart';
import 'platform_backend_providers.dart';
import '../../core/cache/browse_response_cache.dart';
import '../../core/cache/cached_browse_provider.dart';
import 'netease/netease_profile_repository.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'data/platform_profile_repository.dart';
import 'domain/platform_session.dart';
import 'domain/platform_regions.dart';
import 'music_platform_providers.dart';
import 'domain/platform_profile.dart';
export 'domain/platform_profile.dart';

final platformProfileRepositoryProvider = Provider<PlatformProfileRepository>((
  ref,
) {
  final api = ref.watch(musicPlatformApiProvider);
  if (ref.watch(usesQishuiProvider)) {
    return QishuiProfileRepository(api, ref.watch(qishuiRepositoryProvider));
  }
  return ref.watch(usesNeteaseProvider)
      ? NeteaseProfileRepository(api, ref.watch(neteaseMusicRepositoryProvider))
      : PlatformProfileRepository(api);
});
final platformEditableProfileProvider = FutureProvider.autoDispose
    .family<PlatformProfileInfo, PlatformSession>(
      (ref, session) => cachedBrowse(
        ref,
        () => ref.watch(platformProfileRepositoryProvider).fetch(session),
      ),
    );
final musicRegionsProvider = FutureProvider<List<MusicRegion>>(
  (ref) => loadMusicRegions(),
);

/// Profile refresh is independent of credential restoration: an unavailable
/// avatar endpoint must never undo a working login or block music playback.
final platformProfileProvider = FutureProvider<PlatformProfileInfo?>((
  ref,
) async {
  final session = await ref.watch(platformAccountProvider.future);
  if (session == null) return null;
  final fallback = PlatformProfileInfo(session.nickname, session.avatarUrl);
  try {
    return await cachedBrowse(
      ref,
      () => ref.watch(platformProfileRepositoryProvider).fetch(session),
    );
  } catch (_) {
    return fallback;
  }
});

/// Active views resolve by owner so a retained route cannot display whichever
/// account signed in most recently. The saved session is the offline fallback.
final platformAccountAvatarProvider = Provider.autoDispose
    .family<String, String>((ref, ownerId) {
      final accountState = ref.watch(platformAccountProvider);
      final account = accountState.isReloading ? null : accountState.value;
      if (account == null || account.ownerId != ownerId) return '';
      final profile = ref.watch(platformProfileProvider);
      final avatar = profile.isReloading ? '' : profile.value?.avatarUrl ?? '';
      return avatar.isEmpty ? account.avatarUrl : avatar;
    });

final platformAvatarReadbackProvider = Provider<PlatformAvatarReadback>((ref) {
  final readback = PlatformAvatarReadback(ref);
  ref.listen(
    platformAccountProvider.select(
      (account) => (account.value?.ownerId, account.value?.token),
    ),
    (previous, next) {
      if (previous != next) readback.dispose();
    },
  );
  ref.onDispose(readback.dispose);
  return readback;
});

/// An upload receipt can precede moderation. Publish an avatar across the app
/// only after the same account's profile endpoint returns it.
class PlatformAvatarReadback {
  PlatformAvatarReadback(this._ref);

  final Ref _ref;
  Timer? _retry;
  int _submission = 0;
  static const _delays = [
    Duration(seconds: 5),
    Duration(seconds: 25),
    Duration(minutes: 2),
    Duration(minutes: 5),
  ];

  void start(PlatformSession owner, String previousAvatar) {
    _retry?.cancel();
    unawaited(_read(owner, previousAvatar, ++_submission, 0));
  }

  bool _current(PlatformSession owner, int submission) {
    if (submission != _submission || !_ref.mounted) return false;
    final active = _ref.read(platformAccountProvider).value;
    return active?.ownerId == owner.ownerId && active?.token == owner.token;
  }

  Future<void> _read(
    PlatformSession owner,
    String previousAvatar,
    int submission,
    int attempt,
  ) async {
    if (!_current(owner, submission)) return;
    try {
      final profile = await _ref
          .read(platformProfileRepositoryProvider)
          .fetch(owner);
      if (!_current(owner, submission)) return;
      if (profile.avatarUrl.isNotEmpty && profile.avatarUrl != previousAvatar) {
        await browseResponseCache.invalidateScope(
          owner.ownerId,
          preserveRoute: (route) => route != '/user/detail',
        );
        if (!_current(owner, submission)) return;
        await _ref
            .read(platformAccountProvider.notifier)
            .updateProfileMetadata(owner, avatarUrl: profile.avatarUrl);
        if (_current(owner, submission)) {
          _ref.invalidate(platformProfileProvider);
          _ref.invalidate(platformEditableProfileProvider(owner));
        }
        return;
      }
    } on Object {
      // Read-back can fail after the platform has accepted the upload.
      // Keep the last approved avatar and retry the read, never the upload.
    }
    if (attempt < _delays.length && _current(owner, submission)) {
      _retry = Timer(_delays[attempt], () {
        unawaited(_read(owner, previousAvatar, submission, attempt + 1));
      });
    }
  }

  void dispose() {
    _submission++;
    _retry?.cancel();
  }
}
