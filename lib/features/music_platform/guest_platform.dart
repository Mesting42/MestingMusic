import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/persistence/app_preferences.dart';
import '../../core/database/app_database.dart' show legacyLibraryOwnerId;
import '../../core/persistence/playback_persistence_controller.dart';
import '../../core/platform/distribution_channel.dart';
import '../auth/beta_account_choice.dart';
import 'domain/platform_session.dart';
import 'music_platform_providers.dart';

/// A guest may select a catalogue without opening a saved account or its API.
final guestPlatformProvider =
    NotifierProvider<GuestPlatformController, MusicPlatform>(
      GuestPlatformController.new,
    );

class GuestPlatformController extends Notifier<MusicPlatform> {
  static const _key = 'guest_catalogue_platform';
  bool _switching = false;
  bool get switching => _switching;

  @override
  MusicPlatform build() {
    final value = ref.watch(sharedPreferencesProvider).getString(_key);
    return MusicPlatform.values
            .where((platform) => platform.name == value)
            .firstOrNull ??
        MusicPlatform.kugou;
  }

  Future<void> select(MusicPlatform platform) async {
    if (_switching || state == platform) return;
    if (ref.read(betaAccountChoiceProvider) != BetaAccountChoice.guest ||
        ref.read(platformAccountProvider).value != null) {
      return;
    }
    final previous = state;
    final persistence = ref.read(playbackPersistenceControllerProvider);
    final owner = guestPlaybackOwner(platform, legacyLibraryOwnerId);
    _switching = true;
    try {
      await persistence.preparePlatformSwitch(owner);
      if (!ref.mounted ||
          ref.read(betaAccountChoiceProvider) != BetaAccountChoice.guest ||
          ref.read(platformAccountProvider).value != null ||
          state != previous) {
        return;
      }
      await persistence.activateOwner(owner);
      if (!ref.mounted ||
          ref.read(betaAccountChoiceProvider) != BetaAccountChoice.guest ||
          ref.read(platformAccountProvider).value != null ||
          state != previous) {
        return;
      }
      state = platform;
      await ref.read(sharedPreferencesProvider).setString(_key, platform.name);
    } finally {
      _switching = false;
    }
  }
}

final activeGuestPlatformProvider = Provider<MusicPlatform?>((ref) {
  if (!DistributionChannel.isBeta ||
      ref.watch(betaAccountChoiceProvider) != BetaAccountChoice.guest) {
    return null;
  }
  final account = ref.watch(platformAccountProvider);
  return account is AsyncData<PlatformSession?> && account.value == null
      ? ref.watch(guestPlatformProvider)
      : null;
});

/// Playback queues are scoped by guest catalogue. Keep the original local
/// owner for Kugou so existing guest history and queue can still be restored.
String guestPlaybackOwner(MusicPlatform? platform, String localOwner) =>
    platform == null || platform == MusicPlatform.kugou
    ? localOwner
    : 'guest:${platform.name}';

class GuestPlatformLoginRequired implements Exception {
  const GuestPlatformLoginRequired(this.platform);

  final MusicPlatform platform;
  String get message => '请先登录';

  @override
  String toString() => message;
}
