import 'qishui/qishui_providers.dart';
import 'qishui/qishui_session.dart';
import '../../core/persistence/app_preferences.dart';
import '../../core/network/music_network_diagnostics.dart';
import 'dart:convert';
import 'dart:async';
import '../../core/security/credential_failure.dart';
import '../../core/security/retained_credential_vault.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart' show PlatformException;
import '../../core/network/music_http_client.dart';

import 'data/embedded_music_server.dart';
import 'data/music_platform_api.dart';
import 'data/platform_session_store.dart';
import 'data/kugou_account_store.dart';
import 'data/last_platform_login.dart';
import 'last_platform_login_validation.dart';
import 'domain/platform_session.dart';
import '../../core/performance/frame_timing_probe.dart';
import '../../core/performance/startup_timing_probe.dart';
import '../auth/beta_account_choice.dart';
import '../auth/beta_entry_flow.dart';
import 'netease/netease_providers.dart';
import 'netease/netease_session.dart';
import 'retained_kugou_scope.dart';

final musicServerProvider = Provider<MusicServer>(
  (ref) => EmbeddedMusicServer(),
);
final platformSessionStoreProvider = Provider<PlatformSessionStore>(
  (ref) => SecureKugouAccountStore(),
);

/// 只向页面公开昵称等展示资料，凭据仍由加密仓库及切换协调层持有。
final savedNeteaseAccountsProvider = FutureProvider<List<PlatformSession>>((
  ref,
) async {
  ref.watch(retainedNeteaseEpochProvider);
  final store = ref.watch(neteaseSessionStoreProvider);
  if (store is NeteaseAccountCollection) return store.accounts();
  final session = await store.read();
  return [if (session != null) session.identity];
});

final savedKugouAccountsProvider = FutureProvider<List<KugouSavedAccount>>((
  ref,
) async {
  final store = ref.watch(platformSessionStoreProvider);
  ref.watch(retainedKugouMutationProvider);
  if (store is KugouAccountStore) return (await store.snapshot()).accounts;
  final session = await store.read();
  return session == null
      ? const []
      : [
          KugouSavedAccount(
            userId: session.userId,
            nickname: session.nickname,
            avatarUrl: session.avatarUrl,
          ),
        ];
}, retry: (_, _) => null);
final musicPlatformApiProvider = Provider<MusicPlatformApi>((ref) {
  final client = MusicHttpClient();
  ref.onDispose(client.close);
  return MusicPlatformApi(
    server: ref.watch(musicServerProvider),
    client: client,
    routeAllowed: (path) =>
        ref.read(betaAccountChoiceProvider) != BetaAccountChoice.qishui ||
        path.startsWith('/login/') ||
        path.startsWith('/captcha/') ||
        path.startsWith('/register/'),
  );
});

final platformAccountProvider =
    AsyncNotifierProvider<PlatformAccountController, PlatformSession?>(
      PlatformAccountController.new,
      // Recovery is user-driven after the bounded storage retries. Riverpod's
      // default build retry keeps .future pending on a permanent format error
      // and prevents the explicit fresh-login replacement from proceeding.
      retry: (retryCount, error) => null,
    );

enum LastLoginRestore { restored, expired, unavailable }

class PlatformLogoutFailure implements Exception {
  const PlatformLogoutFailure(this.phase);
  final MusicDiagnosticPhase phase;

  bool get canSkipRemembering =>
      phase == MusicDiagnosticPhase.logoutRecoverySave;

  String get message => switch (phase) {
    MusicDiagnosticPhase.logoutRecoverySave => '本机未能保存「上次登录账号」',
    MusicDiagnosticPhase.logoutPlaybackSave => '暂时无法保存当前播放进度，请重试',
    MusicDiagnosticPhase.logoutCredentialClear => '暂时无法清理当前登录，请重试',
    _ => '退出后的界面状态未完成，请重试',
  };
}

/// A separate controller deliberately never reads authControllerProvider.
/// Storage operations run in order so a slow login write cannot resurrect a
/// credential after a later logout has already removed it.
class PlatformAccountController extends AsyncNotifier<PlatformSession?> {
  Future<void> _pendingMutation = Future<void>.value();
  MusicPlatform? _failedRestorePlatform;

  /// Installed by the application audio binding. Keeping this boundary injected
  /// makes authentication/storage testable without constructing a second player.
  Future<void> Function(String ownerId)? preparePlatformSwitch;
  Future<void> Function(PlatformSession? session)? restorePlaybackAfterSwitch;
  void Function() Function()? holdPreparedDecoderRelease;

  Future<void> _prepare(String ownerId) async {
    await preparePlatformSwitch?.call(ownerId);
  }

  void _publish(PlatformSession? session) {
    _failedRestorePlatform = null;
    // Kugou transports must never see a NetEase cookie or public projection.
    ref.read(musicPlatformApiProvider).session =
        session?.platform == MusicPlatform.kugou ? session : null;
    if (session?.platform != MusicPlatform.netease) {
      ref.read(neteaseApiProvider).configure(null);
    }
    if (session?.platform != MusicPlatform.qishui) {
      ref.read(qishuiApiProvider).configure(null);
    }
    state = AsyncData(session);
  }

  /// Credentials must be active before the destination queue is restored.
  /// Keep the switch pending until the player is ready to show that queue.
  Future<void> _publishSwitch(PlatformSession session) async {
    _publish(session);
    FrameTimingProbe.markTransition('platform_session_published');
    await restorePlaybackAfterSwitch?.call(session);
    FrameTimingProbe.markTransition('platform_playback_restored');
  }

