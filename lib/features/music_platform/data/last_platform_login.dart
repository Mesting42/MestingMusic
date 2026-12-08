import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/network/music_network_diagnostics.dart';
import '../../../core/persistence/app_preferences.dart';
import '../../../core/security/android_credential_archive.dart';
import '../../../core/security/credential_failure.dart';
import '../../../core/security/retained_credential_vault.dart';
import '../../../core/security/retained_secure_read.dart';
import '../../../core/security/retained_secure_storage.dart';
import '../domain/platform_session.dart';
import '../netease/netease_session.dart';
import '../qishui/qishui_session.dart';

typedef LastLoginInfo = ({
  MusicPlatform platform,
  String ownerId,
  String nickname,
  String avatarUrl,
});

/// An inactive credential stays in this slot. It is never read by cold-start
/// restore, background requests, source resolution or platform switching.
sealed class LastPlatformLogin {
  const LastPlatformLogin();

  PlatformSession get identity;
  Map<String, Object?> get _credential;

  LastLoginInfo get info => (
    platform: identity.platform,
    ownerId: identity.ownerId,
    nickname: identity.nickname,
    avatarUrl: identity.avatarUrl,
  );
}

class LastKugouLogin extends LastPlatformLogin {
  const LastKugouLogin(this.session, {this.loginMethod});

  final PlatformSession session;
  final String? loginMethod;
  @override
  PlatformSession get identity => session;
  @override
  Map<String, Object?> get _credential => session.toJson();
}

class LastNeteaseLogin extends LastPlatformLogin {
  const LastNeteaseLogin(this.session);

  final NeteaseSession session;
  @override
  PlatformSession get identity => session.identity;
  @override
  Map<String, Object?> get _credential => session.toJson();
}

class LastQishuiLogin extends LastPlatformLogin {
  const LastQishuiLogin(this.session);

  final QishuiSession session;
  @override
  PlatformSession get identity => session.identity;
  @override
  Map<String, Object?> get _credential => session.toJson();
}

const lastLoginSecureStorage = FlutterSecureStorage(
  aOptions: AndroidOptions(
    storageNamespace: 'mesting_last_platform_login_v2',
    resetOnError: false,
    migrateOnAlgorithmChange: false,
  ),
);

class LastPlatformLoginStore {
  const LastPlatformLoginStore({
    FlutterSecureStorage storage = lastLoginSecureStorage,
    FlutterSecureStorage legacy = retainedSecureStorage,
    AndroidCredentialArchive? androidArchive,
  }) : _storage = storage,
       _legacy = legacy,
       _androidArchive = androidArchive;

  static const key = 'mesting_music_platform_last_login_v2';
  static const legacyKey = 'mesting_music_platform_last_login_v1';
  static const _cleared = '{"schema":1,"cleared":true}';
  // A non-secret presence hint avoids opening encrypted storage on an
  // ordinary first launch. It cannot activate an account by itself.
  static const availableKey = 'mesting_has_last_platform_login_v1';
  final FlutterSecureStorage _storage;
  final FlutterSecureStorage _legacy;
  final AndroidCredentialArchive? _androidArchive;
  AndroidCredentialArchive? get _reopen =>
      _androidArchive ??
      (Platform.isAndroid ? const AndroidCredentialArchive() : null);
  RetainedCredentialVault get _legacyVault => RetainedCredentialVault(_legacy);

  Future<String?> _readCurrent() => credentialStep(
    platform: 'other',
    phase: MusicDiagnosticPhase.storageRead,
    run: () => readRetainedSecureValue(_storage, key),
  );

  Future<LastPlatformLogin?> read() async {
    // An explicit clear takes precedence over a readable v1 record. First
    // reads after an upgrade can still use the old slot while it is readable.
    final raw = await _readCurrent() ?? await _legacyVault.read(legacyKey);
    if (raw == null || raw == _cleared) return null;
    return credentialStep(
      platform: 'other',
      phase: MusicDiagnosticPhase.storageDecode,
      run: () async {
        final record = jsonDecode(raw) as Map<String, dynamic>;
        if (record['schema'] != 1) {
          throw const FormatException('Unknown login schema');
        }
        final credential = record['session'] as Map<String, dynamic>;
        return switch (record['platform']) {
          'kugou' => LastKugouLogin(
            PlatformSession.fromJson(credential),
            loginMethod: record['loginMethod'] as String?,
          ),
          'netease' => LastNeteaseLogin(NeteaseSession.fromJson(credential)),
          'qishui' => LastQishuiLogin(QishuiSession.fromJson(credential)),
          _ => throw const FormatException('Unknown login platform'),
        };
      },
    );
  }

  /// Stage only in the standalone namespace. A failed v1 read must not stop
  /// a previously verified current session from being saved on logout.
  Future<CredentialRecoveryWrite> stage(LastPlatformLogin data) async {
    final previous = await _readCurrent();
    final encoded = jsonEncode({
      'schema': 1,
      'platform': data.identity.platform.name,
      'session': data._credential,
      if (data case LastKugouLogin(loginMethod: final method?))
        'loginMethod': method,
    });
    final platform = data.identity.platform.name;
    Future<void> rollback() => previous == null
        ? _storage.delete(key: key)
        : _commit(previous, platform);
    try {
      await _commit(encoded, platform);
    } on Object {
      try {
        await rollback();
      } on Object {
        // Keep the original storage failure, including its verify stage.
      }
      rethrow;
    }
    return CredentialRecoveryWrite(rollback);
  }

  Future<void> write(LastPlatformLogin data) async {
    await stage(data);
  }

  Future<void> _commit(String value, String platform) async {
    await credentialStep(
      platform: platform,
      phase: MusicDiagnosticPhase.storageWrite,
      run: () => _storage.write(key: key, value: value),
    );
    await credentialStep(
      platform: platform,
      phase: MusicDiagnosticPhase.storageVerify,
      run: () async {
        if (await readRetainedSecureValue(_storage, key) != value) {
          throw const CredentialStoreException(
            MusicDiagnosticPhase.storageVerify,
            MusicFailureFamily.io,
          );
        }
        await _reopen?.verifyPrimary(key, value, _storage.aOptions.toMap());
      },
    );
  }

  Future<void> clear() async {
    await _commit(_cleared, 'other');
    try {
      await _legacyVault.clear(legacyKey);
    } on Object {
      // The verified tombstone suppresses an unreadable old record. Never
      // reset the shared legacy store, which can still hold other logins.
    }
  }
}

final lastPlatformLoginStoreProvider = Provider<LastPlatformLoginStore>(
  (ref) => const LastPlatformLoginStore(),
);

/// Widgets receive account labels, never tokens or cookies.
final lastPlatformLoginProvider = FutureProvider.autoDispose<LastLoginInfo?>((
  ref,
) async {
  final preferences = ref.watch(sharedPreferencesProvider);
  if (preferences.getBool(LastPlatformLoginStore.availableKey) != true) {
    return null;
  }
  return (await ref
          .watch(lastPlatformLoginStoreProvider)
          .read()
          .timeout(const Duration(seconds: 5)))
      ?.info;
}, retry: (_, _) => null);
