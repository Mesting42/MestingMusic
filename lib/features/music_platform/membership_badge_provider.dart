import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/widgets.dart';
import 'dart:async';
import 'domain/membership_badge.dart';
import 'data/music_platform_api.dart';
import 'domain/platform_session.dart';
import 'music_platform_providers.dart';
import 'platform_backend_providers.dart';
import 'netease/netease_playback_options.dart';

/// One presentation policy shared by badges and profile effects on both
/// platforms. Official rights win; the local setting never grants rights.
/// Suppress retained AsyncValue data while a different account is refreshing.
final membershipPresentationTierProvider = Provider<MembershipBadgeTier?>((
  ref,
) {
  final status = ref.watch(officialMembershipBadgeProvider);
  // Loading and failed official reads do not establish an inactive account.
  if (status.isLoading || status.hasError || !status.hasValue) return null;
  final official = status.value;
  if (official != null) return official;
  return ref.watch(neteaseLocalSvipProvider)
      ? MembershipBadgeTier.supreme
      : null;
});

/// Read-only account-owned membership lookup. No reward controller is started
/// by the badge. Account/credential changes discard the preceding response.
final officialMembershipBadgeProvider = FutureProvider<MembershipBadgeTier?>((
  ref,
) async {
  final session = ref.watch(platformAccountProvider).value;
  if (session == null || session.platform == MusicPlatform.qishui) return null;
  final now = DateTime.now();
  if (session.platform == MusicPlatform.netease) {
    final membership = await ref.watch(
      neteaseOfficialMembershipProvider.future,
    );
    return membership?.tier;
  }
  final result = await ref
      .watch(musicPlatformApiProvider)
      .get('/user/vip/detail', expectedSession: session);
  return kugouMembershipTier(result, now);
}, retry: (_, _) => null);

/// Shared by the rightsholder badge and membership card. The response belongs
/// to the account that issued it, even when the account changes mid-request.
final neteaseOfficialMembershipProvider =
    FutureProvider<NeteaseMembershipInfo?>((ref) async {
      final session = ref.watch(platformAccountProvider).value;
      if (session?.platform != MusicPlatform.netease) return null;
      // Membership can be purchased in the official app while this app is
      // backgrounded. Refresh the account-owned snapshot on every return.
      final lifecycle = AppLifecycleListener(onResume: ref.invalidateSelf);
      ref.onDispose(lifecycle.dispose);
      final repository = ref.watch(neteaseMusicRepositoryProvider);
      final payload = await repository.currentMembership();
      final result = NeteaseMembershipInfo.parse(
        payload,
        DateTime.now(),
        accountId: session!.userId,
      );
      if (result == null ||
          !ref.mounted ||
          ref.read(platformAccountProvider).value?.ownerId != session.ownerId ||
          ref.read(platformAccountProvider).value?.token != session.token) {
        throw const MusicPlatformException('网易云会员状态暂时无法确认');
      }
      final expiresAt = result.expiresAt;
      if (expiresAt != null && expiresAt.isAfter(DateTime.now())) {
        final expiry = Timer(
          expiresAt.difference(DateTime.now()),
          ref.invalidateSelf,
        );
        ref.onDispose(expiry.cancel);
      }
      return result;
    }, retry: (_, _) => null);

/// Until the signed-in account's membership is known, use the official source
/// so a delayed or failed check cannot trigger an automatic source change.
final neteasePrefersOfficialPlaybackProvider = Provider<bool>((ref) {
  final status = ref.watch(neteaseOfficialMembershipProvider);
  if (status.isLoading || status.hasError || status.asData?.value == null) {
    return true;
  }
  final tier = status.asData?.value?.tier;
  return tier == MembershipBadgeTier.vip || tier == MembershipBadgeTier.svip;
});
