import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/platform_session.dart';
import 'kugou_effect_api.dart';
import 'kugou_effect_trial_models.dart' show kugouEffectInt;

/// One selected sound configuration in the official account's tab settings.
/// Additional processing data stays opaque until the corresponding runtime
/// can validate its own parameter schema.
class KugouEffectCloudChoice {
  const KugouEffectCloudChoice({
    required this.tabId,
    required this.effectType,
    required this.effectId,
    required this.enabled,
  });

  final int tabId, effectType;
  final String effectId;
  final bool enabled;
}

final kugouEffectCloudRepositoryProvider = Provider<KugouEffectCloudRepository>(
  (ref) => KugouEffectCloudRepository(ref.watch(kugouEffectApiProvider)),
);

/// Native CloudApi.pullGeneralSwitch returns the selected configuration for
/// each account tab. Reads leave the local audio runtime under its current
/// owner. Recent sound files are owned by the official application's cache.
class KugouEffectCloudRepository {
  const KugouEffectCloudRepository(this._api);

  final KugouEffectApi _api;

  Future<List<KugouEffectCloudChoice>> selectedSettings(
    PlatformSession owner,
  ) async {
    final data = await _api.request(
      KugouEffectRoute.cloudSettings,
      owner: owner,
    );
    if (data is! Map || data['tab'] is! List) {
      throw const FormatException('Invalid Kugou cloud sound settings');
    }
    final choices = <KugouEffectCloudChoice>[];
    for (final row in data['tab'] as List) {
      if (row is! Map) {
        throw const FormatException('Invalid Kugou cloud sound tab');
      }
      final tabId = kugouEffectInt(row['tab_id']);
      final type = kugouEffectInt(row['eq_type']);
      final open = kugouEffectInt(row['is_open']);
      final rawId = row['eq_id'];
      if (tabId == null ||
          tabId < 0 ||
          type == null ||
          type < 0 ||
          (open != 0 && open != 1) ||
          (rawId is! String && rawId is! int)) {
        throw const FormatException('Invalid Kugou cloud sound selection');
      }
      choices.add(
        KugouEffectCloudChoice(
          tabId: tabId,
          effectType: type,
          effectId: '$rawId',
          enabled: open == 1,
        ),
      );
    }
    return List.unmodifiable(choices);
  }
}
