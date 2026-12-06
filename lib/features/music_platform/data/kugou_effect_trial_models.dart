/// The same identifier may be used by different sound families. Use both
/// fields before attaching an official trial to a catalogue entry.
typedef KugouEffectSoundKey = ({String id, int type});

KugouEffectSoundKey kugouOfficialEffectSoundKey(String id) => (id: id, type: 1);

enum KugouEffectTrialPhase { unknown, unavailable, claimable, active, expired }

class KugouEffectTrialStatus {
  const KugouEffectTrialStatus(this.phase, {this.activity, this.expiresAt});

  final KugouEffectTrialPhase phase;
  final KugouEffectTrialActivity? activity;
  final DateTime? expiresAt;
}

class KugouEffectTrialActivity {
  const KugouEffectTrialActivity._({
    required this.sound,
    required this.id,
    required this.maxReceives,
    required this.startsAt,
    required this.endsAt,
  });

  final KugouEffectSoundKey sound;
  final int id;
  final int maxReceives;
  final DateTime? startsAt;
  final DateTime? endsAt;

  static KugouEffectTrialActivity? _parse(Map row) {
    final sound = _sound(row);
    final id = kugouEffectInt(row['trial_activity_id']);
    final max = kugouEffectInt(row['max_recv_times']);
    if (sound == null || id == null || id <= 0 || max == null || max < 0) {
      return null;
    }
    return KugouEffectTrialActivity._(
      sound: sound,
      id: id,
      maxReceives: max,
      startsAt: kugouEffectTrialTime(row['activity_begin_time']),
      endsAt: kugouEffectTrialTime(row['activity_end_time']),
    );
  }

  bool _contains(DateTime now) =>
      startsAt != null &&
      endsAt != null &&
      !now.isBefore(startsAt!) &&
      now.isBefore(endsAt!);
}

/// Fields shared by the list's `user_rights` rows and the check response.
class KugouEffectTrialGrant {
  const KugouEffectTrialGrant._({
    required this.sound,
    required this.receives,
    required this.activityId,
    required this.startsAt,
    required this.endsAt,
  });

  final KugouEffectSoundKey sound;
  final int receives;
  final int? activityId;
  final DateTime? startsAt;
  final DateTime? endsAt;

  static KugouEffectTrialGrant? parse(Map row) {
    final sound = _sound(row);
    final receives = kugouEffectInt(row['activity_recv_times']);
    if (sound == null || receives == null || receives < 0) return null;
    return KugouEffectTrialGrant._(
      sound: sound,
      receives: receives,
      activityId: kugouEffectInt(row['recv_activity_id']),
      startsAt: kugouEffectTrialTime(row['trial_begin_time']),
      endsAt: kugouEffectTrialTime(row['trial_end_time']),
    );
  }

  KugouEffectTrialStatus statusAt(
    DateTime now, {
    KugouEffectTrialActivity? activity,
  }) {
    if (receives <= 0 || startsAt == null || endsAt == null) {
      return const KugouEffectTrialStatus(KugouEffectTrialPhase.unknown);
    }
    if (!now.isBefore(endsAt!)) {
      return KugouEffectTrialStatus(
        KugouEffectTrialPhase.expired,
        activity: activity,
        expiresAt: endsAt,
      );
    }
    return KugouEffectTrialStatus(
      now.isBefore(startsAt!)
          ? KugouEffectTrialPhase.unknown
          : KugouEffectTrialPhase.active,
      activity: activity,
      expiresAt: endsAt,
    );
  }
}

/// An account-specific trial listing. A missing trial is not a statement
/// about membership, paid access, or whether the player can process the sound.
class KugouEffectTrialSnapshot {
  const KugouEffectTrialSnapshot._(
    this._activities,
    this._grants,
    this._serverTime,
    this._receivedAt,
    this._complete,
  );

  final List<KugouEffectTrialActivity> _activities;
  final List<KugouEffectTrialGrant> _grants;
  final DateTime? _serverTime;
  final DateTime _receivedAt;
  final bool _complete;

