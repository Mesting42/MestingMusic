import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter_test/flutter_test.dart';
import 'package:ring_download_sdk/compat.dart';
import 'package:ring_download_sdk/src/p8p/diagnostics.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Windows batches diagnostic bursts and exports the latest 200', (
    tester,
  ) async {
    const key = 'app_upgrade.p2p.diagnostics';
    SharedPreferences.setMockInitialValues({
      key: [
        for (var i = 0; i < 198; i++) jsonEncode({'task': i}),
      ],
    });
    final prefs = await SharedPreferences.getInstance();
    void record(int task) => AppUpgradeP2PDiagnostics.record(
      AppUpgradeP2PDiagnostic(stage: 'transfer', code: 'started', task: task),
    );

    record(198);
    await tester.pump(const Duration(milliseconds: 200));
    record(199);
    await tester.pump(const Duration(milliseconds: 49));
    expect(prefs.getStringList(key), hasLength(198));
    await tester.pump(const Duration(milliseconds: 1));
    expect(prefs.getStringList(key), hasLength(200));

    record(200);
    final firstRead = AppUpgradeP2PDiagnostics.read();
    record(201);
    final secondRead = AppUpgradeP2PDiagnostics.read();
    await firstRead;
    expect((await secondRead).map((row) => (row as Map)['task']), [
      for (var i = 2; i <= 201; i++) i,
    ]);
  }, skip: !Platform.isWindows);

  test(
    'negotiated reconnect events retain their closed diagnostic vocabulary',
    () {
      for (final code in [
        'peer_reconnect_releasing',
        'peer_reconnect_started',
        'peer_reconnect_zero_reply',
        'peer_reconnect_unconfirmed',
        'peer_close',
      ]) {
        expect(AppUpgradeP2PDiagnostic.safeCode(code), code);
        expect(
          AppUpgradeP2PDiagnostic(
            stage: 'attempt',
            code: code,
          ).toJson()['code'],
          code,
        );
      }
      expect(
        AppUpgradeP2PDiagnostic.safeCode('private-session-token'),
        'unknown_error',
      );
    },
  );
  test(
    'all source stop reasons survive JSON without identities or exception text',
    () {
      for (final reason in P8PDiagnosticCode.values) {
        final event = P8PSourceDiagnostic(
          reason,
          alias: 'private-session-token',
          actualBytes: -1,
          expectedBytes: 1 << 30,
        );
        expect(event.alias, isNull);
        final json = AppUpgradeP2PDiagnostic(
          stage: 'transfer',
          code: reason.code,
          actualBytes: event.actualBytes,
          expectedBytes: event.expectedBytes,
        ).toJson();
        expect(json['code'], reason.code);
        expect(json['actual_bytes'], 0);
        expect(json['expected_bytes'], 1048576);
        expect(json.toString(), isNot(contains('private-session-token')));
      }
    },
  );
  test('each fixed source profile is a small complete JSON record', () {
    for (final alias in ['peer1', 'peer2', 'seed', 'https']) {
      final event = AppUpgradeP2PDiagnostic(
        stage: 'performance',
        code: 'source_profile',
        source: alias.startsWith('peer') ? 'peer' : alias,
        attempt: alias == 'https' ? null : alias,
        appVersion: 'a' * 40,
        elapsedMs: 604800000,
        metrics: {
          for (final key in [
            'requests',
            'verified_bytes',
            'busy_us',
            'cancelled',
            'failures',
          ])
            'source_${alias}_$key': 1 << 60,
        },
      ).toJson();
      final encoded = jsonEncode(event);
      expect(utf8.encode('[AppUpgradeP2P] $encoded').length, lessThan(800));
      expect(event['code'], 'source_profile');
      expect((jsonDecode(encoded)['metrics'] as Map).length, 5);
    }
  });

  test('scheduling metrics survive without arbitrary metric keys', () {
    const counters = {
      'queue_pressure_rescues': 1,
      'prefix_eta_rescues': 2,
      'moving_seed_https_rescues': 3,
      'moving_peer_https_rescues': 1,
      'moving_peer_https_wins': 1,
      'write_gap_us': 1100000,
      'write_gap_io_us': 8500,
      'write_gap_piece': 75,
      'write_gap_prefix': 71,
      'draining_sibling_https_rescues': 1,
      'draining_sibling_peer_rescues': 1,
      'stalled_peer_rescues': 4,
      'https_owner_peer_rescues': 5,
      'tail_queue_limited': 1,
      'android_peer_lead_limited': 1,
      'android_peer_spare_refills': 1,
    };
    const event = AppUpgradeP2PDiagnostic(
      stage: 'performance',
      code: 'multisource_profile',
      metrics: {...counters, 'private_peer_rescues': 6},
    );
    expect(event.toJson()['metrics'], counters);
  });

  test('fixed per-source metrics cross the closed diagnostic boundary', () {
    final input = <String, int>{
      for (final source in ['peer1', 'peer2', 'seed', 'https'])
        for (final metric in [
          'requests',
          'verified_bytes',
          'busy_us',
          'cancelled',
          'failures',
        ])
          'source_${source}_$metric': 7,
      'source_private_token_requests': 7,
      'source_peer1_private_metric': 7,
      'source_peer1_url': 7,
    };
    final exported = AppUpgradeP2PDiagnostic(
      stage: 'performance',
      code: 'multisource_profile',
      metrics: input,
    ).toJson();
    final metrics = exported['metrics'] as Map;
    expect(metrics.length, 20);
    expect(metrics['source_peer1_requests'], 7);
    expect(
      metrics.keys.any(
        (key) =>
            key.toString().contains('private') ||
            key.toString().endsWith('_url'),
      ),
      false,
    );
  });
  for (final code in const [
    'upload_send_timeout',
    'upload_queue_timeout',
    'upload_buffer_query_timeout',
    'upload_buffer_unavailable',
    'upload_timeout',
  ]) {
    test('$code survives the actual diagnostic JSON boundary', () {
      final exported = AppUpgradeP2PDiagnostic(
        stage: 'sharing',
        code: code,
      ).toJson();
      expect(exported['stage'], 'sharing');
      expect(exported['code'], code);
    });
  }
  test('untrusted values remain excluded by the closed vocabulary', () {
    for (final code in const [
      '192.168.1.99',
      'https://private.example/apk?token=secret',
      'session_0123456789abcdef',
      'private-upload-path',
      'upload_timeout_secret',
      '',
    ]) {
      final exported = AppUpgradeP2PDiagnostic(
        stage: 'sharing',
        code: code,
      ).toJson();
      expect(exported['code'], 'unknown_error');
      if (code.isNotEmpty) {
        expect(exported.toString(), isNot(contains(code)));
      }
    }
  });
}
