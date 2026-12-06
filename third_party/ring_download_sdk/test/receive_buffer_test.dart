import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:ring_download_sdk/src/sdk/receive_buffer.dart';
import 'package:ring_download_sdk/ring_download_sdk.dart';

const channel = MethodChannel('ring_download_sdk/test_receive_buffer');
String candidate(
  int port, {
  String address = '192.0.2.10',
  String type = 'host',
  String protocol = 'udp',
}) => 'candidate:123 1 $protocol 2122260223 $address $port typ $type';
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 15));

List<StatsReport> selectedStats({
  bool select = true,
  Map<String, Object> local = const {
    'candidateType': 'srflx',
    'address': '198.51.100.13',
    'port': 58000,
    'relatedAddress': '192.0.2.10',
    'relatedPort': '45001',
  },
}) => [
  StatsReport('dtls', 'transport', 0, {
    if (select) 'selectedCandidatePairId': 'selected',
  }),
  StatsReport('selected', 'candidate-pair', 0, {
    'localCandidateId': 'local',
    'remoteCandidateId': 'remote',
    'state': 'succeeded',
    'nominated': true,
  }),
  StatsReport('local', 'local-candidate', 0, {'protocol': 'udp', ...local}),
  StatsReport('remote', 'remote-candidate', 0, {
    'protocol': 'udp',
    'candidateType': 'srflx',
  }),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  setUp(() {
    calls = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'tuneRtcReceiveBuffer'
          ? {'code': 'adjusted'}
          : true;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'large lab target uses its own native call and trusts the measured size',
    () async {
      final observation = Completer<RingDownloadDiagnostic>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'tuneLargeRtcReceiveBuffer'
            ? {'code': 'unchanged', 'matched': 1, 'minBufferBytes': 2097152}
            : true;
      });
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        largeBufferForLab: true,
        onDiagnostic: observation.complete,
      );
      owner.addCandidate(candidate(45000));
      final result = await observation.future.timeout(
        const Duration(seconds: 1),
      );
      await owner.close();
      expect(calls.map((call) => call.method), [
        'beginRtcReceiveBuffer',
        'tuneLargeRtcReceiveBuffer',
        'closeRtcReceiveBuffer',
      ]);
      expect(result.minReceiveBufferBytes, 2097152);
    },
  );

  test('reads only the selected ICE base after batch tuning', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'tuneRtcReceiveBuffer' => {
          'code': 'adjusted',
          'matched': 2,
          'minBufferBytes': 425984,
        },
        'readRtcReceiveBuffer' => {
          'code': 'unchanged',
          'matched': 1,
          'minBufferBytes': 2097152,
        },
        _ => true,
      };
    });
    final observations = <RingDownloadDiagnostic>[];
    final owner = RingRtcReceiveBufferOwner(
      channel: channel,
      onDiagnostic: observations.add,
      observeSelectedSocket: true,
    );
    owner.addCandidate(candidate(45000));
    owner.addCandidate(candidate(45001));
    await settle();
    await owner.observeSelectedBuffer(() async => selectedStats(), 'peer1');
    await owner.close();
    expect(
      calls
          .singleWhere((call) => call.method == 'readRtcReceiveBuffer')
          .arguments['bindings'],
      [
        {'address': '192.0.2.10', 'port': 45001},
      ],
    );
    expect(observations.last.toJson(), {
      'stage': 'rtc',
      'code': 'receive_buffer_selected_read',
      'attempt': 'peer1',
      'matchedReceiveSockets': 1,
      'minReceiveBufferBytes': 2097152,
    });
  });

  test(
    'reports unknown without a selected and previously advertised base',
    () async {
      final observations = <RingDownloadDiagnostic>[];
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onDiagnostic: observations.add,
        observeSelectedSocket: true,
      );
      owner.addCandidate(candidate(45000));
      for (final reports in [
        selectedStats(),
        selectedStats(select: false),
        selectedStats(local: {'candidateType': 'srflx', 'port': 45000}),
        selectedStats(
          local: {
            'candidateType': 'relay',
            'relatedAddress': '192.0.2.10',
            'relatedPort': 45000,
          },
        ),
      ]) {
        await owner.observeSelectedBuffer(() async => reports, 'seed');
        expect(observations.last.code, 'receive_buffer_selected_unknown');
        expect(observations.last.minReceiveBufferBytes, isNull);
      }
      await owner.close();
      expect(
        calls.any((call) => call.method == 'readRtcReceiveBuffer'),
        isFalse,
      );
    },
  );

  test(
    'closing during selected pair stats fences native read and event',
    () async {
      final observations = <RingDownloadDiagnostic>[];
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onDiagnostic: observations.add,
        observeSelectedSocket: true,
      );
      final entered = Completer<void>();
      final stats = Completer<List<StatsReport>>();
      final sampling = owner.observeSelectedBuffer(() {
        entered.complete();
        return stats.future;
      }, 'peer1');
      await entered.future;
      await owner.close();
      stats.complete(selectedStats());
      await sampling;
      expect(observations, isEmpty);
      expect(
        calls.any((call) => call.method == 'readRtcReceiveBuffer'),
        isFalse,
      );
    },
  );

  test(
    'reports actual minimum buffer with only bounded numeric socket facts',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method != 'tuneRtcReceiveBuffer') return true;
        return {
          'code': 'adjusted',
          'matched': 2,
          'minBufferBytes': 425984,
          'address': 'PRIVATE-ADDRESS',
          'owner': 'PRIVATE-OWNER',
        };
      });
      final observations = <RingDownloadDiagnostic>[];
      final legacy = <String>[];
      final observed = Completer<void>();
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onResult: legacy.add,
        onDiagnostic: (event) {
          observations.add(event);
          observed.complete();
          throw StateError('optional observer');
        },
      );
      owner.addCandidate(candidate(45000));
      await observed.future.timeout(const Duration(seconds: 1));
      await owner.close();
      expect(legacy, ['receive_buffer_adjusted']);
      expect(observations.single.toJson(), {
        'stage': 'rtc',
        'code': 'receive_buffer_adjusted',
        'minReceiveBufferBytes': 425984,
        'matchedReceiveSockets': 2,
      });
    },
  );

  test(
    'invalid or absent native measurements stay unknown in diagnostics',
    () async {
      for (final values in <Map<String, Object?>>[
        {'code': 'adjusted'},
        {'code': 'adjusted', 'matched': true, 'minBufferBytes': 2097152},
        {'code': 'adjusted', 'matched': 9, 'minBufferBytes': 2097152},
        {'code': 'adjusted', 'matched': -1, 'minBufferBytes': 2097152},
        {'code': 'adjusted', 'matched': 0, 'minBufferBytes': 2097152},
        {'code': 'adjusted', 'matched': 1, 'minBufferBytes': 0},
        {'code': 'adjusted', 'matched': 1, 'minBufferBytes': 425984.0},
        {'code': 'adjusted', 'matched': 1, 'minBufferBytes': 67108865},
        {'code': 'PRIVATE-URL', 'matched': 1, 'minBufferBytes': 2097152},
      ]) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          return call.method == 'tuneRtcReceiveBuffer' ? values : true;
        });
        final observed = Completer<RingDownloadDiagnostic>();
        final owner = RingRtcReceiveBufferOwner(
          channel: channel,
          onDiagnostic: observed.complete,
        );
        owner.addCandidate(candidate(45000));
        final event = await observed.future.timeout(const Duration(seconds: 1));
        await owner.close();
        expect(event.minReceiveBufferBytes, isNull, reason: values.toString());
        expect(event.toJson().containsKey('minReceiveBufferBytes'), false);
        expect(event.toJson().toString(), isNot(contains('PRIVATE')));
      }
    },
  );

  test(
    'retirement from the legacy observer fences the numeric observation',
    () async {
      final observations = <RingDownloadDiagnostic>[];
      final retired = Completer<void>();
      late final RingRtcReceiveBufferOwner owner;
      owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onResult: (_) {
          unawaited(owner.close().then((_) => retired.complete()));
        },
        onDiagnostic: observations.add,
      );
      owner.addCandidate(candidate(45000));
      await retired.future.timeout(const Duration(seconds: 1));
      expect(observations, isEmpty);
    },
  );

  test('only numeric, unicast host UDP candidates are eligible', () {
    expect(
      RingRtcReceiveBufferOwner.hostBinding(candidate(45000))?['port'],
      45000,
    );
    expect(
      RingRtcReceiveBufferOwner.hostBinding(
        candidate(45000, address: '2001:db8::1'),
      )?['family'],
      6,
    );
    for (final value in [
      candidate(0),
      candidate(65536),
      candidate(1234, type: 'srflx'),
      candidate(1234, protocol: 'tcp'),
      candidate(1234, address: 'device.local'),
      candidate(1234, address: '127.0.0.1'),
      candidate(1234, address: '169.254.1.2'),
      candidate(1234, address: '224.0.0.1'),
      candidate(1234, address: '0.0.0.0'),
      candidate(1234, address: '::'),
      candidate(1234, address: '::1'),
      candidate(1234, address: 'fe80::1'),
      candidate(1234, address: '::ffff:192.0.2.1'),
      candidate(1234).replaceFirst('2122260223', '4294967296'),
      candidate(1234).replaceFirst('candidate:123', 'candidate:'),
    ]) {
      expect(
        RingRtcReceiveBufferOwner.hostBinding(value),
        isNull,
        reason: value,
      );
    }
  });
  test(
    'batches at most eight bindings, deduplicates an identical binding, and exposes no SDP',
    () async {
      final events = <String>[];
      final observations = <RingDownloadDiagnostic>[];
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onResult: events.add,
        onDiagnostic: observations.add,
      );
      owner.addCandidate(candidate(45000));
      owner.addCandidate(candidate(45000));
      for (var i = 1; i < 20; i++) {
        owner.addCandidate(candidate(45000 + i));
      }
      await settle();
      await owner.close();
      final tunes = calls
          .where((call) => call.method == 'tuneRtcReceiveBuffer')
          .toList();
      expect(tunes.length, 1);
      final args = tunes.single.arguments as Map;
      expect(args['bindings'], hasLength(8));
      expect(args.keys, unorderedEquals(['owner', 'bindings', 'expiresAt']));
      expect(args['owner'], matches(RegExp(r'^[a-f0-9]{32}$')));
      expect(events, ['receive_buffer_adjusted']);
    },
  );
  test(
    'same-port interfaces leave room for other ports within two batches',
    () async {
      final twoBatches = Completer<void>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'tuneRtcReceiveBuffer') {
          if (calls.where((c) => c.method == call.method).length == 2) {
            twoBatches.complete();
          }
          return {'code': 'adjusted'};
        }
        return true;
      });
      final owner = RingRtcReceiveBufferOwner(channel: channel);
      owner.addCandidate(candidate(45000));
      owner.addCandidate(candidate(45000, address: '192.0.2.11'));
      owner.addCandidate(candidate(45000, address: '192.0.2.12'));
      for (var port = 45001; port <= 45007; port++) {
        owner.addCandidate(candidate(port));
      }
      await twoBatches.future.timeout(const Duration(seconds: 1));
      await settle();
      await owner.close();
      final tunes = calls
          .where((c) => c.method == 'tuneRtcReceiveBuffer')
          .toList();
      expect(tunes, hasLength(2));
      expect(tunes[0].arguments['bindings'], [
        {'address': '192.0.2.10', 'port': 45000},
        for (var port = 45001; port <= 45006; port++)
          {'address': '192.0.2.10', 'port': port},
      ]);
      expect(tunes[1].arguments['bindings'], [
        {'address': '192.0.2.11', 'port': 45000},
      ]);
      expect(
        tunes.expand((call) => (call.arguments['bindings'] as List)),
        hasLength(8),
      );
    },
  );
  test('equivalent IPv6 addresses share one tuning reservation', () async {
    final owner = RingRtcReceiveBufferOwner(channel: channel);
    owner.addCandidate(candidate(45000, address: '2001:db8::1'));
    owner.addCandidate(
      candidate(45000, address: '2001:0db8:0000:0000:0000:0000:0000:0001'),
    );
    await settle();
    await owner.close();
    final tunes = calls
        .where((c) => c.method == 'tuneRtcReceiveBuffer')
        .toList();
    expect(tunes, hasLength(1));
    expect(tunes.single.arguments['bindings'], hasLength(1));
  });
  test('retirement fences a retained same-port interface', () async {
    final started = Completer<void>(), reply = Completer<Object?>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'tuneRtcReceiveBuffer') {
        started.complete();
        return reply.future;
      }
      return true;
    });
    final owner = RingRtcReceiveBufferOwner(channel: channel);
    owner.addCandidate(candidate(45000));
    owner.addCandidate(candidate(45000, address: '192.0.2.11'));
    await started.future;
    await owner.close();
    reply.complete({'code': 'adjusted'});
    await settle();
    expect(
      calls.where((c) => c.method == 'tuneRtcReceiveBuffer'),
      hasLength(1),
    );
  });
  test('selected IPv6 base matches an equivalent advertised address', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return switch (call.method) {
        'tuneRtcReceiveBuffer' => {
          'code': 'adjusted',
          'matched': 1,
          'minBufferBytes': 2097152,
        },
        'readRtcReceiveBuffer' => {
          'code': 'unchanged',
          'matched': 1,
          'minBufferBytes': 2097152,
        },
        _ => true,
      };
    });
    final observations = <RingDownloadDiagnostic>[];
    final owner = RingRtcReceiveBufferOwner(
      channel: channel,
      observeSelectedSocket: true,
      onDiagnostic: observations.add,
    );
    owner.addCandidate(
      candidate(45000, address: '2001:0db8:0000:0000:0000:0000:0000:0001'),
    );
    await settle();
    await owner.observeSelectedBuffer(
      () async => selectedStats(
        local: {
          'candidateType': 'host',
          'address': '2001:db8::1',
          'port': 45000,
        },
      ),
      'peer1',
    );
    await owner.close();
    expect(observations.last.code, 'receive_buffer_selected_read');
    expect(
      calls
          .singleWhere((c) => c.method == 'readRtcReceiveBuffer')
          .arguments['bindings'],
      [
        {'address': '2001:db8::1', 'port': 45000},
      ],
    );
  });
  test(
    'a candidate arriving while a batch is pending gets only one remaining batch',
    () async {
      final gate = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'tuneRtcReceiveBuffer' &&
            calls.where((c) => c.method == call.method).length == 1) {
          return gate.future;
        }
        return call.method == 'tuneRtcReceiveBuffer'
            ? {'code': 'unchanged'}
            : true;
      });
      final owner = RingRtcReceiveBufferOwner(channel: channel);
      owner.addCandidate(candidate(45000));
      await settle();
      owner.addCandidate(candidate(45001));
      await settle();
      gate.complete({'code': 'adjusted'});
      await settle();
      owner.addCandidate(candidate(45002));
      await settle();
      await owner.close();
      expect(
        calls.where((c) => c.method == 'tuneRtcReceiveBuffer'),
        hasLength(2),
      );
    },
  );
  test(
    'retirement fences a delayed begin and old candidates cannot tune a new owner',
    () async {
      final begin = Completer<Object?>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return call.method == 'beginRtcReceiveBuffer' ? begin.future : true;
      });
      final old = RingRtcReceiveBufferOwner(channel: channel);
      old.addCandidate(candidate(45000));
      await settle();
      await old.close();
      old.addCandidate(candidate(45001));
      begin.complete(true);
      await settle();
      expect(calls.where((c) => c.method == 'tuneRtcReceiveBuffer'), isEmpty);
      final next = RingRtcReceiveBufferOwner(channel: channel);
      await settle();
      await next.close();
      final ids = calls
          .where((c) => c.method == 'beginRtcReceiveBuffer')
          .map((c) => (c.arguments as Map)['owner'])
          .toSet();
      expect(ids, hasLength(2));
    },
  );
  test(
    'missing plugin, rejected native capability and host diagnostics cannot fail close',
    () async {
      for (final mode in ['missing', 'unsupported', 'observer']) {
        messenger.setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (mode == 'missing') throw MissingPluginException();
          if (call.method == 'beginRtcReceiveBuffer') {
            return mode != 'unsupported';
          }
          return call.method == 'tuneRtcReceiveBuffer'
              ? {'code': 'private-untrusted-url'}
              : true;
        });
        final events = <String>[];
        final owner = RingRtcReceiveBufferOwner(
          channel: channel,
          onResult: (code) {
            events.add(code);
            throw StateError('observer');
          },
        );
        owner.addCandidate(candidate(45000));
        await settle();
        await owner.close();
        expect(events, everyElement('receive_buffer_unavailable'));
      }
    },
  );
  test(
    'stalled native replies have a fixed bound and late replies emit no result',
    () async {
      final gate = Completer<Object?>();
      final started = Completer<void>();
      final events = <String>[];
      final observations = <RingDownloadDiagnostic>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'tuneRtcReceiveBuffer') {
          started.complete();
          return gate.future;
        }
        return true;
      });
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onResult: events.add,
        onDiagnostic: observations.add,
      );
      owner.addCandidate(candidate(45000));
      await started.future;
      await owner.close();
      gate.complete({'code': 'adjusted'});
      await settle();
      expect(events, isEmpty);
      expect(observations, isEmpty);
      final count = calls.length;
      owner.addCandidate(candidate(45002));
      await settle();
      expect(calls, hasLength(count));
    },
  );

  test(
    'an unresponsive tuning call reports a bounded optional failure while the owner stays live',
    () async {
      final gate = Completer<Object?>(), observed = Completer<String>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        return call.method == 'tuneRtcReceiveBuffer' ? gate.future : true;
      });
      final owner = RingRtcReceiveBufferOwner(
        channel: channel,
        onResult: (code) {
          if (!observed.isCompleted) observed.complete(code);
        },
      );
      owner.addCandidate(candidate(45000));
      expect(
        await observed.future.timeout(const Duration(seconds: 2)),
        'receive_buffer_unavailable',
      );
      await owner.close();
      gate.complete({'code': 'adjusted'});
      await settle();
    },
  );
}
