import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/music_platform/data/embedded_music_server.dart';
import 'package:mesting_music/features/music_platform/data/kugou_listening_profile_repository.dart';
import 'package:mesting_music/features/music_platform/data/kugou_official_api.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/kugou_listening_profile.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/kugou_listening_profile_providers.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_listening_profile_pages.dart';
import 'package:mesting_music/features/music_platform/presentation/kugou_statistics_skin.dart';

import 'package:mesting_music/shared/widgets/liquid_glass_sheet.dart';
import 'package:mesting_music/shared/widgets/music_skeleton.dart';

import 'support/release_152_qa.dart';

const _session = PlatformSession(userId: '123', token: 'synthetic-only');
final _now = DateTime(2026, 11, 14);
final _years = {
  'stat_data': [
    {
      'year': 2023,
      'play_time': 167,
      'play_song_num': 3,
      'song_list': [
        {'ori_audio_name': '年度歌曲', 'mixsongid': 456, 'author_name': '歌手'},
      ],
    },
    {
      'year': 2025,
      'play_time': 201,
      'play_song_num': 4,
      'song_list': [
        {'ori_audio_name': '另一首歌曲', 'mixsongid': 789, 'author_name': '歌手'},
      ],
    },
    {'year': 2024, 'play_time': 360, 'play_song_num': 0, 'song_list': []},
  ],
};

class _Server implements MusicServer {
  @override
  Future<Uri> start() async => Uri.parse('http://127.0.0.1:12477');
}

KugouListeningProfileRepository _repository(
  http.Client client, {
  PlatformSession? Function()? current,
}) => KugouListeningProfileRepository(
  api: MusicPlatformApi(server: _Server(), client: client),
  official: KugouOfficialApi(
    client: client,
    currentIdentity: current ?? () => _session,
    device: () async => {
      'mid': 'fixture-mid',
      'uuid': 'fixture-uuid',
      'dfid': 'fixture-dfid',
    },
    clock: () => _now,
  ),
  clock: () => _now,
);

class _UiRepository extends KugouListeningProfileRepository {
  _UiRepository()
    : super(
        api: _repository(MockClient((_) async => http.Response('{}', 500))).api,
        official: _repository(
          MockClient((_) async => http.Response('{}', 500)),
        ).official,
        clock: () => _now,
      );
  @override
  Future<KugouListeningStatistics> statistics(
    PlatformSession owner,
    KugouListenPeriod period,
    DateTime date,
  ) async => KugouListeningStatistics(
    {
      'listen_duration': period == KugouListenPeriod.year ? 12060 : 900,
      'listen_total': 4,
      'accumulate_listen_days': 2,
      'dates': [
        {'listen_duration': 300},
        {'listen_duration': 600},
      ],
      'every_days': [
        {
          'date': '20261114',
          'duration': 900,
          'song_info': {'name': '今日歌曲'},
        },
      ],
      'rank_song': [
        {
          'count': 3,
          'song_info': {'name': '今日歌曲', 'singer_name': '示例歌手'},
        },
      ],
      if (period == KugouListenPeriod.week) ...{
        'song_memory_infos': [
          {
            'song_info': {'name': '回忆里的歌曲'},
            'first_listen': {'date': '20261112'},
            'accumulate_play': {'total': 12, 'duration': 720},
          },
        ],
        'longest_date': {
          'date': '20261112',
          'duration': 900,
          'song_infos': [
            {'name': '最长听歌日歌曲'},
          ],
        },
        'latest_date': {
          'ts': 1794416400,
          'song_info': {'name': '深夜歌曲'},
        },
      },
      'rank_singer': [
        {
          'total': 33,
          'singer_info': {'name': '对比度测试歌手'},
        },
      ],
    },
    period,
    date,
    _now,
  );
  @override
  Future<KugouAnnualOverview> annualOverview(PlatformSession owner) async =>
      KugouAnnualOverview.fromOfficial(_years, _now);
}

