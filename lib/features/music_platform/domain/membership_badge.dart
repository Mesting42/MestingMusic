/// Display tiers are official facts; local presentation never grants rights.
enum MembershipBadgeTier { vip, svip, supreme, musicPackage }

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

/// Verified membership metadata. A successful read with no active product has
/// a null tier. A failed or unrecognized response has no snapshot at all.
class NeteaseMembershipInfo {
  const NeteaseMembershipInfo({this.tier, this.level, this.expiresAt});

  final MembershipBadgeTier? tier;
  final int? level;
  final DateTime? expiresAt;

  static NeteaseMembershipInfo? parse(
    Map<String, dynamic> payload,
    DateTime now, {
    String? accountId,
  }) {
    if (payload['code'] case final Object code when '$code' != '200') {
      return null;
    }
    final data = _map(payload['data']);
    final uid = data['userId'];
    if (accountId != null && uid != null && '$uid' != accountId) return null;

    final serverTime = int.tryParse('${data['now']}') ?? 0;
    final deviceTime = now.millisecondsSinceEpoch;
    final checkedAt = serverTime > deviceTime ? serverTime : deviceTime;
    var known = false;
    var malformed = false;
    for (final (key, tier, productCodes) in const [
      ('redplus', MembershipBadgeTier.svip, {300}),
      ('associator', MembershipBadgeTier.vip, {100}),
      ('musicPackage', MembershipBadgeTier.musicPackage, {210, 220, 230}),
    ]) {
      if (!data.containsKey(key)) continue;
      final raw = data[key];
      if (raw == null) {
        // The Android client models an absent product as no product rights.
        known = true;
        continue;
      }
      final row = _map(raw);
      final millis = int.tryParse('${row['expireTime']}');
      final expiry = millis != null && millis.abs() <= 8640000000000000
          ? millis
          : null;
      final code = int.tryParse('${row['vipCode']}');
      final rights = switch (row['rights']) {
        true || 1 || '1' || 'true' => true,
        false || 0 || '0' || 'false' => false,
        _ => null,
      };
      // The native member response uses a product code and expiry. The
      // website can return the older rights flag. Growth levels prove neither.
      final bool? active = code != null
          ? (code <= 0
                ? false
                : !productCodes.contains(code) || expiry == null
                ? null
                : expiry > checkedAt)
          : rights == null
          ? null
          : rights && (expiry == null || expiry > checkedAt);
      if (active == null) {
        malformed = true;
        continue;
      }
      known = true;
      if (!active) continue;
      final productLevel = int.tryParse('${row['vipLevel']}') ?? 0;
      final growthLevel = int.tryParse('${data['redVipLevel']}') ?? 0;
      final level = growthLevel > 0 ? growthLevel : productLevel;
      return NeteaseMembershipInfo(
        tier: tier,
        level: level > 0 ? level : null,
        expiresAt: expiry == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(expiry),
      );
    }
    return known && !malformed ? const NeteaseMembershipInfo() : null;
  }
}

MembershipBadgeTier? neteaseMembershipTier(
  Map<String, dynamic> payload,
  DateTime now,
) => NeteaseMembershipInfo.parse(payload, now)?.tier;

/// Only explicitly active, unexpired platform products receive a badge.
MembershipBadgeTier? kugouMembershipTier(
  Map<String, dynamic> payload,
  DateTime now,
) {
  final data = _map(payload['data']);
  final rows = data['busi_vip'];
  if (rows is! List) return null;
  var vip = false;
  for (final row in rows.whereType<Map>()) {
    if ('${row['is_vip']}' != '1') continue;
    final end = DateTime.tryParse(
      '${row['vip_end_time'] ?? ''}'.replaceFirst(' ', 'T'),
    );
    if (end != null && !end.isAfter(now)) continue;
    if ('${row['product_type']}' == 'svip') return MembershipBadgeTier.svip;
    if ({'vip', 'tvip'}.contains('${row['product_type']}')) vip = true;
  }
  return vip ? MembershipBadgeTier.vip : null;
}
