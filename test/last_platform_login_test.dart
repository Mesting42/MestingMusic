import 'package:mesting_music/features/music_platform/presentation/platform_app_icon.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/network/music_network_diagnostics.dart';
import 'package:mesting_music/core/security/android_credential_archive.dart';
import 'package:mesting_music/features/auth/beta_account_choice.dart';
import 'package:mesting_music/features/auth/beta_entry_flow.dart';
import 'package:mesting_music/features/auth/presentation/beta_welcome_page.dart';
import 'package:mesting_music/features/auth/presentation/entry_glass.dart';
import 'package:mesting_music/features/legal/presentation/disclaimer_dialog.dart';
import 'package:mesting_music/features/music_platform/data/last_platform_login.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/last_platform_login_validation.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_providers.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_sign_out.dart';
import 'package:mesting_music/features/music_platform/presentation/current_platform_account_page.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_api.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_providers.dart';

import 'qishui_accounts_test.dart'
    show MemoryKugouStore, MemoryNeteaseStore, MemorySodaStore;
import 'qishui_protocol_test.dart'
    show fixtureContext, fixtureJson, sodaSession;
import 'support/release_152_qa.dart';

class _UnreadableLegacy extends FlutterSecureStorage {
  const _UnreadableLegacy();

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async => throw PlatformException(
    code: 'mesting_storage',
    details: const {'family': 'decrypt'},
  );
}

class _Reopen extends AndroidCredentialArchive {
  bool rejected = false;
  int calls = 0;