class _PendingRepository extends _UiRepository {
  final result = Completer<KugouListeningStatistics>();
  @override
  Future<KugouListeningStatistics> statistics(
    PlatformSession owner,
    KugouListenPeriod period,
    DateTime date,
  ) => result.future;
}

Future<void> _showDailyReport(
  WidgetTester tester,
  KugouListeningProfileReader reader,
) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        kugouListeningProfileReaderProvider.overrideWithValue(reader),
        kugouListeningProfileClockProvider.overrideWithValue(() => _now),
        kugouOfficialDailySyncStatusProvider.overrideWith(
          (_) => Stream.value(null),
        ),
      ],
      child: MaterialApp(
        theme: theme152(false),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const KugouListeningStatisticsPage(
          session: _session,
          initialPeriod: KugouListenPeriod.day,
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(initialize151QA);

  test(
    'annual tab uses normal signed auth, published years and minute units',
    () async {
      http.Request? sent;
      final repository = _repository(
        MockClient((request) async {
          sent = request;
          return http.Response.bytes(
            utf8.encode(jsonEncode({'status': 1, 'data': _years})),
            200,
          );
        }),
      );
      final overview = await repository.annualOverview(_session);
      expect(sent!.url.path, '/v1/user_year/song_count_stats');
      expect(sent!.url.queryParameters['userid'], '123');
      expect(sent!.url.queryParameters['token'], _session.token);
      expect(sent!.url.queryParameters.containsKey('clienttoken'), isFalse);
      expect(sent!.url.queryParameters.containsKey('kugouid'), isFalse);
      expect(overview.years.map((year) => year.year), [2025, 2023]);
      expect(overview.years.last.seconds, 167 * 60);
      expect(overview.years.last.songCount, 3);
      expect(overview.years.last.songs.single['ori_audio_name'], '年度歌曲');
      final fractional = KugouAnnualOverview.fromOfficial({
        'stat_data': [
          {
            'year': 2025,
            'play_time': 1.5,
            'play_song_num': 1,
            'song_list': [
              {'mixsongid': 456},
            ],
          },
        ],
      }, _now);
      expect(fractional.years.single.seconds, 90);
    },
  );

  test(
    'official unavailable annual payload preserves a successful reader snapshot',
    () async {
      var fail = false;
      final repository = _repository(
        MockClient(
          (_) async => http.Response.bytes(
            utf8.encode(jsonEncode({'status': 1, 'data': fail ? {} : _years})),
            200,
          ),
        ),
      );
      final reader = KugouListeningProfileReader(
        owner: _session,
        repository: repository,
      );
      addTearDown(reader.dispose);
      await reader.loadAnnualOverview();
      final first = reader.annualOverview.value;
      expect(first!.years.length, 2);
      fail = true;
      await reader.loadAnnualOverview(force: true);
      expect(reader.annualOverview.value, same(first));
      expect(reader.annualOverview.error, isNotNull);
    },
  );

  testWidgets(
    'published year opens native annual archive with its own signed request',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final requests = <http.Request>[];
      final repository = _repository(
        MockClient((request) async {
          requests.add(request);
          return http.Response.bytes(
            utf8.encode(
              jsonEncode({
                'status': 1,
                'data': request.url.path.endsWith('song_count_stats')
                    ? _years
                    : {
                        'year_data': {
                          'play_all': {
                            'total_play_duration': 12060,
                            'total_play_count': 4,
                          },
                          'login_days': {'days': 18},
                          'year_play_list': {
                            'list': [
                              {
                                'mixsongid': 456,
                                'songname': '年度歌曲',
                                'author_name': '年度歌手',
                                'play_cnt': 9,
                              },
                            ],
                          },
                          'top_singer_list': {
                            'list': {
                              'singer_id': 345,
                              'singer_name': '年度歌手',
                              'song_cnt': 17,
                            },
                          },
                          'style_top': {
                            'style_list': [
                              {'style': '流行', 'rate': 78},
                            ],
                          },
                        },
                      },
              }),
            ),
            200,
          );
        }),
      );
      final reader = KugouListeningProfileReader(
        owner: _session,
        repository: repository,
      );
      addTearDown(reader.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            kugouListeningProfileReaderProvider.overrideWithValue(reader),
            kugouListeningProfileClockProvider.overrideWithValue(() => _now),
            kugouOfficialDailySyncStatusProvider.overrideWith(
              (_) => Stream.value(null),
            ),
          ],
          child: MaterialApp(
            theme: theme152(true),
            debugShowCheckedModeBanner: false,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: capture151Builder(child!),
            ),
            home: const KugouListeningStatisticsPage(
              session: _session,
              initialPeriod: KugouListenPeriod.year,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('2025年度听歌报告'));
      await tester.pumpAndSettle();
      expect(find.byType(KugouAnnualReportPage), findsOneWidget);
      expect(find.text('年度歌曲'), findsWidgets);
      expect(find.text('陪伴18天'), findsOneWidget);
      expect(requests.last.url.path, '/v1/user_year/get_data');
      expect(requests.last.url.queryParameters['biz'], 'v2025');
      expect(requests.last.url.queryParameters['clienttoken'], _session.token);
      expect(requests.last.url.queryParameters.containsKey('token'), isFalse);
      await shot151(tester, '247-native-annual');
      final singerTitle = find.ancestor(
        of: find.text('年度歌手'),
        matching: find.byType(ListTile),
      );
      await tester.scrollUntilVisible(singerTitle, 100);
      await tester.pumpAndSettle();
      expect(singerTitle, findsOneWidget);
      final titleContext = tester.element(
        find.descendant(of: singerTitle, matching: find.byType(Text)).first,
      );
      final titleInk = DefaultTextStyle.of(titleContext).style.color!;
      final luminance = Color.alphaBlend(
        titleInk,
        Colors.white,
      ).computeLuminance();
      expect(1.05 / (luminance + .05), greaterThanOrEqualTo(4.5));
      await shot151(tester, '263-annual-singers-standard');
      await tester.scrollUntilVisible(find.text('年度音乐口味'), 160);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('流行'), 100);
      await tester.pumpAndSettle();
      expect(find.text('流行'), findsOneWidget);
      expect(find.text('78%'), findsOneWidget);
      await shot151(tester, '247-native-annual-preference');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'skin preference persists without changing the active account or report',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final scope = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      await scope
          .read(kugouStatisticsSkinProvider.notifier)
          .select(KugouStatisticsSkin.magazine);
      scope.dispose();
      final restarted = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(restarted.dispose);
      expect(
        restarted.read(kugouStatisticsSkinProvider),
        KugouStatisticsSkin.magazine,
      );
    },
  );

  testWidgets('sparse clocks keep hours, exact seconds and unknown slots', (
    tester,
  ) async {
    final reader = KugouListeningProfileReader(
      owner: _session,
      repository: _UiRepository(),
    );
    addTearDown(reader.dispose);
    reader.acceptStatistics(
      KugouListeningStatistics(
        {
          'listen_duration': 61,
          'clocks': [
            {'clock': 8, 'listen_duration': 61},
            {'clock': 21, 'listen_duration': 0},
          ],
        },
        KugouListenPeriod.day,
        _now,
        _now,
      ),
    );
    await _showDailyReport(tester, reader);
    await tester.pumpAndSettle();
    final chartSemantics = find.bySemanticsLabel('听歌时长图表');
    expect(tester.getSemantics(chartSemantics).value, '8点，1分1秒');
    final chart = tester.getRect(
      find.byKey(const ValueKey('kugou-report-chart')),
    );
    await tester.tapAt(
      Offset(chart.left + 12 + (chart.width - 24) * 21.5 / 24, chart.center.dy),
    );
    await tester.pump();
    expect(tester.getSemantics(chartSemantics).value, '21点，0秒');
    await tester.tapAt(
      Offset(chart.left + 12 + (chart.width - 24) * 9.5 / 24, chart.center.dy),
    );
    await tester.pump();
    expect(tester.getSemantics(chartSemantics).value, '9点，官方暂未返回');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('pending report uses static skeletons then real data', (
    tester,
  ) async {
    final repository = _PendingRepository();
    final reader = KugouListeningProfileReader(
      owner: _session,
      repository: repository,
    );
    addTearDown(reader.dispose);
    await _showDailyReport(tester, reader);
    expect(find.byType(MusicSkeletonBlock), findsNWidgets(3));
    expect(
      tester
          .widgetList<MusicSkeletonBlock>(find.byType(MusicSkeletonBlock))
          .every((block) => !block.animated),
      isTrue,
    );
    repository.result.complete(
      KugouListeningStatistics(
        {'listen_duration': 0},
        KugouListenPeriod.day,
        _now,
        _now,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(MusicSkeletonBlock), findsNothing);
    expect(find.text('0秒'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final skin in KugouStatisticsSkin.values) {
    for (final large in [false, true]) {
      testWidgets(
        'report periods share data across ${skin.name} appearance large=$large',
        (tester) async {
          tester.view.physicalSize = Size(large ? 320 : 390, 844);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          SharedPreferences.setMockInitialValues({
            kugouStatisticsSkinPreferenceKey: skin.name,
          });
          final prefs = await SharedPreferences.getInstance();
          final reader = KugouListeningProfileReader(
            owner: _session,
            repository: _UiRepository(),
          );
          addTearDown(reader.dispose);
          await tester.pumpWidget(
            ProviderScope(
              overrides: [
                sharedPreferencesProvider.overrideWithValue(prefs),
                kugouListeningProfileReaderProvider.overrideWithValue(reader),
                kugouListeningProfileClockProvider.overrideWithValue(
                  () => _now,
                ),
                kugouOfficialDailySyncStatusProvider.overrideWith(
                  (_) => Stream.value(null),
                ),
              ],
              child: MaterialApp(
                // The app and the report can select opposite brightness.
                // Use the actual host palette to expose leaked ListTile colors.
                theme: theme152(!skin.isDarkSurface),
                debugShowCheckedModeBanner: false,
                builder: (context, child) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    textScaler: TextScaler.linear(large ? 2 : 1),
                    disableAnimations: true,
                  ),
                  child: capture151Builder(child!),
                ),
                home: const KugouListeningStatisticsPage(session: _session),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(find.text('15分0秒'), findsOneWidget);
          await shot151(
            tester,
            '247-report-${skin.name}${large ? '-large' : ''}',
          );
          if (!large) {
            await tester.tap(find.text('11.09 - 11.15'));
            await tester.pumpAndSettle();
            expect(find.text('选择时间范围'), findsOneWidget);
            final sheet = find.byKey(liquidGlassSheetSurfaceKey);
            expect(sheet, findsOneWidget);
            final current = find.descendant(
              of: sheet,
              matching: find.widgetWithText(ListTile, '11.09 - 11.15'),
            );
            final previous = find.descendant(
              of: sheet,
              matching: find.widgetWithText(ListTile, '11.02 - 11.08'),
            );
            expect(tester.widget<ListTile>(current).selected, isTrue);
            expect(tester.widget<ListTile>(previous).trailing, isNull);
            expect(
              Theme.of(tester.element(current)).brightness,
              skin.isDarkSurface ? Brightness.dark : Brightness.light,
            );
            await shot151(tester, '263-date-choices-${skin.name}');
            await tester.tap(previous);
            await tester.pumpAndSettle();
          }
          final singer = find.text('对比度测试歌手');
          Future<void> checkRankColors({bool weekly = false}) async {
            await tester.scrollUntilVisible(singer, 120);
            await tester.pumpAndSettle();
            final titleColor = DefaultTextStyle.of(
              tester.element(singer),
            ).style.color!;
            final count = find.text(weekly ? '播放 33 次' : '收听33次');
            final countColor =
                tester.widget<Text>(count).style?.color ??
                DefaultTextStyle.of(tester.element(count)).style.color!;
            double contrast(Color ink) {
              final bg = skin.moduleColor.computeLuminance();
              final fg = Color.alphaBlend(
                ink,
                skin.moduleColor,
              ).computeLuminance();
              return bg >= fg
                  ? (bg + .05) / (fg + .05)
                  : (fg + .05) / (bg + .05);
            }

            expect(contrast(titleColor), greaterThanOrEqualTo(4.5));
            expect(contrast(countColor), greaterThanOrEqualTo(4.5));
          }

          Future<void> selectPeriod(String label) async {
            final period = find.text(label);
            await tester.scrollUntilVisible(period, -160);
            await Scrollable.ensureVisible(
              tester.element(period),
              alignment: .5,
            );
            await tester.pumpAndSettle();
            await tester.tap(period);
            await tester.pumpAndSettle();
          }

          await checkRankColors(weekly: true);
          expect(find.text('本周歌曲收听榜'), findsOneWidget);
          expect(find.text('本周歌手收听榜'), findsOneWidget);
          await tester.scrollUntilVisible(find.text('特别记忆'), 150);
          await tester.pumpAndSettle();
          expect(find.text('歌曲回忆'), findsOneWidget);
          expect(find.text('听歌最久'), findsOneWidget);
          expect(find.text('最晚听歌'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.ensureVisible(singer);
          await tester.pumpAndSettle();
          await shot151(
            tester,
            '263-singers-${skin.name}${large ? '-large' : ''}',
          );
          await selectPeriod('日');
          await checkRankColors();
          await selectPeriod('月');
          expect(find.text('15分0秒'), findsOneWidget);
          await tester.scrollUntilVisible(find.text('本月收听日历'), 120);
          await tester.pumpAndSettle();
          expect(find.text('本月收听日历'), findsOneWidget);
          await shot151(
            tester,
            '247-calendar-${skin.name}${large ? '-large' : ''}',
          );
          await checkRankColors();
          await selectPeriod('年');
          expect(find.text('2025年'), findsOneWidget);
          expect(find.text('3小时21分'), findsOneWidget);
          await shot151(
            tester,
            '247-annual-${skin.name}${large ? '-large' : ''}',
          );
          await tester.tap(find.byTooltip('听歌统计皮肤'));
          await tester.pumpAndSettle();
          expect(find.byKey(liquidGlassSheetSurfaceKey), findsOneWidget);
          expect(find.text('默认皮肤'), findsOneWidget);
          expect(find.text('暗黑皮肤'), findsOneWidget);
          expect(find.text('杂志风皮肤'), findsOneWidget);
          expect(find.text('个性换肤'), findsOneWidget);
          final closeIcon = find.byTooltip('关闭皮肤选择');
          final closeTheme = Theme.of(tester.element(closeIcon));
          expect(
            closeTheme.iconButtonTheme.style!.foregroundColor!.resolve({}),
            KugouStatisticsSkin.standard.ink,
          );
          final closeBackground = Color.alphaBlend(
            closeTheme.iconButtonTheme.style!.backgroundColor!.resolve({})!,
            Colors.white,
          );
          expect(closeBackground.computeLuminance(), greaterThan(.8));
          await shot151(
            tester,
            '247-picker-${skin.name}${large ? '-large' : ''}',
          );
          expect(tester.takeException(), isNull);
          final annualBefore = reader.annualOverview.value;
          final yearBefore = reader
              .statistics(KugouListenPeriod.year, DateTime(2025))
              .value;
          final next = KugouStatisticsSkin.values[(skin.index + 1) % 3];
          await tester.tap(find.text(next.label));
          await tester.tap(find.text('确定'));
          await tester.pumpAndSettle();
          expect(prefs.getString(kugouStatisticsSkinPreferenceKey), next.name);
          if (annualBefore != null) {
            expect(reader.annualOverview.value, same(annualBefore));
          }
          if (yearBefore != null) {
            expect(
              reader.statistics(KugouListenPeriod.year, DateTime(2025)).value,
              same(yearBefore),
            );
          }
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
}
