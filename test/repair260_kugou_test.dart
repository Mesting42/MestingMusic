import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_v4_grade_protocol.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_history_cloud.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/widgets/beta_glass_popover.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'support/ui_fix_capture.dart';

const owner = PlatformSession(
  userId: '4294967297',
  token: 'fixture-concept',
  kugouStandardToken: 'fixture-main',
);
const device = {
  'mid': 'fixture-mid',
  'dfid': 'fixture-dfid',
  'uuid': 'fixture-uuid',
};
final now = DateTime(2026, 11, 15, 12);

void main() {
  setUpAll(() async {
    await LiquidGlassWidgets.initialize(enablePerformanceMonitor: false);
    await initializeUiFixCapture();
  });

  test(
    'only the statistics 30000 is an official empty outcome, not expired login',
    () async {
      final api = KugouOfficialApi(
        client: MockClient(
          (_) async =>
              http.Response(jsonEncode({'status': 0, 'errcode': 30000}), 200),
        ),
        device: () async => device,
        currentIdentity: () => owner,
      );
      final value = await api.request(KugouOfficialRoute.statistics, owner);
      expect(value['data'], {'mesting_official_no_listening': true});
      await expectLater(
        api.request(KugouOfficialRoute.levelInfo, owner),
        throwsA(
          isA<KugouOfficialException>().having(
            (e) => e.loginRequired,
            'auth',
            true,
          ),
        ),
      );
    },
  );

  test(
    'a genuine auth failure and a transport failure never turn into an empty report',
    () async {
      for (final status in [200, 503]) {
        final api = KugouOfficialApi(
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({'status': 0, 'errcode': 20018}),
              status,
            ),
          ),
          device: () async => device,
          currentIdentity: () => owner,
        );
        await expectLater(
          api.request(KugouOfficialRoute.statistics, owner),
          throwsA(
            isA<KugouOfficialException>().having(
              (e) => e.loginRequired,
              'auth only for received business rejection',
              status == 200,
            ),
          ),
        );
      }
    },
  );

  test(
    'native history uses Android plat, matching main auth, exact signed body and receipt',
    () async {
      final requests = <http.Request>[];
      final cloud = KugouHistoryCloud(
        client: MockClient((r) async {
          requests.add(r);
          return http.Response(
            jsonEncode({
              'status': 1,
              'data': {
                'songs': [
                  {'mxid': 98765, 'ot': 123456, 'pc': 2},
                ],
              },
            }),
            200,
          );
        }),
        device: () async => device,
        currentIdentity: () => owner,
        clock: () => now,
      );
      expect(await cloud.upload(owner, '98765', 123456, 2), true);
      final history = await cloud.history(owner);
      expect(history.single.recordingId, '98765');
      for (final request in requests) {
        final query = Map<String, String>.from(request.url.queryParameters);
        final signature = query.remove('signature');
        expect(query['plat'], '1');
        expect(query['appid'], '1005');
        expect(query.containsKey('token'), false);
        expect(signature, KugouV4GradeProtocol.signature(query, request.body));
        final body = jsonDecode(request.body) as Map;
        expect(body['userid'], 4294967297, reason: 'retain IDs above 32-bit');
        expect(body['token'], owner.kugouStandardToken);
        expect(request.body, isNot(contains(owner.token)));
        expect(request.headers['KG-TID'], '27');
      }
      expect(requests.first.url.path, '/playhistory/v1/upload_songs');
      expect((jsonDecode(requests.first.body) as Map)['songs'], [
        {'mxid': 98765, 'ot': 123456, 'pc': 2, 'op': 1},
      ]);
    },
  );

  test(
    'missing history receipt is uncertain and late account result is rejected',
    () async {
      PlatformSession? active = owner;
      final response = Completer<http.Response>();
      final cloud = KugouHistoryCloud(
        client: MockClient((_) => response.future),
        device: () async => device,
        currentIdentity: () => active,
        clock: () => now,
      );
      final pending = cloud.upload(owner, '98765', 123456, 1);
      final assertion = expectLater(pending, throwsA(isA<StateError>()));
      active = null;
      response.complete(http.Response('{"status":1,"data":{"songs":[]}}', 200));
      await assertion;
      final missing = KugouHistoryCloud(
        client: MockClient(
          (_) async => http.Response('{"status":1,"data":{"songs":[]}}', 200),
        ),
        device: () async => device,
        currentIdentity: () => owner,
      );
      await expectLater(
        missing.upload(owner, '98765', 123456, 1),
        throwsFormatException,
      );
    },
  );

  for (final mode in GlassRenderingMode.values) {
    testWidgets('${mode.name} scrim fades continuously before route removal', (
      tester,
    ) async {
      late BuildContext trigger;
      await tester.pumpWidget(
        RepaintBoundary(
          key: uiFixCaptureKey,
          child: GlassRenderingModeScope(
            mode: mode,
            child: MaterialApp(
              home: Scaffold(
                backgroundColor: const Color(0xFF787880),
                body: Builder(
                  builder: (context) {
                    trigger = context;
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      final done = showBetaGlassPopover<void>(
        context: trigger,
        anchor: const Rect.fromLTWH(300, 70, 50, 50),
        builder: (_) =>
            const SizedBox(height: 320, child: Center(child: Text('歌曲操作'))),
      );
      await tester.pumpAndSettle();
      double opacity() => tester
          .widget<ModalBarrier>(
            find.byKey(const ValueKey('beta-popover-scrim')),
          )
          .color!
          .a;
      expect(opacity(), closeTo(.08, .001));
      Navigator.of(trigger).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final middle = opacity();
      expect(middle, inExclusiveRange(0, .08));
      await captureUiFix(
        tester,
        '125-${mode.name}-menu-close',
        settleAnimations: false,
      );
      await tester.pump(const Duration(milliseconds: 120));
      if (find
          .byKey(const ValueKey('beta-popover-scrim'))
          .evaluate()
          .isNotEmpty) {
        expect(opacity(), 0);
      }
      await tester.pumpAndSettle();
      await done;
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
