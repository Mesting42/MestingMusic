import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/app/startup_visibility_gate.dart';
import 'package:mesting_music/app/mesting_music_app.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/persistence/playback_persistence_controller.dart';
import 'package:mesting_music/core/cache/browse_response_cache.dart';
import 'package:mesting_music/features/music_platform/discovery_startup_cache.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_api.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_browse_providers.dart';
import 'package:mesting_music/features/music_platform/qishui/qishui_providers.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'qishui_signed_api167_test.dart' show account, reply;

class StartupAccount extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async => account().identity;
}

class DeferredStartupAccount extends PlatformAccountController {
  DeferredStartupAccount(this.pending);
  final Future<PlatformSession?> pending;

  @override
  Future<PlatformSession?> build() => pending;
}

class _RestoredOwners implements PlaybackPersistenceController {
  final owners = <String>[];
  @override
  Future<void> activateOwner(String ownerId) async => owners.add(ownerId);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final signedIn in [true, false]) {
    test(
      'deferred playback owner waits for settled credentials ($signedIn)',
      () async {
        final pending = Completer<PlatformSession?>();
        final persistence = _RestoredOwners();
        // The real beta app supplies preferences even for the unauthenticated
        // branch, which reads them to determine the local playback owner.
        SharedPreferences.setMockInitialValues({});
        final preferences = await SharedPreferences.getInstance();
        final container = ProviderContainer(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(preferences),
            platformAccountProvider.overrideWith(
              () => DeferredStartupAccount(pending.future),
            ),
            playbackPersistenceControllerProvider.overrideWithValue(
              persistence,
            ),
          ],
        );
        addTearDown(container.dispose);
        container.read(playbackOwnerBindingProvider);
        expect(persistence.owners, isEmpty);
        final identity = signedIn ? account().identity : null;
        pending.complete(identity);
        await container.read(platformAccountProvider.future);
        await container.pump();
        expect(persistence.owners, [identity?.ownerId ?? '__legacy_local__']);
      },
    );
  }
  testWidgets('a stalled startup image decoder releases the gate once', (
    tester,
  ) async {
    var released = 0;
    final gate = StartupVisibilityGate(onElapsed: () => released++);
    gate.awaitImage();
    await tester.pump(const Duration(milliseconds: 1199));
    expect(released, 0);
    await tester.pump(const Duration(milliseconds: 1));
    gate.presented();
    await tester.pump(const Duration(seconds: 1));
    expect(released, 1);
    gate.dispose();
  });

  test('slow optional disk preparation cannot hold app startup', () async {
    final pending = Completer<void>();
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(
      await DiscoveryStartupCache.prepareForLaunch(
        container,
        storageReady: pending.future,
        budget: const Duration(milliseconds: 10),
      ),
      isNull,
    );
    expect(pending.isCompleted, isFalse);
    pending.complete();
  });

  test(
    'account restore can finish in the routed container after splash',
    () async {
      final pending = Completer<PlatformSession?>();
      final container = ProviderContainer(
        overrides: [
          platformAccountProvider.overrideWith(
            () => DeferredStartupAccount(pending.future),
          ),
        ],
      );
      addTearDown(container.dispose);
      expect(
        await DiscoveryStartupCache.prepareForLaunch(
          container,
          storageReady: Future.value(),
          budget: const Duration(milliseconds: 10),
        ),
        isNull,
      );
      final routedAccount = container.read(platformAccountProvider.future);
      final identity = account().identity;
      pending.complete(identity);
      expect(await routedAccount, same(identity));
    },
  );

  test(
    'cold startup begins a real first-screen read before returning the routed container',
    () async {
      final folder = await Directory.systemTemp.createTemp('mesting224-boot-');
      final cache = BrowseResponseCache(
        directory: () async => folder,
        initializeOnRead: true,
      );
      var calls = 0;
      final api = QishuiApi(
        MockClient((_) async {
          calls++;
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return reply({
            'playlists': [
              {'id': 'one', 'title': 'prepared before entry'},
            ],
          });
        }),
        browseCache: cache,
      )..configure(account());
      final container = ProviderContainer(
        overrides: [
          platformAccountProvider.overrideWith(StartupAccount.new),
          qishuiApiProvider.overrideWithValue(api),
          favoriteTracksProvider.overrideWith((_) => Stream.value(<Track>[])),
        ],
      );
      final lease = await DiscoveryStartupCache.prepare(
        container,
        includePlayback: false,
        prepareLive: true,
        firstContentBudget: const Duration(seconds: 1),
      );
      expect(calls, 1);
      expect(container.read(qishuiBrowseProvider('discover')).hasValue, true);
      lease.dispose();
      container.dispose();
      await cache.settleRefreshes(api.browseScope!);
      api.dispose();
      await folder.delete(recursive: true);
    },
  );

  test(
    'cache reads and refresh publication never wait for unresolved pictures by default',
    () async {
      final folder = await Directory.systemTemp.createTemp('mesting224-cache-');
      final cache = BrowseResponseCache(
        directory: () async => folder,
        initializeOnRead: true,
      );
      final blocked = Completer<void>();
      cache.prepareCached = (_) => blocked.future;
      cache.prepareRefresh = (_, _) async {
        await blocked.future;
        return false;
      };
      var value = 1;
      final watch = BrowseCacheWatch(() {});
      Future<BrowseJson> read() => watch.run(
        () => cache.read(
          scope: 'netease:7',
          route: '/list',
          query: const {},
          load: () async => {'value': value},
          checkCurrent: () {},
        ),
      );
      expect((await read())['value'], 1);
      expect((await read().timeout(const Duration(seconds: 1)))['value'], 1);
      value = 2;
      cache.revalidateScope('netease:7');
      await read();
      await cache
          .settleRefreshes('netease:7')
          .timeout(const Duration(seconds: 1));
      expect((await read())['value'], 2);
      expect(blocked.isCompleted, false);
      blocked.complete();
      watch.dispose();
      await folder.delete(recursive: true);
    },
  );
}