  @override
  Future<void> verifyPrimary(
    String key,
    String expected,
    Map<String, String> options,
  ) async {
    expect(options['storageNamespace'], 'mesting_last_platform_login_v2');
    calls++;
    if (rejected) {
      throw PlatformException(
        code: 'mesting_storage',
        details: const {'family': 'decrypt'},
      );
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize151QA);
  const kugouLogin = PlatformSession(
    userId: '400',
    token: 'kugou-fixture',
    nickname: '酷狗夹具',
    kugouStandardToken: 'standard-fixture',
  );
  const neteaseLogin = NeteaseSession(
    userId: '500',
    cookies: {'MUSIC_U': 'music-fixture'},
    deviceId: 'device-fixture',
    nickname: '网易云夹具',
  );
  const lastStore = LastPlatformLoginStore();
  late MemoryKugouStore kugou;
  late MemoryNeteaseStore netease;
  late MemorySodaStore qishui;
  late NeteaseApi netEaseApi;
  late QishuiApi qishuiApi;
  late SharedPreferences preferences;
  late LastPlatformLoginValidator validate;
  late List<MusicPlatform> attempted;
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({
      userAgreementAcceptedPreferenceKey: true,
      privacyPolicyAcceptedPreferenceKey: true,
      BetaEntryFlow.completedKey: true,
    });
    preferences = await SharedPreferences.getInstance();
    kugou = MemoryKugouStore()..value = kugouLogin;
    netease = MemoryNeteaseStore()..value = neteaseLogin;
    qishui = MemorySodaStore()..value = sodaSession();
    netEaseApi = NeteaseApi(
      MockClient(
        (_) async => fixtureJson({
          'code': 200,
          'data': {
            'profile': {'userId': '500'},
          },
        }),
      ),
    );
    qishuiApi = QishuiApi(
      MockClient(
        (_) async => fixtureJson({
          'status_code': 0,
          'my_info': {'id': qishui.value?.userId},
        }),
      ),
      context: fixtureContext,
    );
    attempted = [];
    validate = (saved) async {
      attempted.add(saved.identity.platform);
      return saved;
    };
  });

  ProviderContainer scope({
    bool liveValidator = false,
    LastPlatformLoginStore store = lastStore,
  }) => ProviderContainer(
    overrides: [
      sharedPreferencesProvider.overrideWithValue(preferences),
      platformSessionStoreProvider.overrideWithValue(kugou),
      neteaseSessionStoreProvider.overrideWithValue(netease),
      qishuiSessionStoreProvider.overrideWithValue(qishui),
      neteaseApiProvider.overrideWithValue(netEaseApi),
      qishuiApiProvider.overrideWithValue(qishuiApi),
      lastPlatformLoginStoreProvider.overrideWithValue(store),
      if (!liveValidator)
        lastPlatformLoginValidatorProvider.overrideWithValue(
          (saved) => validate(saved),
        ),
    ],
  );

  test(
    'logout writes and verifies the independent slot with unreadable v1 data',
    () async {
      await preferences.setString(
        BetaAccountChoiceController.preferenceKey,
        'kugou',
      );
      await preferences.setBool(LastPlatformLoginStore.availableKey, true);
      final reopen = _Reopen();
      final store = LastPlatformLoginStore(
        legacy: const _UnreadableLegacy(),
        androidArchive: reopen,
      );
      final container = scope(store: store);
      addTearDown(container.dispose);
      await container.read(platformAccountProvider.future);
      await expectLater(store.read(), throwsA(anything));
      await container
          .read(platformAccountProvider.notifier)
          .signOutAndRemember();
      expect(reopen.calls, 1);
      expect((await store.read())?.identity.ownerId, kugouLogin.ownerId);
      expect(container.read(platformAccountProvider).value, isNull);
      expect(netease.value, same(neteaseLogin));
      expect(qishui.value, isNotNull);
      await container
          .read(platformAccountProvider.notifier)
          .forgetLastLogin(kugouLogin.ownerId);
      expect(await store.read(), isNull);
    },
  );

  testWidgets(
    'failed secure reopen offers explicit exit and emits a safe stage',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await preferences.setString(
        BetaAccountChoiceController.preferenceKey,
        'kugou',
      );
      final reopen = _Reopen()..rejected = true;
      final store = LastPlatformLoginStore(androidArchive: reopen);
      final container = scope(store: store);
      addTearDown(container.dispose);
      final owner = (await container.read(platformAccountProvider.future))!;
      final account = container.read(platformAccountProvider.notifier);
      var failed = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: theme152(false),
          home: capture151Builder(
            StatefulBuilder(
              builder: (context, update) => CurrentPlatformAccountSurface(
                owner: owner,
                name: owner.nickname,
                avatarUrl: '',
                status: failed ? '本机未能保存「上次登录账号」' : null,
                hasError: failed,
                onLogout: () async {
                  final completed = await signOutWithLastLogin(
                    context,
                    account,
                    owner,
                  );
                  if (!completed && context.mounted) {
                    update(() => failed = true);
                  }
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => precacheImage(
          const AssetImage('assets/branding/welcome/glass-m.png'),
          tester.element(find.byType(EntryGlassMark)),
        ),
      );
      await tester.pump();
      await shot151(tester, '152-current-account-light');
      await tester.tap(find.text('退出登录'));
      await tester.pumpAndSettle();
      expect(find.text('仅退出'), findsOneWidget);
      expect(kugou.value, same(kugouLogin));
      final receipt = MusicNetworkDiagnostics.shared.rows.lastWhere(
        (row) => row['operation'] == 'logout',
      );
      expect(receipt['phase'], 'logoutRecoverySave');
      expect(receipt['family'], 'decrypt');
      await tester.tap(find.text('暂不退出'));
      await tester.pumpAndSettle();
      expect(kugou.value, same(kugouLogin));
      expect(find.text('查看连接诊断'), findsOneWidget);
      await shot151(tester, '152-current-account-local-failure');
      await tester.tap(find.text('退出登录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅退出'));
      await tester.pumpAndSettle();
      expect(kugou.value, isNull);
      expect(container.read(platformAccountProvider).value, isNull);
      expect(netease.value, same(neteaseLogin));
      expect(await store.read(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final platform in MusicPlatform.values) {
    test(
      'logout and restart keep ${platform.name} inactive until a tap',
      () async {
        await preferences.setString(
          BetaAccountChoiceController.preferenceKey,
          platform.name,
        );
        final before = scope();
        final owner = (await before.read(
          platformAccountProvider.future,
        ))!.ownerId;
        final controller = before.read(platformAccountProvider.notifier);
        await controller.signOutAndRemember();
        expect(before.read(platformAccountProvider).value, isNull);
        expect((await lastStore.read())?.identity.ownerId, owner);
        expect(
          preferences.getKeys().contains(LastPlatformLoginStore.key),
          false,
        );
        switch (platform) {
          case MusicPlatform.kugou:
            expect(kugou.value, isNull);
            expect(netease.value, same(neteaseLogin));
          case MusicPlatform.netease:
            expect(netease.value, isNull);
            expect(kugou.value, same(kugouLogin));
          case MusicPlatform.qishui:
            expect(qishui.value, isNull);
            expect(netease.value, same(neteaseLogin));
        }
        before.dispose();

        final cold = scope();
        addTearDown(cold.dispose);
        expect(await cold.read(platformAccountProvider.future), isNull);
        expect(await cold.read(lastPlatformLoginProvider.future), isNotNull);
        expect(attempted, isEmpty);
        final coldController = cold.read(platformAccountProvider.notifier);
        expect(
          await coldController.restoreLastLogin(owner, isCurrent: () => true),
          LastLoginRestore.restored,
        );
        expect(attempted, [platform]);
        expect(cold.read(platformAccountProvider).value?.ownerId, owner);
        expect(cold.read(betaEntryFlowProvider), BetaEntryStage.app);
        expect(await lastStore.read(), isNull);
        if (platform == MusicPlatform.kugou) {
          expect(kugou.value?.kugouStandardToken, 'standard-fixture');
        }
      },
    );
  }

  test(
    'temporary failure, disposed route and explicit forget stay signed out',
    () async {
      await preferences.setString(
        BetaAccountChoiceController.preferenceKey,
        'guest',
      );
      await lastStore.write(const LastNeteaseLogin(neteaseLogin));
      await preferences.setBool(LastPlatformLoginStore.availableKey, true);
      final container = scope();
      addTearDown(container.dispose);
      final account = container.read(platformAccountProvider.notifier);
      final owner = neteaseLogin.identity.ownerId;
      validate = (_) async => throw TimeoutException('fixture timeout');
      await expectLater(
        account.restoreLastLogin(owner, isCurrent: () => true),
        throwsA(isA<TimeoutException>()),
      );
      final pending = Completer<LastPlatformLogin?>();
      final dispatched = Completer<void>();
      validate = (_) {
        dispatched.complete();
        return pending.future;
      };
      var mounted = true;
      final restore = account.restoreLastLogin(owner, isCurrent: () => mounted);
      await dispatched.future;
      mounted = false;
      pending.complete(const LastNeteaseLogin(neteaseLogin));
      expect(await restore, LastLoginRestore.unavailable);
      expect(container.read(platformAccountProvider).value, isNull);
      expect(await lastStore.read(), isA<LastNeteaseLogin>());
      await account.forgetLastLogin('kugou:another');
      expect(await lastStore.read(), isA<LastNeteaseLogin>());
      await account.forgetLastLogin(owner);
      expect(await lastStore.read(), isNull);
    },
  );

  test(
    'NetEase validation uses a private jar and verifies the account ID',
    () async {
      final container = scope(liveValidator: true);
      addTearDown(container.dispose);
      final validator = container.read(lastPlatformLoginValidatorProvider);
      expect(
        await validator(const LastNeteaseLogin(neteaseLogin)),
        isA<LastNeteaseLogin>(),
      );
      expect(netEaseApi.session, isNull);
      expect(
        await validator(
          const LastNeteaseLogin(
            NeteaseSession(
              userId: 'different',
              cookies: {'MUSIC_U': 'music-fixture'},
              deviceId: 'device-fixture',
            ),
          ),
        ),
        isNull,
      );
    },
  );

  test(
    'Qishui validates the saved identity without making it active',
    () async {
      final container = scope(liveValidator: true);
      addTearDown(container.dispose);
      final validator = container.read(lastPlatformLoginValidatorProvider);
      final candidate = LastQishuiLogin(sodaSession());
      final checked = await validator(candidate);
      expect(checked?.identity.ownerId, candidate.identity.ownerId);
      expect(qishuiApi.session, isNull);
    },
  );

  testWidgets(
    'expired one-tap login opens the matching platform login options',
    (tester) async {
      await preferences.setString(
        BetaAccountChoiceController.preferenceKey,
        'guest',
      );
      await lastStore.write(const LastNeteaseLogin(neteaseLogin));
      await preferences.setBool(LastPlatformLoginStore.availableKey, true);
      var attempts = 0;
      validate = (_) async {
        attempts++;
        return null;
      };
      final container = scope();
      addTearDown(container.dispose);
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: theme152(false),
            home: capture151Builder(const BetaWelcomePage()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('网易云 · 网易云夹具'), findsOneWidget);
      await tester.runAsync(() async {
        final welcome = tester.element(find.byType(BetaWelcomePage));
        final assets = [
          'assets/branding/welcome/glass-m.png',
          for (final platform in MusicPlatform.values)
            'assets/images/platform-${platform.name}.jpg',
        ];
        await Future.wait([
          for (final asset in assets)
            precacheImage(
              AssetImage(asset),
              welcome,
              onError: (error, stack) => fail('Cannot decode $asset: $error'),
            ),
        ]);
      });
      await tester.pump();
      await shot151(tester, '151-welcome-last-login');
      final tile = find.byKey(const ValueKey('welcome-last-login'));
      final icon = find.descendant(
        of: tile,
        matching: find.byType(PlatformAppIcon),
      );
      expect(
        tester.widget<PlatformAppIcon>(icon).platform,
        MusicPlatform.netease,
      );
      for (final platform in MusicPlatform.values) {
        final button = find.byKey(ValueKey('welcome-${platform.name}-login'));
        final brand = find.descendant(
          of: button,
          matching: find.byType(PlatformAppIcon),
        );
        expect(tester.widget<PlatformAppIcon>(brand).platform, platform);
      }
      await tester.ensureVisible(tile);
      final menu = find.byKey(const ValueKey('welcome-last-login-menu'));
      final forget = find.byKey(const ValueKey('welcome-forget-last-login'));
      expect(forget, findsNothing);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(forget, findsOneWidget);
      expect(attempts, 0);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('netease-glass-login-choice')),
        findsOneWidget,
      );
      expect(await lastStore.read(), isNull);
      expect(attempts, 1);
      expect(container.read(platformAccountProvider).value, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
