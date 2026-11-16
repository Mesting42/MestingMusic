import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:sqlite3/open.dart';
import 'package:mesting_music/core/database/app_database.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/platform/distribution_channel.dart';
import 'package:mesting_music/features/app_update/app_update_providers.dart';
import 'package:mesting_music/features/app_update/data/upgrade_celebration_receipt.dart';
import 'package:mesting_music/features/app_update/domain/app_update_models.dart';
import 'package:mesting_music/features/app_update/presentation/app_update_coordinator.dart';
import 'package:mesting_music/features/app_update/presentation/upgrade_celebration.dart';
import 'package:mesting_music/features/auth/presentation/first_launch_auth_coordinator.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_playback_trace.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_coordinator.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_store.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_worker.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_official_page.dart';

import 'release_107_listening_sync_test.dart' as fixture;
import 'support/ui_fix_capture.dart';

class _Trace implements KugouPlaybackTraceGateway {
  var reports = 0;

  @override
  Future<bool> report(identity, Map<String, Object?> measurement) async {
    reports++;
    return true;
  }
}

class _HistoryGateway extends fixture.FakeGateway {
  final uploaded = Completer<void>();
  final resolvedTracks = <String>[];

  @override
  Future<String> resolveRecording(identity, String trackId) async {
    resolvedTracks.add(trackId);
    if (trackId == 'unavailable-recording') throw StateError('offline fixture');
    return '7654321';
  }

  @override
  Future<bool> uploadHistory(identity, String id, int time, int count) async {
    final accepted = await super.uploadHistory(identity, id, time, count);
    if (!uploaded.isCompleted) uploaded.complete();
    return accepted;
  }
}

class _RestoringAccount extends PlatformAccountController {
  _RestoringAccount(this.restoration);
  final Future<PlatformSession?> restoration;

  @override
  Future<PlatformSession?> build() => restoration;
}

const _installed = AppVersionInfo(
  packageName: 'com.mesting.music',
  versionName: '1.1.29',
  versionCode: 150,
  firstInstallTime: 100,
  lastUpdateTime: 200,
);

