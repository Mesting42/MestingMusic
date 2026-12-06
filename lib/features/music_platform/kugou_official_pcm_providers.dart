import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart'
    show
        availableKugouPcmEffectIds,
        licensedKugouPcmEffectIds,
        supportedKugouPcmEffectIds;

import '../../core/audio/playback_providers.dart';
import '../../core/audio/windows_sound_effects.dart';
import '../../core/persistence/app_preferences.dart';
import '../../core/platform/windows_desktop.dart';
import 'guest_platform.dart';
import 'data/kugou_effect_access.dart';
import 'data/kugou_effect_trial_repository.dart';
import 'data/kugou_official_api.dart';
import 'domain/platform_session.dart';
import 'music_platform_providers.dart';

typedef KugouPcmSelection = Future<Map<String, Object?>> Function(String? id);
typedef KugouPcmStatus = Future<Map<String, Object?>> Function();

/// Only recipes backed by the matching official native processor can be
/// selected. Each added recipe must retain its own resource and rights checks.
const kugouSupportedPcmEffectIds = supportedKugouPcmEffectIds;
const kugouLicensedPcmEffectIds = licensedKugouPcmEffectIds;

final _pcmPlatformProvider = Provider<MusicPlatform?>(
  (ref) =>
      ref.watch(platformAccountProvider).value?.platform ??
      ref.watch(activeGuestPlatformProvider),
);

final kugouOfficialPcmProvider = Provider<KugouOfficialPcmController>((ref) {
  final owner = ref.watch(platformAccountProvider).value;
  final platform = ref.watch(_pcmPlatformProvider);
  final handler = ref.watch(audioHandlerProvider);
  final preferences = ref.watch(sharedPreferencesProvider);
  final preferenceKey = 'local_pcm_effect_${platform?.name}';
  final access = ref.watch(kugouEffectAccessProvider);
  final trials = ref.watch(kugouEffectTrialRepositoryProvider);
  // Both platforms play through the same Windows PCM engine. Android keeps
  // the existing official bridge and its licensed-preset checks.
  final desktop =
      isWindowsDesktop &&
          (platform == MusicPlatform.netease || platform == MusicPlatform.kugou)
      ? WindowsSoundEffects(handler.windowsSoundPlayingPosition)
      : null;
  final controller = KugouOfficialPcmController(
    selectNative: desktop?.select ?? handler.setKugouAudioEffect,
    selectLicensed: (id, expiry) =>
        handler.setKugouAudioEffect(id, validUntil: expiry),
    readAccess: (id) => access.require(owner!, id),
    claimTrial: (activity) => trials.claim(owner!, activity),
    canUsePlus: () async =>
        !kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        (await const MethodChannel(
              'com.ryanheise.just_audio.methods',
            ).invokeMethod<bool>('mestingKugouPlusAvailable') ??
            false),
    readNative: desktop?.status ?? handler.kugouAudioEffectStatus,
    ownerCurrent: () =>
        ref.mounted &&
        (platform == MusicPlatform.kugou ||
            platform == MusicPlatform.netease) &&
        ref.read(_pcmPlatformProvider) == platform &&
        identical(ref.read(platformAccountProvider).value, owner),
    allowLicensed: !isWindowsDesktop && owner?.platform == MusicPlatform.kugou,
    saveSelection: (id) => preferences.setString(preferenceKey, id ?? ''),
  );
  ref.onDispose(controller.dispose);
  final saved = preferences.getString(preferenceKey);
  if (availableKugouPcmEffectIds.contains(saved)) {
    // Queue restoration after disposal of the previous scope. The handler
    // serializes native requests, including the previous scope's clear.
    scheduleMicrotask(() => unawaited(controller.restore(saved!)));
  }
  return controller;
});

class KugouOfficialPcmController extends ChangeNotifier {
  KugouOfficialPcmController({
    required this.selectNative,
    required this.readNative,
    required this.ownerCurrent,
    this.selectLicensed,
    this.readAccess,
    this.claimTrial,
    this.canUsePlus,
    this.allowLicensed = true,
    this.saveSelection,
    this.pollInterval = const Duration(seconds: 2),
  });

  final KugouPcmSelection selectNative;
  final KugouPcmStatus readNative;
  final bool Function() ownerCurrent;
  final Future<Map<String, Object?>> Function(String, DateTime)? selectLicensed;
  final Future<DateTime> Function(String)? readAccess;
  final Future<KugouEffectTrialStatus> Function(KugouEffectTrialActivity)?
  claimTrial;
  final Future<bool> Function()? canUsePlus;
  final bool allowLicensed;
  final Future<bool> Function(String?)? saveSelection;
  final Duration pollInterval;
  String? selectedId;
  String? failure;
  bool processing = false;
  bool busy = false;
  bool _closed = false;
  int _epoch = 0;
  Timer? _timer;