  factory KugouEffectTrialSnapshot.parse(Map data, DateTime receivedAt) {
    final rights = data['rights'];
    final userRights = data['user_rights'];
    if (rights is! List || userRights is! List) {
      throw const FormatException('Invalid Kugou trial listing');
    }
    final activities = <KugouEffectTrialActivity>[];
    final grants = <KugouEffectTrialGrant>[];
    for (final row in rights.whereType<Map>()) {
      final activity = KugouEffectTrialActivity._parse(row);
      if (activity != null) activities.add(activity);
    }
    for (final row in userRights.whereType<Map>()) {
      final grant = KugouEffectTrialGrant.parse(row);
      if (grant != null) grants.add(grant);
    }
    return KugouEffectTrialSnapshot._(
      List.unmodifiable(activities),
      List.unmodifiable(grants),
      kugouEffectTrialTime(data['server_time']),
      receivedAt,
      activities.length == rights.length && grants.length == userRights.length,
    );
  }

  KugouEffectTrialStatus forSound(
    KugouEffectSoundKey sound, {
    required DateTime now,
  }) {
    final serverNow = serverTimeAt(now);
    if (serverNow == null) {
      return const KugouEffectTrialStatus(KugouEffectTrialPhase.unknown);
    }
    final activities = _activities.where((a) => a.sound == sound);
    final grants = _grants.where((g) => g.sound == sound && g.receives > 0);
    KugouEffectTrialStatus? expired;
    var ambiguousGrant = false;
    for (final grant in grants) {
      final activity = activities
          .where((a) => a.id == grant.activityId)
          .firstOrNull;
      final status = grant.statusAt(serverNow, activity: activity);
      if (status.phase == KugouEffectTrialPhase.active) return status;
      if (status.phase == KugouEffectTrialPhase.expired) expired = status;
      if (status.phase == KugouEffectTrialPhase.unknown) ambiguousGrant = true;
    }
    if (ambiguousGrant || !_complete) {
      return const KugouEffectTrialStatus(KugouEffectTrialPhase.unknown);
    }
    for (final activity in activities) {
      final used = grants.any(
        (g) => g.activityId == null || g.activityId == activity.id,
      );
      if (!used && activity.maxReceives > 0 && activity._contains(serverNow)) {
        return KugouEffectTrialStatus(
          KugouEffectTrialPhase.claimable,
          activity: activity,
        );
      }
    }
    return expired ??
        KugouEffectTrialStatus(
          activities.any((a) => a.startsAt == null || a.endsAt == null)
              ? KugouEffectTrialPhase.unknown
              : KugouEffectTrialPhase.unavailable,
        );
  }

  /// Trial expiry follows the service's clock. A host clock moving backwards
  /// requires another read before an active grant can be confirmed.
  DateTime? serverTimeAt(DateTime now) {
    final elapsed = now.difference(_receivedAt);
    if (elapsed.isNegative) return null;
    return _serverTime?.add(elapsed);
  }
}

KugouEffectSoundKey? _sound(Map row) {
  final value = row['sound_id'];
  final id = value is String || value is int ? '$value'.trim() : '';
  final type = kugouEffectInt(row['sound_type']);
  if (id.isEmpty || type == null || type <= 0) return null;
  return (id: id, type: type);
}

int? kugouEffectInt(Object? value) => switch (value) {
  int() => value,
  String() => int.tryParse(value),
  _ => null,
};

DateTime? kugouEffectTrialTime(Object? value) {
  final epoch = kugouEffectInt(value);
  if (epoch != null && epoch >= 946684800 && epoch <= 4102444800) {
    return DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true);
  }
  // The official client uses SimpleDateFormat("yyyy-MM-dd HH:mm:ss",
  // Locale.CHINA) with the current device time zone for wall-clock strings.
  if (value is! String) return null;
  final parts = RegExp(
    r'^(\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2}):(\d{2})(?:Z|[+-]\d\d:?\d\d)?$',
  ).firstMatch(value);
  if (parts == null) return null;
  final year = int.parse(parts[1]!);
  final month = int.parse(parts[2]!);
  final day = int.parse(parts[3]!);
  final calendar = DateTime.utc(year, month, day);
  if (calendar.year != year ||
      calendar.month != month ||
      calendar.day != day ||
      int.parse(parts[4]!) > 23 ||
      int.parse(parts[5]!) > 59 ||
      int.parse(parts[6]!) > 59) {
    return null;
  }
  final parsed = DateTime.tryParse(value);
  if (parsed == null || parsed.year < 2000 || parsed.year > 2100) return null;
  return parsed;
}