  Future<T> _serialize<T>(Future<T> Function() operation) {
    final result = _pendingMutation.then((_) => operation());
    // Failure must reach the caller, while releasing the queue for retries.
    _pendingMutation = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  @override
  Future<PlatformSession?> build() async {
    _failedRestorePlatform = null;
    {
      ref.listen(betaAccountChoiceProvider, (previous, choice) {
        if (choice == BetaAccountChoice.guest) {
          _publish(null);
        }
      });
      final choice = ref.read(betaAccountChoiceProvider);
      if (choice == BetaAccountChoice.guest) {
        return null;
      }
    }
    final PlatformSession? session;
    final restoreWatch = Stopwatch()..start();
    try {
      if (ref.read(betaAccountChoiceProvider) == BetaAccountChoice.qishui) {
        final saved = await ref
            .read(qishuiSessionStoreProvider)
            .read()
            .timeout(const Duration(seconds: 12));
        ref.read(musicPlatformApiProvider).session = null;
        ref.read(neteaseApiProvider).configure(null);
        ref.read(qishuiApiProvider).configure(saved);
        StartupTimingProbe.mark('account_storage_ready');
        return saved?.identity;
      }
      if (ref.read(betaAccountChoiceProvider) == BetaAccountChoice.netease) {
        final saved = await ref
            .read(neteaseSessionStoreProvider)
            .read()
            .timeout(const Duration(seconds: 12));
        ref.read(musicPlatformApiProvider).session = null;
        ref.read(neteaseApiProvider).configure(saved);
        StartupTimingProbe.mark('account_storage_ready');
        return saved?.identity;
      }
      session = await ref
          .watch(platformSessionStoreProvider)
          .read()
          .timeout(const Duration(seconds: 12));
    } on Object catch (error) {
      StartupTimingProbe.mark('account_storage_failed');
      // A failed platform does not establish that the other platform's store
      // failed. Keep healthy account lists on the ordinary read/write path.
      _failedRestorePlatform =
          ref.read(betaAccountChoiceProvider) == BetaAccountChoice.netease
          ? MusicPlatform.netease
          : ref.read(betaAccountChoiceProvider) == BetaAccountChoice.qishui
          ? MusicPlatform.qishui
          : MusicPlatform.kugou;
      if (error is! CredentialStoreException) {
        MusicNetworkDiagnostics.shared.record(
          platform:
              ref.read(betaAccountChoiceProvider) == BetaAccountChoice.netease
              ? 'netease'
              : ref.read(betaAccountChoiceProvider) == BetaAccountChoice.qishui
              ? 'qishui'
              : 'kugou',
          operation: MusicNetworkOperation.restore,
          outcome: MusicNetworkOutcome.storage,
          elapsedMs: restoreWatch.elapsedMilliseconds,
          phase: error is TimeoutException
              ? MusicDiagnosticPhase.storageRead
              : error is FormatException
              ? MusicDiagnosticPhase.storageDecode
              : MusicDiagnosticPhase.accountPublish,
          family: credentialFailureFamily(error),
        );
      }
      // An opt-in diagnostic records categories only. Exception messages and
      // encrypted/decrypted account values must never enter timing logs.
      if (StartupTimingProbe.enabled) {
        final code = error is PlatformException
            ? '_${error.code.replaceAll(RegExp(r'[^a-zA-Z0-9_]'), '')}'
            : '';
        StartupTimingProbe.mark('account_error_${error.runtimeType}$code');
      }
      rethrow;
    }
    StartupTimingProbe.mark('account_storage_ready');
    if (session != null) {
      // On upgrade, prefer the existing platform identity when no choice was
      // saved by Beta.1. No CloudBase request is needed to make that decision.
      final choice = ref.read(betaAccountChoiceProvider);
      if (choice == BetaAccountChoice.guest) {
        return null;
      }
      await ref
          .read(betaAccountChoiceProvider.notifier)
          .select(BetaAccountChoice.kugou);
    }
    ref.read(musicPlatformApiProvider).session = session;
    return session;
  }

  /// Only explicit login UI calls this boundary. A restoration failure is
  /// retryable and must not prevent a new, platform-confirmed authentication.
  /// Old encrypted bytes remain untouched until accept durably writes new ones.
  Future<void> readyForInteractiveLogin() async {
    if (state.hasError) return;
    try {
      await future;
    } on Object {
      if (!ref.mounted || !state.hasError) rethrow;
    }
  }

  Future<void> accept(
    Map<String, dynamic> result, {
    String? loginMethod,
    bool retainCurrentPlatform = false,
  }) => _serialize(() async {
    // Initialization must settle before a fresh login may replace its state.
    await readyForInteractiveLogin();
    final hadAccount = state.value != null;
    final PlatformSession session;
    try {
      session = PlatformSession.fromJson(
        {...result}
          ..remove('mesting_kugou_standard_token')
          ..remove('mesting_kugou_standard_vip_token'),
      );
    } on FormatException {
      MusicNetworkDiagnostics.shared.record(
        platform: 'kugou',
        operation: MusicNetworkOperation.login,
        outcome: MusicNetworkOutcome.format,
        phase: MusicDiagnosticPhase.credentialValidate,
        family: MusicFailureFamily.credentialIncomplete,
      );
      throw const MusicPlatformException('酷狗返回的登录凭据不完整，请重试登录');
    }
    final saveWatch = Stopwatch()..start();
    await _selectKugou(
      session,
      loginMethod: loginMethod,
      verifiedLogin: true,
      activate:
          !retainCurrentPlatform ||
          state.value?.platform == MusicPlatform.kugou,
    );
    MusicNetworkDiagnostics.shared.record(
      platform: 'kugou',
      operation: MusicNetworkOperation.login,
      outcome: MusicNetworkOutcome.success,
      phase: MusicDiagnosticPhase.accountPublish,
      transport: 'local',
      elapsedMs: saveWatch.elapsedMilliseconds,
    );
    if (!hadAccount && !retainCurrentPlatform) {
      ref.read(betaEntryFlowProvider.notifier).authenticated();
    }
  });

  /// 先冻结旧账号的真实播放，再提交登录快照，最后一次性发布新归属。
  /// 偏好/安全存储失败会回滚登录选择，绝不把两账号队列或在途响应混合。
  Future<void> _selectKugou(
    PlatformSession session, {
    String? loginMethod,
    bool Function()? isCurrent,
    bool verifiedLogin = false,
    bool activate = true,
  }) async {
    void check() {
      if (isCurrent != null && !isCurrent()) {
        throw const MusicPlatformException('授权已取消，请重新打开验证');
      }
    }

    check();
    final store = ref.read(platformSessionStoreProvider);
    var committed = session;
    final choice = ref.read(betaAccountChoiceProvider);
    PlatformSession? previous;
    KugouAccountSnapshot? snapshot;
    try {
      if (verifiedLogin &&
          state.hasError &&
          _failedRestorePlatform == MusicPlatform.kugou &&
          _isStorageFailure(state.error!)) {
        // The last cold read already established the failure. Do not wait for
        // the same stalled legacy operation a second time before fresh login.
        throw state.error!;
      }
      // One snapshot gives both rollback and current identity; avoid repeatedly
      // decrypting the same account list on every fresh login.
      if (store is KugouAccountStore) {
        snapshot = await store.snapshot();
        previous = snapshot.selected;
      } else {
        previous = await store.read();
      }
    } on Object catch (error) {
      if (!verifiedLogin || !_isStorageFailure(error)) rethrow;
      // Local restore failure must not invalidate a platform-confirmed login.
      // Recovery writes only its isolated encrypted overlay, never the old DB.
      check();
      if (activate && state.value?.ownerId != session.ownerId) {
        await _prepare(session.ownerId);
      }
      KugouRecoverySave? recovery;
      try {
        if (store is KugouVerifiedLoginRecovery) {
          recovery = await (store as KugouVerifiedLoginRecovery)
              .recoverVerifiedLogin(session, loginMethod: loginMethod);
          committed = recovery.session;
        } else {
          await store.write(session);
        }
        check();
        if (activate) {
          await ref
              .read(betaAccountChoiceProvider.notifier)
              .select(BetaAccountChoice.kugou);
        }
        check();
        await _publishKugou(committed, activate: activate);
      } on Object {
        if (recovery != null) await recovery.rollback();
        if (choice != null && ref.read(betaAccountChoiceProvider) != choice) {
          await ref.read(betaAccountChoiceProvider.notifier).select(choice);
        }
        rethrow;
      }
      return;
    }
    check();
    if (activate && state.value?.ownerId != session.ownerId) {
      await _prepare(session.ownerId);
    }
    try {
      if (store is KugouAccountStore) {
        await store.select(session, loginMethod: loginMethod);
        committed = await store.read() ?? (throw StateError('账号保存未完成，请重试'));
      } else {
        await store.write(session);
      }
      check();
      if (activate) {
        await ref
            .read(betaAccountChoiceProvider.notifier)
            .select(BetaAccountChoice.kugou);
      }
      check();
    } catch (_) {
      if (snapshot != null && store is KugouAccountStore) {
        await store.restore(snapshot);
      } else if (previous != null) {
        await store.write(previous);
      }
      if (choice != null && ref.read(betaAccountChoiceProvider) != choice) {
        await ref.read(betaAccountChoiceProvider.notifier).select(choice);
      }
      rethrow;
    }
    await _publishKugou(committed, activate: activate);
  }

  static bool _isStorageFailure(Object error) =>
      error is CredentialStoreException ||
      error is PlatformException ||
      error is FormatException ||
      error is TimeoutException;

  Future<void> _publishKugou(
    PlatformSession committed, {
    bool activate = true,
  }) async {
    ref.read(retainedKugouMutationProvider.notifier).publish(committed);
    ref.invalidate(savedKugouSessionProvider);
    ref.invalidate(savedKugouAccountsProvider);
    if (activate) await _publishSwitch(committed);
  }

  Future<void> switchKugouAccount(String userId) => _serialize(() async {
    await readyForInteractiveLogin();
    if (state.value?.platform == MusicPlatform.kugou &&
        state.value?.userId == userId) {
      return;
    }
    final store = ref.read(platformSessionStoreProvider);
    final session = store is KugouAccountStore
        ? await store.account(userId)
        : await store.read();
    if (session == null || session.userId != userId) {
      throw const MusicPlatformException('该账号的本机登录已移除，请重新添加');
    }
    await _selectKugou(session);
  });

  /// 标准版重新验证必须属于发起验证的同一UID及同一主登录周期。
  /// 补充凭据不更换音乐协议、音乐库归属或播放队列。
  Future<void> acceptKugouStandard(
    Map<String, dynamic> result, {
    required PlatformSession expected,
    bool Function()? isCurrent,
  }) => _serialize(() async {
    await readyForInteractiveLogin();
    if (isCurrent != null && !isCurrent()) {
      throw const MusicPlatformException('授权已取消，请重新打开验证');
    }
    final current = state.value;
    final verified = PlatformSession.fromJson(result);
    if (current?.platform != MusicPlatform.kugou ||
        current?.userId != expected.userId ||
        current?.token != expected.token ||
        current?.kugouStandardToken != expected.kugouStandardToken ||
        current?.kugouBiCredential != expected.kugouBiCredential ||
        result['mesting_kugou_appid'] != 1005 ||
        verified.userId != expected.userId) {
      throw const MusicPlatformException('请使用当前酷狗账号完成验证；账号已变化时请重新打开');
    }
    await _selectKugou(
      PlatformSession(
        userId: current!.userId,
        token: current.token,
        vipToken: current.vipToken,
        nickname: current.nickname,
        avatarUrl: current.avatarUrl,
        kugouStandardToken: verified.token,
        kugouStandardVipToken: verified.vipToken,
        kugouBiCredential: verified.kugouBiCredential,
      ),
      isCurrent: isCurrent,
    );
  });

  Future<void> removeKugouAccount(String userId, {bool wasActive = false}) =>
      _serialize(() async {
        await readyForInteractiveLogin();
        final owner = 'kugou:$userId';
        final isActive = state.value?.ownerId == owner;
        if (isActive != wasActive) {
          throw const MusicPlatformException('当前账号已变化，请重试');
        }
        // Explicit removal also discards any matching one-tap login snapshot.
        await _forgetLastLogin(owner);
        if (isActive) {
          await _signOut();
          return;
        }
        final store = ref.read(platformSessionStoreProvider);
        if (store is! KugouAccountStore) return;
        await store.remove(userId);
        ref.invalidate(savedKugouAccountsProvider);
      });

  Future<void> switchNeteaseAccount(String userId) => _serialize(() async {
    await readyForInteractiveLogin();
    if (state.value?.platform == MusicPlatform.netease &&
        state.value?.userId == userId) {
      return;
    }
    final store = ref.read(neteaseSessionStoreProvider);
    final session = store is NeteaseAccountCollection
        ? await store.account(userId)
        : await store.read();
    if (session == null || session.userId != userId) {
      throw const MusicPlatformException('该账号的本机登录已移除，请重新添加');
    }
    await _acceptNetease(
      session,
      showOnboarding: false,
      allowCredentialRecovery: false,
    );
  });

  Future<void> acceptNetease(
    NeteaseSession session, {
    bool retainCurrentPlatform = false,
  }) => _serialize(
    () => _acceptNetease(session, retainCurrentPlatform: retainCurrentPlatform),
  );

  Future<void> _acceptNetease(
    NeteaseSession session, {
    bool retainCurrentPlatform = false,
    bool showOnboarding = true,
    bool allowCredentialRecovery = true,
    bool Function()? isCurrent,
  }) async {
    await readyForInteractiveLogin();
    _checkRestoreCurrent(isCurrent);
    final hadAccount = state.value != null;
    final activate =
        !retainCurrentPlatform ||
        state.value?.platform == MusicPlatform.netease;
    if (session.userId.isEmpty ||
        session.deviceId.isEmpty ||
        (session.cookies['MUSIC_U'] ?? '').isEmpty) {
      MusicNetworkDiagnostics.shared.record(
        platform: 'netease',
        operation: MusicNetworkOperation.login,
        outcome: MusicNetworkOutcome.format,
        phase: MusicDiagnosticPhase.credentialValidate,
        family: MusicFailureFamily.credentialIncomplete,
      );
      throw const MusicPlatformException('网易云返回的登录凭据不完整，请重试登录');
    }
    final store = ref.read(neteaseSessionStoreProvider);
    CredentialRecoveryWrite? recovery;
    final previousChoice = ref.read(betaAccountChoiceProvider);
    final previousSession = ref.read(neteaseApiProvider).session;
    try {
      if (state.hasError &&
          _failedRestorePlatform == MusicPlatform.netease &&
          _isStorageFailure(state.error!) &&
          store is NeteaseVerifiedLoginRecovery &&
          allowCredentialRecovery) {
        recovery = await (store as NeteaseVerifiedLoginRecovery)
            .recoverVerifiedLogin(session);
      } else {
        try {
          if (store is NeteaseAccountCollection) {
            recovery = await store.stage(session);
          } else {
            await store.write(session);
          }
        } on Object catch (error) {
          if (!allowCredentialRecovery ||
              !_isStorageFailure(error) ||
              store is! NeteaseVerifiedLoginRecovery) {
            rethrow;
          }
          recovery = await (store as NeteaseVerifiedLoginRecovery)
              .recoverVerifiedLogin(session);
        }
      }
      _checkRestoreCurrent(isCurrent);
      if (activate) {
        await _prepare(session.identity.ownerId);
        _checkRestoreCurrent(isCurrent);
        await ref
            .read(betaAccountChoiceProvider.notifier)
            .select(BetaAccountChoice.netease);
      }
      ref.read(retainedNeteaseEpochProvider.notifier).advance();
      if (activate) {
        ref.read(neteaseApiProvider).configure(session);
        await _publishSwitch(session.identity);
      }
      MusicNetworkDiagnostics.shared.record(
        platform: 'netease',
        operation: MusicNetworkOperation.login,
        outcome: MusicNetworkOutcome.success,
        phase: MusicDiagnosticPhase.accountPublish,
        transport: 'local',
      );
    } on Object {
      if (recovery != null) await recovery.rollback();
      ref.read(neteaseApiProvider).configure(previousSession);
      if (previousChoice != null &&
          ref.read(betaAccountChoiceProvider) != previousChoice) {
        await ref
            .read(betaAccountChoiceProvider.notifier)
            .select(previousChoice);
      }
      rethrow;
    }
    if (showOnboarding && !hadAccount && activate) {
      ref.read(betaEntryFlowProvider.notifier).authenticated();
    }
  }

  /// A verified Passport/Luna identity is durably stored before publication.
  Future<void> persistQishuiRefresh(
    QishuiSession expected,
    QishuiSession updated,
  ) => _serialize(() async {
    final active = state.value;
    if (active?.platform != MusicPlatform.qishui ||
        active?.userId != expected.userId ||
        active?.token != expected.credentialId) {
      return;
    }
    if (updated.userId != expected.userId ||
        updated.credentialId != expected.credentialId ||
        !updated.complete) {
      throw const MusicPlatformException('汽水登录资料更新异常，请重新登录');
    }
    await ref.read(qishuiSessionStoreProvider).write(updated);
    ref.read(qishuiApiProvider).acknowledgeRefresh(expected, updated);
    _publish(updated.identity);
  });

  /// A verified Passport/Luna identity is durably stored before publication.
  /// Storage recovery writes an isolated overlay and preserves all old bytes.
  Future<void> acceptQishui(
    QishuiSession session, {
    bool Function()? isCurrent,
  }) => _serialize(() => _acceptQishui(session, isCurrent: isCurrent));

  Future<void> _acceptQishui(
    QishuiSession session, {
    bool Function()? isCurrent,
    bool showOnboarding = true,
  }) async {
    await readyForInteractiveLogin();
    void check() {
      if (isCurrent != null && !isCurrent()) {
        throw const MusicPlatformException('登录已取消');
      }
    }

    check();
    if (!session.complete) throw const MusicPlatformException('汽水登录凭据不完整');
    final store = ref.read(qishuiSessionStoreProvider);
    final choice = ref.read(betaAccountChoiceProvider);
    final previousClient = ref.read(qishuiApiProvider).session;
    final hadAccount = state.value != null;
    QishuiSession? previous;
    CredentialRecoveryWrite? recovery;
    var written = false;
    try {
      if (state.hasError &&
          _failedRestorePlatform == MusicPlatform.qishui &&
          _isStorageFailure(state.error!) &&
          store is SecureQishuiSessionStore) {
        recovery = await store.recover(session);
      } else {
        try {
          previous = await store.read();
          await store.write(session);
          written = true;
        } on Object catch (error) {
          if (!_isStorageFailure(error) || store is! SecureQishuiSessionStore) {
            rethrow;
          }
          recovery = await store.recover(session);
        }
      }
      check();
      await _prepare(session.identity.ownerId);
      check();
      await ref
          .read(betaAccountChoiceProvider.notifier)
          .select(BetaAccountChoice.qishui);
      check();
      ref.read(qishuiApiProvider).configure(session);
      await _publishSwitch(session.identity);
    } on Object {
      if (recovery != null) await recovery.rollback();
      if (written) {
        previous == null ? await store.clear() : await store.write(previous);
      }
      ref.read(qishuiApiProvider).configure(previousClient);
      if (choice != null && ref.read(betaAccountChoiceProvider) != choice) {
        await ref.read(betaAccountChoiceProvider.notifier).select(choice);
      }
      rethrow;
    }
    if (showOnboarding && !hadAccount) {
      ref.read(betaEntryFlowProvider.notifier).authenticated();
    }
  }

  /// Read the retained credential before changing anything visible. Selecting
  /// another platform never clears either store; logout alone erases a login.
  Future<void> switchPlatform(MusicPlatform platform) async {
    if (await switchRetainedPlatform(platform)) return;
    throw MusicPlatformException(
      platform == MusicPlatform.qishui ? '请先登录汽水账号' : '请先登录该平台',
    );
  }

  /// The picker can offer login when no saved credential exists. Read the
  /// credential once, inside the same transaction that activates it, so the
  /// picker does not pay for two vault reads or decode two copies of a session.
  Future<bool> switchRetainedPlatform(
    MusicPlatform platform, {
    bool Function()? isCurrent,
  }) => _serialize(() async {
    await readyForInteractiveLogin();
    if (isCurrent?.call() == false) return false;
    if (state.value?.platform == platform) return true;

    // Interactive selection retained its five-second credential read limit.
    Future<T> readForSwitch<T>(Future<T> read) =>
        isCurrent == null ? read : read.timeout(const Duration(seconds: 5));

    if (platform == MusicPlatform.qishui) {
      final session = await readForSwitch(
        ref.read(qishuiSessionStoreProvider).read(),
      );
      if (session == null || isCurrent?.call() == false) return false;
      FrameTimingProbe.markTransition('platform_switch_credential_ready');
      await _prepare(session.identity.ownerId);
      FrameTimingProbe.markTransition('platform_switch_checkpoint_ready');
      await ref
          .read(betaAccountChoiceProvider.notifier)
          .select(BetaAccountChoice.qishui);
      ref.read(qishuiApiProvider).configure(session);
      await _publishSwitch(session.identity);
      return true;
    }
    final netease = platform == MusicPlatform.netease
        ? await readForSwitch(ref.read(neteaseSessionStoreProvider).read())
        : null;
    final next = platform == MusicPlatform.kugou
        ? await readForSwitch(ref.read(platformSessionStoreProvider).read())
        : netease?.identity;
    if (next == null || isCurrent?.call() == false) return false;
    FrameTimingProbe.markTransition('platform_switch_credential_ready');
    await _prepare(next.ownerId);
    FrameTimingProbe.markTransition('platform_switch_checkpoint_ready');
    await ref
        .read(betaAccountChoiceProvider.notifier)
        .select(
          platform == MusicPlatform.kugou
              ? BetaAccountChoice.kugou
              : BetaAccountChoice.netease,
        );
    if (netease != null) ref.read(neteaseApiProvider).configure(netease);
    await _publishSwitch(next);
    return true;
  });

  Future<PlatformSession?> retainedIdentity(MusicPlatform platform) async {
    if (platform == MusicPlatform.qishui) {
      return (await ref
              .read(qishuiSessionStoreProvider)
              .read()
              .timeout(const Duration(seconds: 5)))
          ?.identity;
    }
    if (platform == MusicPlatform.kugou) {
      return ref
          .read(platformSessionStoreProvider)
          .read()
          .timeout(const Duration(seconds: 5));
    }
    return (await ref
            .read(neteaseSessionStoreProvider)
            .read()
            .timeout(const Duration(seconds: 5)))
        ?.identity;
  }

  /// Refresh display metadata without re-authenticating or replaying onboarding.
  /// A profile response from a previous account cannot replace a new session.
  Future<void> updateProfileMetadata(
    PlatformSession expected, {
    String? nickname,
    String? avatarUrl,
  }) => _serialize(() async {
    final current = await future;
    if (current?.ownerId != expected.ownerId ||
        current?.token != expected.token) {
      throw const MusicPlatformException('账号已变化，请返回后重新操作');
    }
    if (current!.platform == MusicPlatform.qishui) {
      final saved = ref.read(qishuiApiProvider).session;
      if (saved == null || saved.credentialId != current.token) {
        throw const MusicPlatformException('账号已变化');
      }
      final updated = saved.withProfile(name: nickname, avatar: avatarUrl);
      await ref.read(qishuiSessionStoreProvider).write(updated);
      ref.read(qishuiApiProvider).configure(updated);
      _publish(updated.identity);
      return;
    }
    if (current.platform == MusicPlatform.netease) {
      final saved = await ref.read(neteaseSessionStoreProvider).read();
      if (saved == null ||
          saved.identity.ownerId != current.ownerId ||
          saved.credentialId != current.token) {
        throw const MusicPlatformException('账号已变化，请重新登录');
      }
      final updated = NeteaseSession(
        userId: saved.userId,
        cookies: saved.cookies,
        deviceId: saved.deviceId,
        nickname: nickname ?? saved.nickname,
        avatarUrl: avatarUrl?.isNotEmpty == true ? avatarUrl! : saved.avatarUrl,
      );
      await ref.read(neteaseSessionStoreProvider).write(updated);
      ref.read(retainedNeteaseEpochProvider.notifier).advance();
      _publish(updated.identity);
      return;
    }
    final updated = PlatformSession(
      userId: current.userId,
      token: current.token,
      vipToken: current.vipToken,
      kugouStandardToken: current.kugouStandardToken,
      kugouStandardVipToken: current.kugouStandardVipToken,
      kugouBiCredential: current.kugouBiCredential,
      nickname: nickname ?? current.nickname,
      avatarUrl: avatarUrl?.isNotEmpty == true ? avatarUrl! : current.avatarUrl,
    );
    await ref.read(platformSessionStoreProvider).write(updated);
    ref.read(retainedKugouMutationProvider.notifier).publish(updated);
    ref.invalidate(savedKugouSessionProvider);
    _publish(updated);
  });

  /// Refresh in a private jar and commit only after secure-store readback.
  /// A failed refresh leaves the currently working credential untouched.
  Future<void> refreshNetease() => _serialize(() async {
    final current = await future;
    final saved = await ref.read(neteaseSessionStoreProvider).read();
    if (current?.platform != MusicPlatform.netease ||
        saved == null ||
        saved.credentialId != current?.token) {
      throw const MusicPlatformException('请先登录网易云账号');
    }
    final client = ref.read(neteaseApiProvider).loginClient()..configure(saved);
    await client.call('/login/refresh', expectedCredential: saved.credentialId);
    final updated = NeteaseSession(
      userId: saved.userId,
      cookies: client.cookies,
      deviceId: saved.deviceId,
      nickname: saved.nickname,
      avatarUrl: saved.avatarUrl,
    );
    await ref.read(neteaseSessionStoreProvider).write(updated);
    ref.read(retainedNeteaseEpochProvider.notifier).advance();
    ref.read(neteaseApiProvider).configure(updated);
    _publish(updated.identity);
  });

  Future<void> signOut() => _serialize(() => _signOut(contextualErrors: false));

  /// The confirmation belongs to the account that was shown in the dialog.
  Future<void> signOutWithoutRemembering(PlatformSession expected) =>
      _serialize(() async {
        final current = await future;
        if (current?.ownerId != expected.ownerId ||
            current?.token != expected.token) {
          throw const MusicPlatformException('当前账号已变化，请返回后重新操作');
        }
        await _signOut();
      });

  /// Stage the inactive snapshot before erasing the live platform credential.
  /// If exit fails before publication, restore the previous snapshot.
  Future<void> signOutAndRemember() => _serialize(() async {
    final active = await future;
    if (active == null) return;
    final store = ref.read(lastPlatformLoginStoreProvider);
    final preferences = ref.read(sharedPreferencesProvider);
    final previousHint = preferences.getBool(
      LastPlatformLoginStore.availableKey,
    );
    CredentialRecoveryWrite? staged;
    try {
      await _logoutStep(
        active,
        MusicDiagnosticPhase.logoutRecoverySave,
        () async {
          final saved = await _snapshotForLogout(active);
          staged = await store.stage(saved);
          final savedHint = await preferences.setBool(
            LastPlatformLoginStore.availableKey,
            true,
          );
          if (!savedHint) throw StateError('无法保存上次登录状态');
        },
      );
      await _signOut();
    } on Object {
      if (state.value?.ownerId == active.ownerId && staged != null) {
        try {
          await staged!.rollback();
          if (previousHint == null) {
            await preferences.remove(LastPlatformLoginStore.availableKey);
          } else {
            await preferences.setBool(
              LastPlatformLoginStore.availableKey,
              previousHint,
            );
          }
        } on Object {
          // The original failed step still reaches the account UI.
        }
      }
      rethrow;
    } finally {
      ref.invalidate(lastPlatformLoginProvider);
    }
  });

  Future<LastPlatformLogin> _snapshotForLogout(PlatformSession active) async {
    final saved = switch (active.platform) {
      MusicPlatform.kugou => await _rememberKugou(active),
      MusicPlatform.netease => LastNeteaseLogin(
        await ref.read(neteaseSessionStoreProvider).read() ??
            (throw StateError('网易云会话不可用')),
      ),
      MusicPlatform.qishui => LastQishuiLogin(
        await ref.read(qishuiSessionStoreProvider).read() ??
            (throw StateError('汽水会话不可用')),
      ),
    };
    if (saved.identity.ownerId != active.ownerId ||
        saved.identity.token != active.token) {
      throw StateError('当前账号已变化');
    }
    return saved;
  }

  Future<LastKugouLogin> _rememberKugou(PlatformSession active) async {
    final store = ref.read(platformSessionStoreProvider);
    final row = store is KugouAccountStore
        ? (await store.snapshot()).accounts
              .where((account) => account.userId == active.userId)
              .firstOrNull
        : null;
    return LastKugouLogin(active, loginMethod: row?.loginMethod);
  }

  void _checkRestoreCurrent(bool Function()? isCurrent) {
    if (isCurrent != null && !isCurrent()) {
      throw const MusicPlatformException('登录已取消');
    }
  }

  /// Only a welcome-page press can consume the inactive credential. Validation
  /// is isolated, so neither playback nor background reads see it beforehand.
  Future<LastLoginRestore> restoreLastLogin(
    String expectedOwner, {
    required bool Function() isCurrent,
  }) => _serialize(() async {
    await readyForInteractiveLogin();
    if (state.value != null || !isCurrent()) {
      return LastLoginRestore.unavailable;
    }
    final store = ref.read(lastPlatformLoginStoreProvider);
    final saved = await store.read();
    if (saved?.identity.ownerId != expectedOwner) {
      ref.invalidate(lastPlatformLoginProvider);
      return LastLoginRestore.unavailable;
    }
    final validated = await ref.read(lastPlatformLoginValidatorProvider)(
      saved!,
    );
    if (!isCurrent()) return LastLoginRestore.unavailable;
    if (validated?.identity.ownerId != expectedOwner) {
      await _clearLastLogin(store);
      ref.invalidate(lastPlatformLoginProvider);
      return LastLoginRestore.expired;
    }
    switch (validated!) {
      case LastKugouLogin(:final session, :final loginMethod):
        await _selectKugou(
          session,
          loginMethod: loginMethod,
          isCurrent: isCurrent,
        );
      case LastNeteaseLogin(:final session):
        await _acceptNetease(
          session,
          showOnboarding: false,
          isCurrent: isCurrent,
        );
      case LastQishuiLogin(:final session):
        await _acceptQishui(
          session,
          showOnboarding: false,
          isCurrent: isCurrent,
        );
    }
    await ref.read(betaEntryFlowProvider.notifier).finish();
    // The active store already owns the validated session. A failed cleanup
    // remains retriable via Forget and does not undo a completed sign-in.
    try {
      await _clearLastLogin(store);
    } on Object {
      // The archive is still encrypted and never read automatically.
    } finally {
      ref.invalidate(lastPlatformLoginProvider);
    }
    return LastLoginRestore.restored;
  });

  Future<void> forgetLastLogin(String expectedOwner) =>
      _serialize(() => _forgetLastLogin(expectedOwner));

  Future<void> _forgetLastLogin(String expectedOwner) async {
    if (ref
            .read(sharedPreferencesProvider)
            .getBool(LastPlatformLoginStore.availableKey) !=
        true) {
      return;
    }
    final store = ref.read(lastPlatformLoginStoreProvider);
    if ((await store.read())?.identity.ownerId == expectedOwner) {
      await _clearLastLogin(store);
      ref.invalidate(lastPlatformLoginProvider);
    }
  }

  Future<void> _clearLastLogin(LastPlatformLoginStore store) async {
    await store.clear();
    await ref
        .read(sharedPreferencesProvider)
        .remove(LastPlatformLoginStore.availableKey);
  }

  Future<void> _signOut({bool contextualErrors = true}) async {
    final active = await future;
    // Remove the credential before publishing guest state; failure remains
    // visible so the UI never falsely promises the credential was removed.
    await _logoutStep(
      active,
      MusicDiagnosticPhase.logoutPlaybackSave,
      () => _prepare('local'),
      contextualErrors: contextualErrors,
    );
    await _logoutStep(
      active,
      MusicDiagnosticPhase.logoutCredentialClear,
      () => _clearActiveLogin(active?.platform),
      contextualErrors: contextualErrors,
    );
    await _logoutStep(active, MusicDiagnosticPhase.logoutPublish, () async {
      await ref
          .read(betaAccountChoiceProvider.notifier)
          .select(BetaAccountChoice.guest);
      _publish(null);
      await ref.read(betaEntryFlowProvider.notifier).welcome();
    }, contextualErrors: contextualErrors);
  }

  Future<void> _logoutStep(
    PlatformSession? active,
    MusicDiagnosticPhase phase,
    Future<void> Function() run, {
    bool contextualErrors = true,
  }) async {
    final watch = Stopwatch()..start();
    try {
      await run();
    } on Object catch (error) {
      MusicNetworkDiagnostics.shared.record(
        platform: active?.platform.name ?? 'other',
        operation: MusicNetworkOperation.logout,
        outcome: MusicNetworkOutcome.storage,
        phase: phase,
        family: credentialFailureFamily(error),
        elapsedMs: watch.elapsedMilliseconds,
        transport: 'local',
      );
      if (contextualErrors) throw PlatformLogoutFailure(phase);
      rethrow;
    }
  }

  Future<void> _clearActiveLogin(MusicPlatform? platform) async {
    if (platform == MusicPlatform.qishui) {
      await ref.read(qishuiSessionStoreProvider).clear();
      ref.read(qishuiApiProvider).configure(null);
    } else if (platform == MusicPlatform.netease) {
      await ref.read(neteaseSessionStoreProvider).clear();
      ref.read(retainedNeteaseEpochProvider.notifier).advance();
      ref.read(neteaseApiProvider).configure(null);
    } else {
      await ref.read(platformSessionStoreProvider).clear();
      ref.read(retainedKugouMutationProvider.notifier).publish(null);
      ref.invalidate(savedKugouSessionProvider);
      ref.invalidate(savedKugouAccountsProvider);
    }
  }
}

enum PlatformLoginMethod { kugouQr, phone, wechatQr, qqQr }

class PlatformQrChallenge {
  const PlatformQrChallenge({
    required this.method,
    required this.parameters,
    required this.imageBase64,
  });
  final PlatformLoginMethod method;
  final Map<String, String> parameters;
  final String imageBase64;
}

/// Stateless login protocol adapter. The page owns cancellation/generation,
/// while only PlatformAccountController is allowed to persist credentials.
class PlatformLoginService {
  PlatformLoginService(this.api);
  final MusicPlatformApi api;

