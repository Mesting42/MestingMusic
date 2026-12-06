import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/features/music_platform/kugou_official_pcm_providers.dart';

import 'support/deterministic_audio_player.dart';

class _SwitchingAccount extends PlatformAccountController {
  static const _kugou = PlatformSession(userId: '100', token: 'fixture');
  static const _netease = PlatformSession(
    userId: '200',
    token: 'fixture',
    platform: MusicPlatform.netease,
  );

  @override
  Future<PlatformSession?> build() async => _kugou;

  void switchTo(MusicPlatform platform) {
    state = AsyncData(platform == MusicPlatform.netease ? _netease : _kugou);
  }
}

class _PcmPlayer extends DeterministicAudioPlayer {
  final selections = <String?>[];
  @override
  Future<Map<String, Object?>> setKugouAudioEffect(
    String? id, {
    DateTime? validUntil,
  }) async {
    selections.add(id);
    return _status(id ?? '');
  }
}

Map<String, Object?> _status(String id, {int frames = 0, String error = ''}) =>
    {
      'configured': id.isNotEmpty,
      'effectId': id,
      'appliedId': frames == 0 ? '' : id,
      'processedFrames': frames,
      'failure': error,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'music handler forwards additional verified recipes to its decoder',
    () async {
      final player = _PcmPlayer();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      for (final id in ['A1', 'A6', 'A7', 'A9']) {
        final result = await handler.setKugouAudioEffect(id);
        expect(result['effectId'], id);
        expect(result['failure'], '');
      }
      final unsupported = await handler.setKugouAudioEffect('A999');
      expect(unsupported['failure'], 'unsupported_effect');
      expect(player.selections, ['A1', 'A6', 'A7', 'A9']);
    },
  );
  test(
    'the active decoder restores platform presets and persists off',
    () async {
      SharedPreferences.setMockInitialValues({
        'local_pcm_effect_kugou': 'A2',
        'local_pcm_effect_netease': 'A9',
      });
      final prefs = await SharedPreferences.getInstance();
      final player = _PcmPlayer();
      final handler = MestingAudioHandler(tracks: [], player: player);
      final overrides = [
        sharedPreferencesProvider.overrideWithValue(prefs),
        audioHandlerProvider.overrideWithValue(handler),
        platformAccountProvider.overrideWith(_SwitchingAccount.new),
      ];
      addTearDown(handler.debugDispose);
      final container = ProviderContainer(overrides: overrides);
      addTearDown(container.dispose);
      await container.read(platformAccountProvider.future);
      final owner =
          container.read(platformAccountProvider.notifier) as _SwitchingAccount;
      Future<KugouOfficialPcmController> active(ProviderContainer scope) async {
        final native = scope.read(kugouOfficialPcmProvider);
        await Future<void>.delayed(Duration.zero);
        return native;
      }

      expect((await active(container)).selectedId, 'A2');
      owner.switchTo(MusicPlatform.netease);
      final netease = await active(container);
      expect(netease.selectedId, 'A9');
      expect(player.selections, ['A2', null, 'A9']);
      await netease.select('A17');
      expect(netease.selectedId, 'A9');
      await netease.select('A7');

      owner.switchTo(MusicPlatform.kugou);
      final kugou = await active(container);
      expect(kugou.selectedId, 'A2');
      await kugou.select(null);
      expect(prefs.getString('local_pcm_effect_kugou'), '');
      expect(prefs.getString('local_pcm_effect_netease'), 'A7');

      final restarted = ProviderContainer(overrides: overrides);
      addTearDown(restarted.dispose);
      await restarted.read(platformAccountProvider.future);
      expect((await active(restarted)).selectedId, isNull);
      expect(player.selections.last, isNull);
    },
  );

  test('Plus availability is checked before any account request', () async {
    var compatible = false;
    var accountReads = 0;
    final deadline = DateTime.utc(2026, 11, 20);
    final controller = KugouOfficialPcmController(
      selectNative: (_) async => _status(''),
      selectLicensed: (id, expiry) async {
        expect(expiry, deadline);
        return _status(id);
      },
      readAccess: (_) async {
        accountReads++;
        return deadline;
      },
      canUsePlus: () async => compatible,
      readNative: () async => _status('A18'),
      ownerCurrent: () => true,
    );
    addTearDown(controller.dispose);
    await controller.select('A18');
    expect(controller.selectedId, isNull);
    expect(accountReads, 0);
    compatible = true;
    await controller.select('A18');
    expect(controller.selectedId, 'A18');
    expect(accountReads, 1);
  });
  test(
    'vinyl format failure stays unprocessed and a later matching stream recovers',
    () async {
      var status = _status('A7');
      final controller = KugouOfficialPcmController(
        selectNative: (_) async => status,
        readNative: () async => status,
        ownerCurrent: () => true,
      );
      addTearDown(controller.dispose);
      await controller.select('A7');
      status = _status('A7', error: 'unsupported_pcm');
      await controller.refresh();
      expect(controller.processing, isFalse);
      expect(controller.failure, '这款音效暂不支持当前音频格式');
      status = _status('A7', frames: 2048);
      await controller.refresh();
      expect(controller.processing, isTrue);
      expect(controller.failure, isNull);
    },
  );

  test(
    'a requested effect reports processing only after matching PCM frames',
    () async {
      var status = _status('A2');
      final controller = KugouOfficialPcmController(
        selectNative: (id) async => _status(id ?? ''),
        readNative: () async => status,
        ownerCurrent: () => true,
      );
      addTearDown(controller.dispose);
      await controller.select('A2');
      expect(controller.selectedId, 'A2');
      expect(controller.processing, isFalse);
      status = _status('A3', frames: 8192);
      await controller.refresh();
      expect(controller.processing, isFalse);
      status = _status('A2', frames: 8192);
      await controller.refresh();
      expect(controller.processing, isTrue);
      await controller.select(null);
      expect(controller.selectedId, isNull);
      expect(controller.processing, isFalse);
    },
  );

  test(
    'closing an account clears native processing and discards a late reply',
    () async {
      final pending = Completer<Map<String, Object?>>();
      final calls = <String?>[];
      final controller = KugouOfficialPcmController(
        selectNative: (id) async {
          calls.add(id);
          return id == null ? _status('') : pending.future;
        },
        readNative: () async =>
            throw StateError('The old account must not poll'),
        ownerCurrent: () => true,
      );
      final selection = controller.select('A3');
      controller.dispose();
      pending.complete(_status('A3', frames: 1024));
      await selection;
      expect(calls, ['A3', null]);
      expect(controller.selectedId, isNull);
      expect(controller.processing, isFalse);
    },
  );

  test(
    'native failure and incomplete acknowledgement cannot show a selection',
    () async {
      Map<String, Object?> status = {};
      final controller = KugouOfficialPcmController(
        selectNative: (_) async => status,
        readNative: () async => status,
        ownerCurrent: () => true,
      );
      addTearDown(controller.dispose);
      await controller.select('A2');
      expect(controller.selectedId, isNull);
      expect(controller.failure, isNotNull);
      status = _status('A2', error: 'native_unavailable');
      await controller.select('A2');
      expect(controller.selectedId, isNull);
      expect(controller.processing, isFalse);
    },
  );
}
