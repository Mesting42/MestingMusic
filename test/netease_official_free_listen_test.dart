import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_official_free_listen.dart';
import 'package:mesting_music/features/music_platform/netease/netease_rewards.dart';
import 'package:mesting_music/features/music_platform/netease/netease_rewards_provider.dart';
import 'package:mesting_music/features/music_platform/netease/netease_rewards_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_session.dart';
import 'package:mesting_music/features/music_platform/retained_kugou_scope.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'netease_v114_workflows_test.dart' show eapiBody;

final _task = Uri.parse(
  'orpheus://nm/motivationAd/show?adPosition=100&resourceId=fixture',
);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'read the live issued task and forward only its official fields',
    () async {
      final requests = <String>[];
      final action = _task.replace(
        queryParameters: {
          ..._task.queryParameters,
          'source': '701',
          'ext': jsonEncode({'example': 1}),
          'unrelated': 'discarded',
        },
      );
      final client = MockClient((request) async {
        requests.add(request.url.path);
        final body = eapiBody(request);
        expect(body['entranceType'], 'FREE_LISTEN');
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': {'actionUrl': action.toString()},
          }),
          200,
        );
      });
      addTearDown(client.close);
      final api = NeteaseApi(client)
        ..configure(
          const NeteaseSession(
            userId: '1',
            deviceId: 'fixture',
            cookies: {'MUSIC_U': 'fixture'},
          ),
        );
      final repository = NeteaseRewardsRepository(NeteaseMusicRepository(api));
      final entry = await repository.readOfficialFreeListenEntry();
      expect(requests, ['/eapi/ad/homepage/free/tab/continuous_rights']);
      expect(entry?.scheme, 'orpheus');
      expect(entry?.host, 'nm');
      expect(entry?.path, '/motivationAd/show');
      expect(entry?.queryParameters, {
        ..._task.queryParameters,
        'source': '701',
        'ext': '{"example":1}',
      });
    },
  );

  test('the native launch response is distinct from a reward result', () async {
    const channel = MethodChannel('com.mesting.music/netease_free_listen');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'open');
      expect(call.arguments, _task.toString());
      return 'notInstalled';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    expect(
      await openNeteaseOfficialFreeListen(_task),
      NeteaseOfficialFreeListenLaunch.notInstalled,
    );
  });

  Future<void> flush() async {
    for (var index = 0; index < 12; index++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<ProviderContainer> mount(
    _Rewards service,
    Future<NeteaseOfficialFreeListenLaunch> Function(Uri) launch,
  ) async {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        neteaseRewardClockProvider.overrideWithValue(() => service.day),
        neteaseRewardServiceProvider.overrideWith((ref) async => service),
        neteaseOfficialFreeListenLauncherProvider.overrideWithValue(launch),
      ],
    );
    addTearDown(container.dispose);
    container.listen(neteaseRewardsProvider, (_, _) {});
    await flush();
    return container;
  }

  void returnToMesting() {
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  test(
    'a return before launch acknowledgement refreshes only the balance and calendar',
    () async {
      final native = Completer<NeteaseOfficialFreeListenLaunch>();
      final service = _Rewards();
      final container = await mount(service, (_) => native.future);
      final controller = container.read(neteaseRewardsProvider.notifier);
      final work = controller.openOfficialFreeListen(stillOnPage: () => true);
      await flush();
      final readsBeforeReturn = service.reads;
      await controller.openOfficialFreeListen(stillOnPage: () => true);
      expect(service.entryReads, 1);
      service.balance = 1800;
      service.day = service.day.add(const Duration(days: 1));
      service.signed = false;
      returnToMesting();
      await flush();
      expect(service.reads, readsBeforeReturn);
      native.complete(NeteaseOfficialFreeListenLaunch.opened);
      await work;
      final state = container.read(neteaseRewardsProvider);
      expect(state.snapshot?.freeListen?.remainingSeconds, 1800);
      expect(
        state.officialFreeListenStatus,
        NeteaseOfficialFreeListenStatus.refreshed,
      );
      expect(service.reads, readsBeforeReturn + 1);
      expect(service.writes, 0);
    },
  );

  test('account generation changes discard a pending ad task', () async {
    final entry = Completer<Uri?>();
    final service = _Rewards()..pendingEntry = entry.future;
    var launches = 0;
    final container = await mount(service, (_) async {
      launches++;
      return NeteaseOfficialFreeListenLaunch.unavailable;
    });
    final work = container
        .read(neteaseRewardsProvider.notifier)
        .openOfficialFreeListen(stillOnPage: () => true);
    container.read(retainedNeteaseEpochProvider.notifier).advance();
    await flush();
    entry.complete(_task);
    await work;
    expect(launches, 0);
    expect(
      container.read(neteaseRewardsProvider).officialFreeListenStatus,
      isNull,
    );
    expect(service.writes, 0);
  });

  test(
    'missing official app releases the action and leaves the balance alone',
    () async {
      final service = _Rewards();
      final container = await mount(
        service,
        (_) async => NeteaseOfficialFreeListenLaunch.notInstalled,
      );
      final reads = service.reads;
      await container
          .read(neteaseRewardsProvider.notifier)
          .openOfficialFreeListen(stillOnPage: () => true);
      final state = container.read(neteaseRewardsProvider);
      expect(
        state.officialFreeListenStatus,
        NeteaseOfficialFreeListenStatus.notInstalled,
      );
      expect(state.officialFreeListenBusy, isFalse);
      expect(service.reads, reads);
      expect(service.writes, 0);
    },
  );
}

class _Rewards implements NeteaseRewardService {
  DateTime day = DateTime(2026, 11, 5, 12);
  bool signed = true;
  int balance = 0, entryReads = 0, reads = 0, writes = 0;
  Future<Uri?>? pendingEntry;

  @override
  String get ownerId => 'fixture';

  @override
  Future<NeteaseRewardSnapshot> load() async {
    reads++;
    return NeteaseRewardSnapshot(
      now: day,
      signedToday: signed,
      recordsAvailable: true,
      freeListen: NeteaseFreeListenSnapshot(remainingSeconds: balance),
    );
  }

  @override
  Future<Uri?> readOfficialFreeListenEntry() async {
    entryReads++;
    return pendingEntry ?? Future<Uri?>.value(_task);
  }

  @override
  Future<NeteaseRewardResult> signIn() async {
    writes++;
    return const NeteaseRewardResult(
      success: false,
      message: 'Unexpected sign-in',
    );
  }

  @override
  Future<NeteaseRewardResult> claimAd({bool Function()? stillCurrent}) async {
    writes++;
    return const NeteaseRewardResult(
      success: false,
      message: 'Unexpected claim',
    );
  }
}