  Future<PlatformQrChallenge> createQr(PlatformLoginMethod method) async {
    switch (method) {
      case PlatformLoginMethod.kugouQr:
        final keyResult = await api.get('/login/qr/key');
        final key = MusicPlatformApi.objectMap(keyResult['data'])['qrcode'];
        if (key == null || '$key'.isEmpty) {
          throw const MusicPlatformException('无法生成酷狗二维码，请重试');
        }
        final result = await api.get(
          '/login/qr/create',
          query: {'key': '$key', 'qrimg': 'true'},
        );
        final image = MusicPlatformApi.objectMap(result['data'])['base64'];
        return _challenge(method, {'key': '$key'}, image);
      case PlatformLoginMethod.wechatQr:
        final result = await api.get('/login/wx/create');
        final image = MusicPlatformApi.objectMap(
          result['qrcode'],
        )['qrcodebase64'];
        final uuid = '${result['uuid'] ?? ''}';
        if (uuid.isEmpty) throw const MusicPlatformException('微信二维码会话缺失');
        return _challenge(method, {'uuid': uuid}, image);
      case PlatformLoginMethod.qqQr:
        final result = await api.get('/login/qq/qr/create');
        const fields = [
          'qrsig',
          'ptqrtoken',
          'pt_login_sig',
          'pt_openlogin_data',
          'xlogin_url',
          'cookie',
        ];
        final parameters = <String, String>{};
        for (final field in fields) {
          final value = '${result[field] ?? ''}';
          if (value.isEmpty) throw const MusicPlatformException('QQ 二维码会话缺失');
          parameters[field] = value;
        }
        return _challenge(method, parameters, result['qrcode']);
      case PlatformLoginMethod.phone:
        throw ArgumentError('Phone login does not use a QR challenge');
    }
  }

