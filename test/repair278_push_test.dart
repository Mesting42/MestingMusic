import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/notifications/kugou_foreground_push.dart';

const _owner = PlatformSession(userId: '12345', token: 'synthetic-token');
const _device = {'mid': 'mid', 'uuid': 'uuid', 'dfid': 'dfid'};

class _Socket extends Stream<dynamic> implements WebSocket {
  final input = StreamController<dynamic>();
  final sent = <Object?>[];
  bool closed = false;
  @override
  Duration? pingInterval;
  @override
  StreamSubscription<dynamic> listen(
    void Function(dynamic)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => input.stream.listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  void add(dynamic value) => sent.add(value);
  @override
  Future<void> close([int? code, String? reason]) async {
    closed = true;
    await input.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> _push({String uid = '12345'}) => {
  '_t': 2,
  'uid': uid,
  'messages': [
    {
      'id': 'delivery-10',
      'md': 'listen',
      'm': jsonEncode({
        'tag': 'gentingsys',
        'msgid': '10',
        'msgtype': 3011,
        'message': jsonEncode({
          'msgtype': 3011,
          'live_mode': 1,
          'roomid': 42,
          'eid': 'test-event',
          'invitor': 54321,
        }),
      }),
    },
  ],
};

void main() {
  test('realtime handshake uses uid and preserves signed empty syt=', () {
    final uri = KugouForegroundPush.connectionUri(
      _owner,
      _device,
      'Test Android',
      DateTime.fromMillisecondsSinceEpoch(1700000000000),
    );
    expect(uri.scheme, 'wss');
    expect(uri.host, 'online.kugou.com');
    expect(uri.port, 1029);
    expect(uri.path, '/v2/mobile');
    expect(uri.queryParameters['uid'], _owner.userId);
    expect(uri.queryParameters.containsKey('userid'), isFalse);
    expect(uri.query.split('&'), contains('syt='));
    expect(uri.queryParameters['sv'], '1');
    expect(uri.queryParameters['machine'], 'Test Android');
  });

  test('push parser separates transport ACK from message identity', () {
    final batch = parseKugouPushMessages(_push(), _owner.userId);
    expect(batch.ids, ['delivery-10']);
    expect(batch.rows.single['msgid'], '10');
    expect(batch.rows.single['tag'], 'gentingsys');
    expect((batch.rows.single['message'] as Map)['roomid'], 42);
    expect(
      parseKugouPushMessages(_push(uid: '99999'), _owner.userId).rows,
      isEmpty,
    );
    expect(
      () => parseKugouPushMessages({
        '_t': 2,
        'uid': _owner.userId,
        'messages': List.filled(1001, {}),
      }, _owner.userId),
      throwsFormatException,
    );
  });

  test(
    'authenticated message is acknowledged after account-cache commit',
    () async {
      final socket = _Socket();
      final saved = Completer<void>();
      final delivered = Completer<void>();
      final client = KugouForegroundPush(
        owner: _owner,
        device: () async => _device,
        isCurrent: () => true,
        connect: (_) async => socket,
        deliver: (rows) async {
          expect(rows.single['tag'], 'gentingsys');
          delivered.complete();
          await saved.future;
        },
      );
      try {
        await client.start();
        socket.input.add(jsonEncode({'_t': 1, 'status': 1}));
        socket.input.add(jsonEncode(_push()));
        await delivered.future;
        expect(socket.sent, isEmpty);
        saved.complete();
        await Future<void>.delayed(Duration.zero);
        expect(socket.sent.map((value) => jsonDecode(value as String)), [
          {
            '_t': 2,
            'ids': ['delivery-10'],
          },
        ]);
        expect(client.state, 'connected');
        expect(client.received, 1);
      } finally {
        client.close();
      }
    },
  );

  test('account change while persisting blocks the old ACK', () async {
    final socket = _Socket();
    final saved = Completer<void>();
    var current = true;
    final entered = Completer<void>();
    final client = KugouForegroundPush(
      owner: _owner,
      device: () async => _device,
      isCurrent: () => current,
      connect: (_) async => socket,
      deliver: (_) async {
        entered.complete();
        await saved.future;
      },
    );
    try {
      await client.start();
      socket.input.add(jsonEncode({'_t': 1, 'status': 1}));
      socket.input.add(jsonEncode(_push()));
      await entered.future;
      current = false;
      saved.complete();
      await Future<void>.delayed(Duration.zero);
      expect(socket.sent, isEmpty);
    } finally {
      client.close();
    }
  });
}
