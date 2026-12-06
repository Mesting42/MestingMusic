import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/persistence/app_preferences.dart';
import '../../../core/platform/windows_desktop.dart';

enum NeteaseProfileField { status, relations, level, duration }

const neteaseProfileCacheLifetime = Duration(minutes: 15);

final neteaseProfileCacheProvider = Provider<NeteaseProfileCache?>((ref) {
  if (!isWindowsDesktop) return null;
  return NeteaseProfileCache(ref.watch(sharedPreferencesProvider));
});

typedef ProfileCacheValue = ({Object? value, DateTime readAt});

/// Stores only profile display fields. Each account and field has its own
/// timestamp so a partial refresh cannot erase or age another value.
class NeteaseProfileCache {
  NeteaseProfileCache(this.preferences, {DateTime Function()? now})
    : now = now ?? DateTime.now;

  final SharedPreferences preferences;
  final DateTime Function() now;
  final _values = <String, ProfileCacheValue>{};
  final _revisions = <String, int>{};

  String _key(String owner, NeteaseProfileField field) =>
      'windows.netease.profile.v1.$owner.${field.name}';

  ProfileCacheValue? read(String owner, NeteaseProfileField field) {
    final key = _key(owner, field);
    if (_values[key] case final value?) return value;
    final raw = preferences.getString(key);
    if (raw == null) return null;
    try {
      final json = jsonDecode(raw);
      if (json is! Map || json['readAt'] is! int) return null;
      return _values[key] = (
        value: json['value'],
        readAt: DateTime.fromMillisecondsSinceEpoch(json['readAt'] as int),
      );
    } on FormatException {
      return null;
    }
  }

  bool isStale(String owner, NeteaseProfileField field) {
    final snapshot = read(owner, field);
    return snapshot == null || !fresh(snapshot.readAt);
  }

  bool fresh(DateTime readAt) {
    final age = now().difference(readAt);
    return !age.isNegative && age < neteaseProfileCacheLifetime;
  }

  void _save(String key, ProfileCacheValue snapshot) {
    _values[key] = snapshot;
    _revisions[key] = (_revisions[key] ?? 0) + 1;
    unawaited(
      preferences
          .setString(
            key,
            jsonEncode({
              'readAt': snapshot.readAt.millisecondsSinceEpoch,
              'value': snapshot.value,
            }),
          )
          .then<void>((_) {}, onError: (Object _) {}),
    );
  }

  void store(
    String owner,
    NeteaseProfileField field,
    Object? value, {
    DateTime? readAt,
  }) => _save(_key(owner, field), (value: value, readAt: readAt ?? now()));

  void markStale(String owner, NeteaseProfileField field) {
    final key = _key(owner, field);
    final old = read(owner, field);
    if (old != null) {
      _save(key, (
        value: old.value,
        readAt: DateTime.fromMillisecondsSinceEpoch(0),
      ));
    } else {
      _revisions[key] = (_revisions[key] ?? 0) + 1;
    }
  }

  /// Retain the FutureProvider contract. Stale snapshots are displayed while
  /// a live read runs, and an interrupted or superseded read cannot commit.
  Future<T> load<T>(
    Ref ref,
    String owner,
    NeteaseProfileField field, {
    required T Function(Object?) decode,
    required Object? Function(T) encode,
    required Future<T> Function() fetch,
    bool Function(T)? canStore,
  }) async {
    final key = _key(owner, field);
    final cached = read(owner, field);
    final revision = _revisions[key] ?? 0;
    Future<(T, bool)> refresh() async {
      final latest = await fetch();
      final updated =
          ref.mounted &&
          (_revisions[key] ?? 0) == revision &&
          (canStore?.call(latest) ?? true);
      if (updated) store(owner, field, encode(latest));
      return (latest, updated);
    }

    if (cached == null) return (await refresh()).$1;
    if (!fresh(cached.readAt)) {
      unawaited(
        refresh().then<void>(
          (result) {
            if (result.$2 && ref.mounted) ref.invalidateSelf();
          },
          onError: (Object _) {
            // A failed revalidation leaves the last successful snapshot visible.
          },
        ),
      );
    }
    return decode(cached.value);
  }
}
