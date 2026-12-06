import '../../../core/security/retained_credential_vault.dart';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../../core/security/retained_secure_storage.dart';
import '../domain/platform_session.dart';

/// Cookies never occupy Kugou's token field or its secure-storage key. The
/// public identity uses a digest only to reject work from a replaced login.
class NeteaseSession {
  const NeteaseSession({
    required this.userId,
    required this.cookies,
    required this.deviceId,
    this.nickname = '',
    this.avatarUrl = '',
  });
  final String userId, deviceId, nickname, avatarUrl;
  final Map<String, String> cookies;

  String get credentialId =>
      sha256.convert(utf8.encode(cookies['MUSIC_U'] ?? '')).toString();
  PlatformSession get identity => PlatformSession(
    userId: userId,
    token: credentialId,
    nickname: nickname,
    avatarUrl: avatarUrl,
    platform: MusicPlatform.netease,
  );

  Map<String, Object?> toJson() => {
    'userId': userId,
    'cookies': cookies,
    'deviceId': deviceId,
    'nickname': nickname,
    'avatarUrl': avatarUrl,
  };

  factory NeteaseSession.fromJson(Map<String, dynamic> json) {
    final cookies = Map<String, String>.from(json['cookies'] as Map);
    final userId = '${json['userId'] ?? ''}';
    final device = '${json['deviceId'] ?? ''}';
    if (userId.isEmpty ||
        device.isEmpty ||
        (cookies['MUSIC_U'] ?? '').isEmpty) {
      throw const FormatException('网易云登录凭证不完整');
    }
    return NeteaseSession(
      userId: userId,
      cookies: Map.unmodifiable(cookies),
      deviceId: device,
      nickname: '${json['nickname'] ?? ''}',
      avatarUrl: PlatformSession.picture(json['avatarUrl']),
    );
  }
}

abstract interface class NeteaseSessionStore {
  Future<NeteaseSession?> read();
  Future<void> write(NeteaseSession session);
  Future<void> clear();
}

abstract interface class NeteaseAccountCollection
    implements NeteaseSessionStore {
  Future<List<PlatformSession>> accounts();
  Future<NeteaseSession?> account(String userId);
  Future<CredentialRecoveryWrite> stage(NeteaseSession session);
}

abstract interface class NeteaseVerifiedLoginRecovery {
  Future<CredentialRecoveryWrite> recoverVerifiedLogin(NeteaseSession session);
}

class SecureNeteaseSessionStore
    implements NeteaseAccountCollection, NeteaseVerifiedLoginRecovery {
  const SecureNeteaseSessionStore({
    FlutterSecureStorage storage = retainedSecureStorage,
    FlutterSecureStorage? recoveryStorage,
  }) : _storage = storage,
       _recovery = recoveryStorage;
  static const key = 'mesting_music_platform_netease_session_v1';
  final FlutterSecureStorage _storage;
  final FlutterSecureStorage? _recovery;
  RetainedCredentialVault get _vault =>
      RetainedCredentialVault(_storage, recovery: _recovery);

  Future<_NeteaseAccounts> _decode(String? encoded) => encoded == null
      ? Future.value(const _NeteaseAccounts(null, {}))
      : _vault.decode(key, () => _NeteaseAccounts.decode(encoded));

  Future<_NeteaseAccounts> _snapshot() async => _decode(await _vault.read(key));

  @override
  Future<NeteaseSession?> read() async => (await _snapshot()).selected;

  /// Background receipts reopen the committed slot and never select an account.
  Future<NeteaseSession?> readRetained() async =>
      (await _decode(await _vault.readFresh(key))).selected;

  @override
  Future<List<PlatformSession>> accounts() async =>
      (await _snapshot()).rows.values.map((row) => row.identity).toList();

  @override
  Future<NeteaseSession?> account(String userId) async =>
      (await _snapshot()).rows[userId];

  @override
  Future<CredentialRecoveryWrite> stage(NeteaseSession session) async {
    final previous = await _vault.read(key);
    final snapshot = await _decode(previous);
    await _vault.write(key, snapshot.withSelected(session).encode());
    return CredentialRecoveryWrite(
      () => previous == null ? _vault.clear(key) : _vault.write(key, previous),
    );
  }

  @override
  Future<void> write(NeteaseSession session) async {
    await stage(session);
  }

  @override
  Future<CredentialRecoveryWrite> recoverVerifiedLogin(
    NeteaseSession session,
  ) async {
    // A readable collection survives a verified credential recovery. The
    // vault keeps unreadable primary bytes independently of the recovery slot.
    _NeteaseAccounts snapshot;
    try {
      snapshot = await _snapshot();
    } on Exception {
      snapshot = const _NeteaseAccounts(null, {});
    }
    return _vault.recover(key, snapshot.withSelected(session).encode());
  }

  @override
  Future<void> clear() async {
    final snapshot = await _snapshot();
    final remaining = {...snapshot.rows}..remove(snapshot.active);
    if (remaining.isEmpty) {
      await _vault.clear(key);
      return;
    }
    await _vault.write(key, _NeteaseAccounts(null, remaining).encode());
  }
}

/// A single encrypted record commits the selection and its credentials
/// together. The original single-session format remains readable.
class _NeteaseAccounts {
  const _NeteaseAccounts(this.active, this.rows);
  final String? active;
  final Map<String, NeteaseSession> rows;

  NeteaseSession? get selected => rows[active];

  factory _NeteaseAccounts.decode(String encoded) {
    final data = jsonDecode(encoded) as Map<String, dynamic>;
    if (!data.containsKey('accounts')) {
      final session = NeteaseSession.fromJson(data);
      return _NeteaseAccounts(session.userId, {session.userId: session});
    }
    if (data['schema'] != 2 || data['accounts'] is! List) {
      throw const FormatException('网易云本机账号记录格式不正确');
    }
    final rows = <String, NeteaseSession>{};
    for (final value in data['accounts'] as List<dynamic>) {
      final session = NeteaseSession.fromJson(value as Map<String, dynamic>);
      rows[session.userId] = session;
    }
    final active = data['active'] as String?;
    if (active != null && !rows.containsKey(active)) {
      throw const FormatException('网易云本机账号选择不完整');
    }
    return _NeteaseAccounts(active, rows);
  }

  _NeteaseAccounts withSelected(NeteaseSession session) =>
      _NeteaseAccounts(session.userId, {...rows, session.userId: session});

  String encode() {
    final session = selected;
    if (rows.length == 1 && session != null)
      return jsonEncode(session.toJson());
    return jsonEncode({
      'schema': 2,
      'active': active,
      'accounts': [for (final row in rows.values) row.toJson()],
    });
  }
}
