import 'dart:io';
import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/features/music_platform/data/playback_quality_catalog.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/platform_quality_providers.dart';
import 'support/deterministic_audio_player.dart';
import 'support/personal_profile_fixture.dart' show SyntheticProfileAccount;
import 'release_148_data_test.dart' show quality148;

class _RejectingDecoder extends DeterministicAudioPlayer {
  _RejectingDecoder(this.reject);
  final bool Function(String url, AudioSource source) reject;
  final attempts = <(String, bool)>[];

  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> audioSources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    final source = audioSources.firstOrNull;
    final item = source is IndexedAudioSource ? source.tag : null;
    final extras = item is MediaItem ? item.extras : null;
    final url = extras?['audioAsset'] as String?;
    if (url != null && source != null) {
      // ignore: experimental_member_use
      attempts.add((url, source is LockCachingAudioSource));
      if (reject(url, source))
        throw const SocketException('Fixture open failure');
    }
    return super.setAudioSources(
      audioSources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      shuffleOrder: shuffleOrder,
    );
  }
}

enum _OpenRecovery { direct, fresh, wrongTier }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  const path = MethodChannel('plugins.flutter.io/path_provider');
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('mesting148-playback-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(path, (_) async => directory.path);
  });
  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(path, null);
    await directory.delete(recursive: true);
  });
  for (final revoked in [false, true]) {
    test(
      'verified quality ${revoked ? 'revocation preserves the old stream' : 'swaps transport and preserves queue, position and pause'}',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final player = DeterministicAudioPlayer();
        final handler = MestingAudioHandler(tracks: [], player: player);
        addTearDown(handler.debugDispose);
        final original = quality148();
        final next = Track.fromJson({
          ...original.toJson(),
          'id': 'netease_8',
          'title': '下一首',
        });
        await handler.replaceQueue([original, next], autoplay: false);
        await handler.seek(const Duration(seconds: 23));
        final catalog = VerifiedPlaybackQualities(original, {
          PlatformAudioQuality.standard: quality148(code: '128'),
        }, current: () => !revoked);
        var automaticCalls = 0;
        handler.configureTrackPlaybackResolver((track) async {
          automaticCalls++;
          throw StateError(
            'a prepared selection must not choose another provider',
          );
        });
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(SyntheticProfileAccount.new),
            audioHandlerProvider.overrideWithValue(handler),
          ],
        );
        addTearDown(container.dispose);
        await container.read(platformAccountProvider.future);
        final applied = await container
            .read(platformQualityProvider.notifier)
            .select(PlatformAudioQuality.standard, catalog: catalog);
        expect(applied, !revoked);
        expect(automaticCalls, 0);
        expect(
          handler.trackForId('netease_7')!.playbackQuality,
          revoked ? '320' : '128',
        );
        expect(
          handler.trackForId('netease_7')!.audioOrigin,
          original.audioOrigin,
        );
        expect(handler.mediaItem.value!.id, 'netease_7');
        expect(handler.upcomingQueue.map((item) => item.id), ['netease_8']);
        expect(player.position, const Duration(seconds: 23));
        expect(player.playing, isFalse);
      },
    );
  }
  for (final recovery in _OpenRecovery.values) {
    test(
      'manual NetEase tier change recovers native open: ${recovery.name}',
      () async {
        const origin = AudioOrigin(AudioOrigin.netease, 'netease_7');
        const position = Duration(seconds: 42);
        final original = quality148(origin: origin);
        final selected = quality148(code: '128', origin: origin);
        final fresh = selected.copyWith(
          audioAsset: 'https://audio.invalid/fresh',
        );
        final player = _RejectingDecoder((url, source) {
          if (url != selected.audioAsset) return false;
          // ignore: experimental_member_use
          return recovery != _OpenRecovery.direct ||
              source is LockCachingAudioSource;
        });
        final handler = MestingAudioHandler(tracks: [], player: player);
        addTearDown(handler.debugDispose);
        final next = Track.fromJson({...original.toJson(), 'id': 'netease_8'});
        await handler.replaceQueue([original, next], autoplay: true);
        await handler.seek(position);
        await handler.setPlaybackMode(PlaybackMode.single);
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            platformAccountProvider.overrideWith(SyntheticProfileAccount.new),
            audioHandlerProvider.overrideWithValue(handler),
          ],
        );
        addTearDown(container.dispose);
        await container.read(platformAccountProvider.future);
        var retries = 0;
        final catalog = VerifiedPlaybackQualities(
          original,
          {PlatformAudioQuality.standard: selected},
          current: () => true,
          reloadTier: (tier, valid) async {
            expect(valid(), isTrue);
            expect(tier, PlatformAudioQuality.standard);
            retries++;
            return recovery == _OpenRecovery.wrongTier
                ? fresh.copyWith(playbackQuality: '320')
                : fresh;
          },
        );
        final changed = container
            .read(platformQualityProvider.notifier)
            .select(PlatformAudioQuality.standard, catalog: catalog);
        final restored = recovery == _OpenRecovery.wrongTier;
        if (restored) {
          await expectLater(
            changed,
            throwsA(isA<PlaybackContinuationException>()),
          );
        } else {
          expect(await changed, isTrue);
        }
        expect(retries, recovery == _OpenRecovery.direct ? 0 : 1);
        expect(
          player.attempts.where((entry) => entry.$1 == selected.audioAsset),
          [(selected.audioAsset, true), (selected.audioAsset, false)],
        );
        expect(player.attempts.last.$1, switch (recovery) {
          _OpenRecovery.direct => selected.audioAsset,
          _OpenRecovery.fresh => fresh.audioAsset,
          _OpenRecovery.wrongTier => original.audioAsset,
        });
        expect(
          handler.trackForId(original.id)!.playbackQuality,
          restored ? '320' : '128',
        );
        expect(handler.upcomingQueue.single.id, next.id);
        expect(handler.playbackMode, PlaybackMode.single);
        expect(player.position, position);
        expect(player.playing, isTrue);
      },
    );
  }

  test(
    'audio owner rejects a prepared source for a different library recording',
    () async {
      final player = DeterministicAudioPlayer();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      await handler.replaceQueue([quality148()], autoplay: false);
      final calls = player.loads;
      expect(
        await handler.refreshVerifiedSource(
          (_) async => Track.fromJson({
            ...quality148(code: '128').toJson(),
            'id': 'netease_999',
          }),
        ),
        isFalse,
      );
      expect(handler.mediaItem.value!.id, 'netease_7');
      expect(player.loads, calls);
    },
  );
}
