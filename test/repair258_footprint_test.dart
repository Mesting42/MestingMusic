import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/official_footprint.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/official_footprint_repository.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/listening_footprint_models.dart';
import 'package:mesting_music/features/music_platform/netease/footprint/footprint_scroll_link.dart';
import 'netease_v112_listening_test.dart' show session;
import 'netease_v114_workflows_test.dart' show eapiBody;

void main() {
  final sunday = DateTime.parse('2026-11-15T03:11:00+08:00');
  final current = FootprintPeriod.containing(sunday, FootprintScale.week);
  final previous = current.move(-1);
  Map<String, Object?> data(FootprintPeriod period, {int? minutes}) => {
    'code': 200,
    'data': {
      'startTime': period.start.millisecondsSinceEpoch,
      'endTime': period.end.millisecondsSinceEpoch,
      if (minutes != null)
        'listenTimeDistributionBlock': {
          'playDuration': minutes,
          'listenDays': minutes == 0 ? 0 : 2,
          'durationDetails': minutes == 0
              ? []
              : [
                  {'period': period.firstDay, 'duration': 1},
                  {'period': period.lastDay, 'duration': minutes - 1},
                ],
        },
    },
  };

  // Synthetic responses cover both supplied screenshots and the Sunday handoff.
  for (final minutes in [116, 358]) {
    test(
      'same-interval provisional $minutes minutes wins over premature history',
      () async {
        final calls = <String>[];
        final client = MockClient((request) async {
          calls.add(request.url.path);
          return http.Response(
            jsonEncode(
              data(
                previous,
                minutes: request.url.path.endsWith('/realtime/report')
                    ? minutes
                    : 0,
              ),
            ),
            200,
          );
        });
        addTearDown(client.close);
        final repo = OfficialFootprintRepository(
          NeteaseApi(client)..configure(session),
          now: () => sunday,
        );
        final report = await repo.report(previous, current: false);
        expect(report.period.seconds, minutes * 60);
        expect(report.listenDays, 2);
        expect(report.isRealtime, isTrue);
        expect(calls, ['/eapi/content/activity/listen/data/realtime/report']);
      },
    );
  }

  test(
    'wrong-week realtime and unpopulated history cannot become zero',
    () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode(
            data(
              request.url.path.endsWith('/realtime/report')
                  ? current
                  : previous,
              minutes: request.url.path.endsWith('/realtime/report')
                  ? 20
                  : null,
            ),
          ),
          200,
        ),
      );
      addTearDown(client.close);
      final repo = OfficialFootprintRepository(
        NeteaseApi(client)..configure(session),
        now: () => sunday,
      );
      await expectLater(
        repo.report(previous, current: false),
        throwsA(isA<FootprintPeriodUnavailable>()),
      );
    },
  );

  for (final missingDay in [false, true]) {
    test(
      'official monthly daily fallback requires complete selected coverage missing=$missingDay',
      () async {
        final client = MockClient((request) async {
          // These are synthetic server responses, not recorded account data.
          final isMonth =
              request.url.path.endsWith('/realtime/report') &&
              request.body.isNotEmpty;
          // EAPI bodies are encrypted; decode through the existing fixture helper.
          final payload = eapiBody(request);
          if (isMonth && payload['type'] == 'month') {
            final month = FootprintPeriod.containing(
              sunday,
              FootprintScale.month,
            );
            final response = data(month, minutes: 116);
            final body = response['data'] as Map;
            body['listenTimeDistributionBlock'] = {
              'playDuration': 116,
              'listenDays': 2,
              'durationDetails': [
                for (final day in month.dayKeys.where(
                  (day) => day.compareTo('2026-11-15') <= 0,
                ))
                  if (!(missingDay && day == '2026-11-14'))
                    {
                      'period': day,
                      'duration': day == '2026-11-14'
                          ? 115
                          : day == '2026-11-08'
                          ? 1
                          : 0,
                    },
              ],
            };
            return http.Response(jsonEncode(response), 200);
          }
          return http.Response(jsonEncode(data(previous)), 200);
        });
        addTearDown(client.close);
        final repo = OfficialFootprintRepository(
          NeteaseApi(client)..configure(session),
          now: () => sunday,
        );
        if (missingDay) {
          await expectLater(
            repo.report(previous, current: false),
            throwsA(isA<FootprintPeriodUnavailable>()),
          );
        } else {
          final report = await repo.report(previous, current: false);
          expect(report.period.seconds, 6960);
          expect(report.listenDays, 2);
          expect(report.days, hasLength(7));
          expect(report.fromMonthlyDays, isTrue);
        }
      },
    );
  }

  test(
    'new-week realtime falls back to matching published history including true zero',
    () async {
      final client = MockClient(
        (request) async => http.Response(
          jsonEncode(
            data(
              request.url.path.endsWith('/realtime/report')
                  ? current
                  : previous,
              minutes: request.url.path.endsWith('/realtime/report') ? 20 : 0,
            ),
          ),
          200,
        ),
      );
      addTearDown(client.close);
      final repo = OfficialFootprintRepository(
        NeteaseApi(client)..configure(session),
        now: () => sunday,
      );
      final report = await repo.report(previous, current: false);
      expect(report.period.seconds, 0);
      expect(report.period.hasDistribution, isTrue);
      expect(report.isRealtime, isFalse);
    },
  );

  testWidgets('header stays compact on reverse scroll until offset zero', (
    tester,
  ) async {
    final link = FootprintScrollLink();
    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          controller: link.controllers.first,
          children: const [SizedBox(height: 2400)],
        ),
      ),
    );
    final scroll = link.controllers.first;
    for (final offset in [300.0, 280.0, 10.0, 1.0]) {
      scroll.jumpTo(offset);
      await tester.pump();
      expect(link.collapse, link.range);
    }
    scroll.jumpTo(0);
    await tester.pump();
    expect(link.collapse, 0);
    await tester.pumpWidget(const SizedBox.shrink());
    link.dispose();
  });
}
