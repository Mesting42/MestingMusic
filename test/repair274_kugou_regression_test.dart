import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/kugou_together/together_models.dart';
import 'package:mesting_music/features/kugou_together/together_repository.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/kugou_listening_profile_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_api.dart';
import 'package:mesting_music/features/music_platform/data/kugou_social_repository.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_listening_profile.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_voice_message.dart';
import 'package:mesting_music/features/notifications/notification_target.dart';
import 'package:mesting_music/features/music_platform/kugou_listening_profile_providers.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_listening_profile_pages.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_social_failure.dart';
import 'support/ui_fix_capture.dart';

const owner = PlatformSession(userId: '12345', token: 'fixture-only');
final monday = DateTime(2026, 11, 16);
const song = TogetherSong(
  hash: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  mixId: '123',
  title: '房间回归夹具',
  artist: '',
  cover: '',
  duration: Duration(minutes: 3),
);

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:12477');
}

MusicPlatformApi _platform(Object? data) => MusicPlatformApi(
  server: _Server(),
  client: MockClient(
    (_) async => http.Response(
      jsonEncode({'status': 1, 'data': data}),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    ),
  ),
)..session = owner;

class _ReportRepository extends KugouListeningProfileRepository {
  _ReportRepository()
    : super(
        api: _platform({}),
        official: KugouOfficialApi(
          client: MockClient((_) async => throw StateError('Unexpected HTTP')),
          currentIdentity: () => owner,
          device: () async => const {
            'mid': 'fixture',
            'dfid': 'fixture',
            'uuid': 'fixture',
          },
        ),
      );

  @override
  Future<KugouListeningStatistics> statistics(
    PlatformSession session,
    KugouListenPeriod period,
    DateTime date,
  ) async => KugouListeningStatistics(
    {
      'listen_duration': 15480,
      'dates': [
        {'date': '20261116', 'listen_duration': 15480},
      ],
    },
    period,
    date,
    monday,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeUiFixCapture);

