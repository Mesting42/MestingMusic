import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../domain/platform_session.dart';
import 'kugou_effect_api.dart';
import 'kugou_effect_trial_repository.dart';
import 'kugou_official_api.dart';

final kugouEffectAccessProvider = Provider<KugouEffectAccess>((ref) {
  return KugouEffectAccess(
    ref.watch(kugouEffectApiProvider),
    ref.watch(kugouEffectTrialRepositoryProvider),
  );
});

/// Resolves a grant for the exact account and effect. Catalog trial type is
/// a sound-family identifier and does not grant membership.
class KugouEffectAccess {
  const KugouEffectAccess(this._api, this._trials);
  final KugouEffectApi _api;
  final KugouEffectTrialRepository _trials;

  Future<DateTime> require(PlatformSession owner, String id) async {
    _api.checkOwner(owner, trial: true);
    if (id == 'A17' || id == 'A18') {
      // An existing trial remains usable if the VIP service is unavailable.
      // Looking up eligibility never redeems a trial activity.
      try {
        final snapshot = await _trials.list(owner);
        final now = _api.now();
        final grant = snapshot.forSound(
          kugouOfficialEffectSoundKey(id),
          now: now,
        );
        final serverNow = snapshot.serverTimeAt(now);
        if (grant.phase == KugouEffectTrialPhase.active &&
            grant.expiresAt != null &&
            serverNow != null) {
          return now.add(grant.expiresAt!.difference(serverNow));
        }
      } on KugouOfficialException {
        _api.checkOwner(owner, trial: true);
      } on FormatException {
        _api.checkOwner(owner, trial: true);
      } on http.ClientException {
        _api.checkOwner(owner, trial: true);
      } on TimeoutException {
        _api.checkOwner(owner, trial: true);
      }
    }
    final data = await _api.request(KugouEffectRoute.vipDetail, owner: owner);
    final now = _api.now();
    if (data is! Map ||
        kugouEffectInt(data['userid']) != int.parse(owner.userId)) {
      throw const KugouOfficialException('酷狗未确认当前账号的音效权益');
    }
    final legacy = kugouEffectInt(data['vip_type']);
    final rights = kugouEffectInt(data['user_type']);
    final tone = data['tone_info'] is Map
        ? (data['tone_info'] as Map)['tone_packet']
        : null;
    // Official e0.a uses user_type bit 16; e0.b uses the distinct legacy
    // vip_type 6. Both also accept valid tone-packet entitlements.
    final serverNow = kugouEffectTrialTime(data['servertime']) ?? now;
    final premium = id == 'A14' || id == 'A16' || id == 'A18';
    final membershipEnd = kugouEffectTrialTime(
      premium
          ? data['su_vip_end_time'] ?? data['svip_end_time']
          : data['vip_end_time'],
    );
    final tierAllowed = premium
        ? rights != null && rights >= 0 && (rights & 16) != 0
        : legacy == 6;
    if (tierAllowed &&
        (membershipEnd == null || membershipEnd.isAfter(serverNow))) {
      // Keep a short lease when the membership response omits expiry.
      // An explicit expiry can safely cover longer listening sessions.
      return now.add(_lease(serverNow, membershipEnd));
    }
    if (tone is Map) {
      for (final (flag, end) in [
        ('result', 'end_time'),
        ('ad_tone_result_dt', 'ad_tone_end_time_dt'),
      ]) {
        final expires = kugouEffectTrialTime(tone[end]);
        if (kugouEffectInt(tone[flag]) == 1 &&
            expires != null &&
            expires.isAfter(serverNow)) {
          return now.add(_lease(serverNow, expires));
        }
      }
    }
    throw const KugouOfficialException('当前酷狗账号暂无这款音效的可用权益');
  }

  Duration _lease(DateTime now, DateTime? expiry) {
    return expiry?.difference(now) ?? const Duration(minutes: 15);
  }
}
