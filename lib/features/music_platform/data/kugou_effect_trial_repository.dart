import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../domain/platform_session.dart';
import 'kugou_effect_api.dart';
import 'kugou_effect_trial_models.dart';
import 'kugou_official_api.dart';

export 'kugou_effect_trial_models.dart';

final kugouEffectTrialRepositoryProvider = Provider<KugouEffectTrialRepository>(
  (ref) => KugouEffectTrialRepository(ref.watch(kugouEffectApiProvider)),
);

/// Reading the trial list has no redemption side effect. A caller should
/// expose [claim] only after a deliberate user action for a supported sound.
class KugouEffectTrialRepository {
  KugouEffectTrialRepository(this._api);

  final KugouEffectApi _api;
  final _claims = <(String, int)>{};

  Future<KugouEffectTrialSnapshot> list(PlatformSession owner) async {
    final data = _map(
      await _api.request(KugouEffectRoute.trialList, owner: owner),
    );
    return KugouEffectTrialSnapshot.parse(data, _api.now());
  }

  Future<KugouEffectTrialGrant> _check(
    PlatformSession owner,
    KugouEffectTrialActivity activity,
  ) async {
    final data = _map(
      await _api.request(
        KugouEffectRoute.trialCheck,
        owner: owner,
        params: {'trial_activity_id': '${activity.id}'},
      ),
    );
    final grant = KugouEffectTrialGrant.parse(data);
    if (grant == null || grant.sound != activity.sound) {
      throw const FormatException('Kugou trial check returned another sound');
    }
    return grant;
  }

  Future<KugouEffectTrialStatus> claim(
    PlatformSession owner,
    KugouEffectTrialActivity activity,
  ) async {
    _api.checkOwner(owner, trial: true);
    final key = (owner.ownerId, activity.id);
    if (!_claims.add(key)) {
      throw const KugouOfficialException('这项试听正在处理，请稍候');
    }
    try {
      final before = await _check(owner, activity);
      final listing = await list(owner);
      final serverNow = listing.serverTimeAt(_api.now());
      if (serverNow == null) {
        return const KugouEffectTrialStatus(KugouEffectTrialPhase.unknown);
      }
      if (before.receives > 0) {
        return before.statusAt(serverNow, activity: activity);
      }
      // A fresh list protects against applying an old offer after navigation
      // or activity changes. It also provides the authoritative service time.
      final current = listing.forSound(activity.sound, now: _api.now());
      if (current.phase != KugouEffectTrialPhase.claimable ||
          current.activity?.id != activity.id) {
        return current;
      }
      try {
        await _api.request(
          KugouEffectRoute.trialReceive,
          owner: owner,
          body: {
            'trial_activity_id': activity.id,
            'activity_recv_times': 0,
            'group': 202301,
          },
        );
      } on KugouOfficialException catch (error) {
        if (error.serviceCode == 32004) {
          return KugouEffectTrialStatus(
            KugouEffectTrialPhase.expired,
            activity: activity,
          );
        }
        rethrow;
      }
      // The receive DTO carries no sound ID. Read the same activity back
      // before presenting an active grant, and never retry a doubtful POST.
      final after = await _check(owner, activity);
      final confirmedAt = listing.serverTimeAt(_api.now());
      return confirmedAt == null
          ? const KugouEffectTrialStatus(KugouEffectTrialPhase.unknown)
          : after.statusAt(confirmedAt, activity: activity);
    } finally {
      _claims.remove(key);
    }
  }

  static Map _map(Object value) {
    if (value is Map) return value;
    throw const FormatException('Invalid Kugou trial response');
  }
}