  testWidgets('a rejected social write exposes its exact copyable code', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: uiFixCaptureDirectory.isEmpty
            ? null
            : ThemeData(fontFamily: 'UiFixCJK'),
        builder: (context, child) =>
            RepaintBoundary(key: uiFixCaptureKey, child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showKugouSocialFailure(
                context,
                title: '发送未确认',
                message: '酷狗未确认这次操作（错误码 2101）',
              ),
              child: const Text('发送夹具'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('发送夹具'));
    await tester.pumpAndSettle();
    expect(find.text('酷狗未确认这次操作（错误码 2101）'), findsOneWidget);
    await captureUiFix(tester, '136-social-error');
    await tester.tap(find.text('复制错误详情'));
    await tester.pumpAndSettle();
    expect(copied, '发送未确认：酷狗未确认这次操作（错误码 2101）');
    expect(find.text('复制错误详情'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test(
    'native follow uses the legacy body key contract, not the profile query signature',
    () async {
      http.Request? sent;
      final api = KugouSocialApi(
        KugouOfficialApi(
          client: MockClient((request) async {
            sent = request;
            return http.Response('{"status":1,"data":{}}', 200);
          }),
          currentIdentity: () => owner,
          device: () async => const {
            'mid': 'fixture-mid',
            'uuid': 'fixture-uuid',
            'dfid': 'fixture-dfid',
          },
          clock: () => DateTime.fromMillisecondsSinceEpoch(1700000000000),
        ),
      );
      await api.relation(
        KugouSocialRoute.follow,
        owner,
        singleEnvelope: true,
        fields: {'source': 0},
        sealedFields: {'t_userid': 54321},
      );
      final body = jsonDecode(sent!.body) as Map;
      expect(sent!.url.queryParameters, {'dfid': 'fixture-dfid'});
      expect(body['appid'], 3116);
      expect(body['clientver'], 11440);
      expect(body['mid'], 'fixture-mid');
      expect(body['clienttime'], 1700000000);
      // Independently calculated vector for hr3.f.c, with fixture identity.
      expect(body['key'], 'bad0ee207bf429bd91402b77fc8f7a5b');
      expect(body.containsKey('signature'), isFalse);
      expect(body.containsKey('plat'), isFalse);
      expect(body['p'], isNotEmpty);
    },
  );

  test(
    'business rejection retains its code for a useful user-visible diagnosis',
    () async {
      final api = KugouSocialApi(
        KugouOfficialApi(
          client: MockClient(
            (_) async => http.Response('{"status":0,"errcode":2101}', 200),
          ),
          currentIdentity: () => owner,
          device: () async => const {
            'mid': 'fixture-mid',
            'uuid': 'fixture-uuid',
            'dfid': 'fixture-dfid',
          },
        ),
      );
      await expectLater(
        api.sendChat(owner, {}),
        throwsA(
          isA<KugouOfficialException>()
              .having((e) => e.serviceCode, 'service code', 2101)
              .having((e) => e.message, 'visible code', contains('2101')),
        ),
      );
    },
  );

  test(
    'voice is rejected before message submission when the real relationship is not mutual',
    () async {
      final paths = <String>[];
      final api = KugouSocialApi(
        KugouOfficialApi(
          client: MockClient((request) async {
            paths.add(request.url.path);
            return http.Response(
              jsonEncode({
                'status': 1,
                'data': {
                  'relation': 1,
                  'ta_info': {'userid': 54321, 'nickname': '听友'},
                  'msgid': 900,
                },
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }),
          currentIdentity: () => owner,
          device: () async => const {
            'mid': 'fixture-mid',
            'uuid': 'fixture-uuid',
            'dfid': 'fixture-dfid',
          },
        ),
      );
      final voice = KugouVoiceMessage.fromPayload(
        'https://voicemsgbssdlbig.kugou.com/test.m4a',
        2,
      )!;
      await expectLater(
        KugouSocialRepository(api).sendVoice(
          owner,
          const NoticeTarget(
            kind: NoticeTargetKind.conversation,
            id: '54321',
            tag: 'chat:12345_54321',
          ),
          voice,
        ),
        throwsA(
          isA<KugouOfficialException>().having(
            (e) => e.message,
            'voice rule',
            contains('互相关注'),
          ),
        ),
      );
      expect(paths, ['/relationuser/v3/get_rel']);
    },
  );

  test(
    'room authorization skips a private first URL and selects a playable candidate',
    () async {
      final repository = TogetherRepository(
        _platform({
          'url': [
            'https://fixture.kugou.com/first.kgs',
            'https://fixture.kugou.com/second.mp3',
          ],
        }),
        owner,
      );
      final resolved = await repository.resolve('123', song);
      expect(resolved?.audioAsset, 'https://fixture.kugou.com/second.mp3');
    },
  );

  test(
    'an all-private room response allows the regular account-owned resolver',
    () async {
      final repository = TogetherRepository(
        _platform({
          'url': [
            'https://fixture.kugou.com/first.kgs',
            'https://fixture.kugou.com/second.kgm',
          ],
        }),
        owner,
      );
      expect(await repository.resolve('123', song), isNull);
    },
  );

  testWidgets(
    'a week with one real day paints duration below its point without inventing other days',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final reader = KugouListeningProfileReader(
        owner: owner,
        repository: _ReportRepository(),
      );
      addTearDown(reader.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            kugouListeningProfileReaderProvider.overrideWithValue(reader),
            kugouListeningProfileClockProvider.overrideWithValue(() => monday),
            kugouOfficialDailySyncStatusProvider.overrideWith(
              (_) => Stream.value(null),
            ),
          ],
          child: MaterialApp(
            theme: uiFixCaptureDirectory.isEmpty
                ? null
                : ThemeData(fontFamily: 'UiFixCJK'),
            builder: (context, child) =>
                RepaintBoundary(key: uiFixCaptureKey, child: child!),
            home: const KugouListeningStatisticsPage(
              session: owner,
              initialPeriod: KugouListenPeriod.week,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await captureUiFix(tester, '136-week-single-day');
      final chart = find.byKey(const ValueKey('kugou-report-chart'));
      expect(chart, findsOneWidget);
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.ancestor(of: chart, matching: find.byType(RepaintBoundary)).first,
      );
      final image = (await tester.runAsync(
        () => boundary.toImage(pixelRatio: 1),
      ))!;
      final rgba = (await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      ))!;
      // Sample the middle of Monday's actual plot column, away from its dot,
      // tooltip and horizontal grid. A lone path.moveTo paints no duration here.
      var colored = 0;
      for (var y = 62; y < 111; y++) {
        for (var x = 8; x <= 17; x++) {
          final offset = (y * image.width + x) * 4;
          if (rgba.getUint8(offset + 2) > rgba.getUint8(offset) + 15) colored++;
        }
      }
      image.dispose();
      expect(
        colored,
        greaterThan(80),
        reason: 'A positive isolated day needs a visible duration mark',
      );
      await tester.tap(find.text('查看时长明细'));
      await tester.pumpAndSettle();
      expect(find.text('官方暂未返回'), findsNWidgets(6));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