  PlatformQrChallenge _challenge(
    PlatformLoginMethod method,
    Map<String, String> parameters,
    Object? image,
  ) {
    final value = '${image ?? ''}'.split(',').last;
    if (value.isEmpty) throw const MusicPlatformException('二维码图片暂时不可用，请刷新');
    try {
      base64Decode(value);
    } on FormatException {
      throw const MusicPlatformException('二维码图片格式异常，请刷新');
    }
    return PlatformQrChallenge(
      method: method,
      parameters: parameters,
      imageBase64: value,
    );
  }

  /// Returns a credential only after the platform reports completed login.
  /// Pending scans return null; terminal states stop polling with a safe error.
  Future<Map<String, dynamic>?> poll(PlatformQrChallenge challenge) async {
    final path = switch (challenge.method) {
      PlatformLoginMethod.kugouQr => '/login/qr/check',
      PlatformLoginMethod.wechatQr => '/login/wx/check',
      PlatformLoginMethod.qqQr => '/login/qq/qr/check',
      PlatformLoginMethod.phone => throw StateError('No QR session'),
    };
    var result = await api.get(
      path,
      query: {
        ...challenge.parameters,
        'timestamp': '${DateTime.now().millisecondsSinceEpoch}',
      },
      allowBusinessError: true,
    );
    var data = MusicPlatformApi.objectMap(result['data'] ?? result);
    if (challenge.method == PlatformLoginMethod.wechatQr) {
      final code = '${result['wx_errcode'] ?? ''}';
      if (code == '405') {
        final wxCode = '${result['wx_code'] ?? ''}';
        if (wxCode.isEmpty) throw const MusicPlatformException('微信授权信息缺失，请重试');
        result = await api.get('/login/openplat', query: {'code': wxCode});
        data = MusicPlatformApi.objectMap(result['data']);
      } else if (code == '402' || code == '403') {
        throw const MusicPlatformException('二维码已过期或授权已取消，请刷新');
      } else if (code == '408' || code == '404') {
        return null;
      } else {
        throw const MusicPlatformException('微信扫码状态异常，请刷新重试');
      }
    }
    if (challenge.method == PlatformLoginMethod.kugouQr) {
      final status = '${data['status'] ?? ''}';
      if (status == '800' || status == '0') {
        throw const MusicPlatformException('二维码已过期，请刷新');
      }
      if (status != '4') return null;
    }
    if (data['token'] != null &&
        data['userid'] != null &&
        (challenge.method != PlatformLoginMethod.qqQr ||
            '${result['status']}' == '1')) {
      return data;
    }
    if (challenge.method == PlatformLoginMethod.qqQr) {
      final code = '${result['code'] ?? result['ptui_code'] ?? ''}';
      // The Rust adapter uses string statuses for pending and terminal scans.
      // Stop on expiry/rejection instead of polling a dead session for minutes.
      final status = '${result['status'] ?? ''}';
      if (code == '65' ||
          status == 'expired' ||
          status == 'blocked' ||
          result['error'] != null) {
        throw const MusicPlatformException('QQ 扫码未能完成，请刷新或选择其他登录方式');
      }
    }
    return null;
  }

  Future<void> sendCode(String phone) async {
    if (!RegExp(r'^1\d{10}$').hasMatch(phone)) {
      throw const MusicPlatformException('请输入正确的 11 位手机号');
    }
    await api.ensureRegisteredDevice();
    final result = await api.get(
      '/captcha/sent',
      query: {'mobile': phone},
      allowBusinessError: true,
    );
    if ('${result['status']}' != '1') {
      final code = '${result['error_code'] ?? result['errcode'] ?? ''}';
      throw MusicPlatformException(
        code == '20015' ? '平台拒绝了验证码请求（20015），请核对手机号后重试' : '验证码未发送成功，请稍后重试',
        code: code,
      );
    }
  }

  Future<Map<String, dynamic>> phoneLogin(
    String phone,
    String code, {
    String? userId,
  }) => api.get(
    '/login/cellphone',
    query: {'mobile': phone, 'code': code, 'userid': ?userId},
    allowBusinessError: true,
  );
}