  Future<void> restore(String id) => _select(id, persist: false);

  Future<void> select(String? id, {KugouEffectTrialActivity? trial}) =>
      _select(id, trial: trial, persist: true);

  Future<void> _select(
    String? id, {
    KugouEffectTrialActivity? trial,
    required bool persist,
  }) async {
    if (_closed || busy || !ownerCurrent()) return;
    if (id != null && !kugouSupportedPcmEffectIds.contains(id)) {
      throw ArgumentError('Unsupported official PCM recipe');
    }
    if (kugouLicensedPcmEffectIds.contains(id) && !allowLicensed) return;
    final epoch = ++_epoch;
    busy = true;
    failure = null;
    notifyListeners();
    try {
      final licensed = kugouLicensedPcmEffectIds.contains(id);
      Map<String, Object?> result;
      if (licensed) {
        if (id == 'A18' && canUsePlus != null && !await canUsePlus!()) {
          throw const KugouOfficialException('当前设备无法加载这款音效的官方推理库');
        }
        if (_closed || epoch != _epoch || !ownerCurrent()) return;
        if (readAccess == null || selectLicensed == null) {
          throw const KugouOfficialException('暂未确认该账号的音效权益');
        }
        if (trial != null) {
          if ((id != 'A17' && id != 'A18') ||
              trial.sound != kugouOfficialEffectSoundKey(id!) ||
              claimTrial == null) {
            throw const KugouOfficialException('这项试听与当前音效不匹配');
          }
          final grant = await claimTrial!(trial);
          if (_closed || epoch != _epoch || !ownerCurrent()) return;
          if (grant.phase != KugouEffectTrialPhase.active) {
            throw const KugouOfficialException('酷狗暂未确认试听领取成功');
          }
        }
        final expiry = await readAccess!(id!);
        if (_closed || epoch != _epoch || !ownerCurrent()) return;
        result = await selectLicensed!(id, expiry);
      } else {
        result = await selectNative(id);
      }
      if (_closed || epoch != _epoch || !ownerCurrent()) return;
      if (result['failure'] != '' ||
          (id != null &&
              (result['configured'] != true || result['effectId'] != id))) {
        failure = switch (result['failure']) {
          'unsupported_effect_runtime' => '当前设备无法加载这款音效的官方推理库',
          'desktop_effect_unavailable' => '桌面音效处理器暂不可用，请重启应用后重试',
          _ => '这款音效暂未能加载，请重试',
        };
        processing = false;
        return;
      }
      selectedId = id;
      _acceptStatus(result);
      _timer?.cancel();
      if (id != null) _timer = Timer(pollInterval, () => unawaited(refresh()));
      if (persist && (id == null || availableKugouPcmEffectIds.contains(id))) {
        final saved = await saveSelection?.call(id);
        if (saved == false && !_closed && ownerCurrent()) {
          failure = '音效已应用，但本机未能保存选择';
        }
      }
    } on KugouOfficialException catch (error) {
      if (!_closed && epoch == _epoch && ownerCurrent()) {
        failure = error.message;
        processing = false;
      }
    } on Object {
      if (!_closed && epoch == _epoch) {
        failure = '这款音效暂未能加载，请重试';
        processing = false;
      }
    } finally {
      if (!_closed && epoch == _epoch) {
        busy = false;
        notifyListeners();
      }
    }
  }

  void _acceptStatus(Map<String, Object?> result) {
    final error = result['failure'];
    failure = switch (error) {
      'unsupported_pcm' => '这款音效暂不支持当前音频格式',
      'unknown_output_route' => '正在确认播放设备，声音保持正常播放',
      'effect_access_expired' => '音效权益需要重新确认，请重新应用',
      final String value when value.isNotEmpty => '音效处理未完成，请重新应用',
      _ => null,
    };
    processing =
        failure == null &&
        selectedId != null &&
        result['appliedId'] == selectedId &&
        result['processedFrames'] is num &&
        (result['processedFrames'] as num) > 0;
  }

  Future<void> refresh() async {
    if (_closed || selectedId == null || !ownerCurrent()) return;
    _timer?.cancel();
    final epoch = _epoch;
    try {
      final result = await readNative();
      if (_closed || epoch != _epoch || !ownerCurrent()) return;
      _acceptStatus(result);
      notifyListeners();
    } on Object {
      if (!_closed && epoch == _epoch) {
        failure = '音效状态暂不可用，请重新应用';
        processing = false;
        notifyListeners();
      }
    } finally {
      if (!_closed && epoch == _epoch && selectedId != null && ownerCurrent()) {
        _timer = Timer(pollInterval, () => unawaited(refresh()));
      }
    }
  }

  @override
  void dispose() {
    _closed = true;
    _epoch++;
    _timer?.cancel();
    unawaited(selectNative(null).then<void>((_) {}, onError: (Object _) {}));
    super.dispose();
  }
}