/// Exercises the real entry wrapper which offstages the app while restoring.
/// Previous isolated coordinator tests omitted this production ancestor.
Widget _upgradeHost(
  SharedPreferences preferences,
  Future<PlatformSession?> restoration, {
  bool dark = false,
}) => ProviderScope(
  overrides: [
    sharedPreferencesProvider.overrideWithValue(preferences),
    platformAccountProvider.overrideWith(() => _RestoringAccount(restoration)),
    appVersionProvider.overrideWith((_) async => _installed),
    autoAppUpdateChecksEnabledProvider.overrideWithValue(false),
    autoInstalledReleaseNotesEnabledProvider.overrideWithValue(false),
  ],
  child: MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: dark ? ThemeData.dark() : ThemeData.light(),
    builder: (_, child) => RepaintBoundary(
      key: uiFixCaptureKey,
      child: FirstLaunchAuthCoordinator(
        child: AppUpdateCoordinator(child: child!),
      ),
    ),
    home: const Scaffold(body: Center(child: Text('Mesting Music'))),
  ),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    const dll = String.fromEnvironment('SQLITE3_TEST_DLL');
    if (Platform.isWindows && dll.isNotEmpty) {
      open.overrideFor(OperatingSystem.windows, () => DynamicLibrary.open(dll));
    }
  });

  test(
    '15 seconds sends recent history with missing BI decoder provenance',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      final store = ListeningSyncStore(database);
      final clock = fixture.FakeClock(), feed = fixture.FakeFeed();
      final gateway = _HistoryGateway()..confirmHistory = true;
      final trace = _Trace();
      final coordinator = ListeningSyncCoordinator(
        feed: feed,
        store: store,
        gateway: gateway,
        playbackTraceGateway: trace,
        currentIdentity: () => fixture.identity,
        prepareOwner: (_) async {},
        clock: clock,
        automaticTimers: false,
        observeLifecycle: false,
      );
      try {
        await coordinator.activate(fixture.identity);
        feed.setTrack(fixture.track);
        feed.setState(true, true);
        clock.elapse(15000);
        coordinator.sample();
        await coordinator.settled;
        await gateway.uploaded.future.timeout(const Duration(seconds: 2));
        // The existing catalogue mixsongid is sufficient for recent history.
        // A playback URL without album_audio_id must not force a second lookup.
        expect(gateway.resolvedTracks, isEmpty);
        expect(gateway.historyPayloads.single['id'], '7654321');
        expect(gateway.historyWrites, 1);
        feed.setState(false, true);
        await coordinator.settled;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        expect(
          await store.entries(fixture.identity.ownerId, kinds: {'cscc'}),
          isEmpty,
        );
        expect(trace.reports, 0);
      } finally {
        await coordinator.dispose();
        await feed.close();
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await database.close();
      }
    },
  );

  test(
    'unsent recent history resumes after restart and ambiguous writes only read back',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database);
      final gateway = _HistoryGateway()..confirmHistory = true;
      final worker = ListeningSyncWorker(
        store: store,
        gateway: gateway,
        playbackTraceGateway: _Trace(),
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
      );
      addTearDown(worker.dispose);
      for (final state in [
        ListeningSyncState.queued,
        ListeningSyncState.unknown,
      ]) {
        await store.put(
          owner: fixture.identity.ownerId,
          id: 'history:${state.name}',
          kind: 'history',
          payload: {
            'trackId': fixture.track.id,
            'recordingId': state == ListeningSyncState.queued
                ? '7654321'
                : '999',
            'time': 10000,
            'playCount': 3,
          },
          now: fixture.now,
          state: state,
        );
      }
      await worker.verifyPending();
      expect(gateway.historyWrites, 0);
      await worker.flush();
      await worker.flush();
      expect(gateway.historyWrites, 1);
      expect(
        (await store.entry(fixture.identity.ownerId, 'history:queued'))!.state,
        ListeningSyncState.verified,
      );
      expect(
        (await store.entry(fixture.identity.ownerId, 'history:unknown'))!.state,
        ListeningSyncState.unknown,
      );
    },
  );

  test(
    'one unavailable recording does not block a later known recent play',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database), gateway = _HistoryGateway();
      for (final id in ['unavailable-recording', fixture.track.id]) {
        await store.put(
          owner: fixture.identity.ownerId,
          id: 'history:$id',
          kind: 'history',
          payload: {
            'trackId': id,
            'recordingId': '',
            'time': 10000,
            'playCount': 1,
          },
          now: fixture.now,
        );
      }
      final worker = ListeningSyncWorker(
        store: store,
        gateway: gateway,
        playbackTraceGateway: _Trace(),
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
      );
      addTearDown(worker.dispose);
      await worker.flush();
      expect(gateway.historyWrites, 1);
      expect(
        (await store.entry(
          fixture.identity.ownerId,
          'history:unavailable-recording',
        ))!.state,
        ListeningSyncState.queued,
      );
    },
  );

  test(
    'new recent playback takes priority over a saved history backlog',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database), gateway = _HistoryGateway();
      for (var index = 0; index < 12; index++) {
        await store.put(
          owner: fixture.identity.ownerId,
          id: 'history:$index',
          kind: 'history',
          payload: {
            'trackId': fixture.track.id,
            'segmentId': '$index',
            'recordingId': '${1000 + index}',
            'time': 10000 + index,
            'playCount': 1,
          },
          now: fixture.now.add(Duration(seconds: index)),
        );
      }
      final worker = ListeningSyncWorker(
        store: store,
        gateway: gateway,
        playbackTraceGateway: _Trace(),
        identity: fixture.identity,
        currentIdentity: () => fixture.identity,
      )..registerLiveSegment('11');
      addTearDown(worker.dispose);
      await worker.flush();
      expect(gateway.historyPayloads.first['id'], '1011');
      expect(gateway.historyWrites, 10);
    },
  );

  test(
    'pending summary distinguishes history rows, songs, and supporting events',
    () async {
      final database = AppDatabase(NativeDatabase.memory());
      addTearDown(database.close);
      final store = ListeningSyncStore(database);
      for (var index = 0; index < 7; index++) {
        await store.put(
          owner: fixture.identity.ownerId,
          id: 'summary:$index',
          kind: index < 3 ? 'history' : 'grade',
          payload: {'trackId': index < 2 ? 'song-a' : 'song-b'},
          now: fixture.now,
        );
      }
      final summary = await store.watchSummary(fixture.identity.ownerId).first;
      expect(summary.queued, 7);
      expect(summary.pendingHistory, 3);
      expect(summary.pendingSongs, 2);
      expect(summary.pendingSupporting, 4);
    },
  );

  test(
    'saved lower build proves an upgrade when install timestamps are absent',
    () async {
      SharedPreferences.setMockInitialValues({
        'music_upgrade_celebration_v1_com.mesting.music': 148,
      });
      final receipt = UpgradeCelebrationReceipt(
        await SharedPreferences.getInstance(),
      );
      const version = AppVersionInfo(
        packageName: 'com.mesting.music',
        versionName: '1.1.28',
        versionCode: 149,
      );
      expect(receipt.shouldCelebrate(version), true);
      await receipt.acknowledge(version);
      expect(receipt.shouldCelebrate(version), false);
    },
  );

  for (final dark in [false, true]) {
    testWidgets(
      'real entry defers success and confetti until account restore completes dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({
          firstLaunchAuthCompletedPreferenceKey: true,
        });
        final preferences = await SharedPreferences.getInstance();
        final restoration = Completer<PlatformSession?>();
        if (uiFixCaptureDirectory.isNotEmpty) {
          await tester.runAsync(initializeUiFixCapture);
        }
        await tester.pumpWidget(
          _upgradeHost(preferences, restoration.future, dark: dark),
        );
        await tester.pump(const Duration(seconds: 5));
        expect(find.text('更新成功'), findsNothing);
        expect(
          preferences.getInt('music_upgrade_celebration_v1_com.mesting.music'),
          isNull,
        );
        restoration.complete(fixture.identity);
        await tester.pump();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        expect(find.text('更新成功'), findsOneWidget);
        expect(find.byType(UpgradeConfetti), findsOneWidget);
        expect(
          preferences.getInt('music_upgrade_celebration_v1_com.mesting.music'),
          isNull,
        );
        await captureUiFix(
          tester,
          'upgrade-visible-$dark',
          settleAnimations: false,
        );
        await tester.pump(const Duration(seconds: 2));
        await tester.pumpAndSettle();
        expect(
          preferences.getInt('music_upgrade_celebration_v1_com.mesting.music'),
          150,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          _upgradeHost(preferences, Future.value(fixture.identity), dark: dark),
        );
        await tester.pumpAndSettle();
        expect(find.text('更新成功'), findsNothing);
      },
      skip: !DistributionChannel.isBeta,
    );

    testWidgets(
      'official page feedback uses the current themed HUD dark=$dark',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        if (uiFixCaptureDirectory.isNotEmpty) {
          await tester.runAsync(initializeUiFixCapture);
        }
        await tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: dark ? ThemeData.dark() : ThemeData.light(),
              builder: (_, child) =>
                  RepaintBoundary(key: uiFixCaptureKey, child: child!),
              home: Consumer(
                builder: (context, ref, _) => Scaffold(
                  body: Center(
                    child: TextButton(
                      onPressed: () => openKugouOfficialPage(
                        context,
                        ref,
                        fixture.identity,
                        Uri.https('invalid.example.test'),
                      ),
                      child: const Text('打开官方入口'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('打开官方入口'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(const ValueKey('apple-status-notice')),
          findsOneWidget,
        );
        expect(find.byType(SnackBar), findsNothing);
        await captureUiFix(
          tester,
          'notice-themed-$dark',
          settleAnimations: false,
        );
        await tester.pump(const Duration(seconds: 3));
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets(
    'background interruption preserves the upgrade success for the next visible entry',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        firstLaunchAuthCompletedPreferenceKey: true,
      });
      final preferences = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        _upgradeHost(preferences, Future.value(fixture.identity)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('更新成功'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(seconds: 5));
      expect(
        preferences.getInt('music_upgrade_celebration_v1_com.mesting.music'),
        isNull,
      );
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(find.text('更新成功'), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(
        preferences.getInt('music_upgrade_celebration_v1_com.mesting.music'),
        150,
      );
    },
    skip: !DistributionChannel.isBeta,
  );
}
