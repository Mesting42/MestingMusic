import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';

import '../../core/network/music_network_diagnostics.dart';
import '../../core/network/system_music_io_client.dart';
import '../../core/network/kugou_playback_diagnostics.dart';
import '../music_platform/data/kugou_short_token.dart';
import '../music_platform/domain/platform_session.dart';
import 'notification_models.dart';
import 'notification_sources.dart';
import 'notification_target.dart';

/// FollowListen 3011 messages use Kugou's authenticated realtime connection.
/// HTTP sync/poll is a separate offline-system feed and can omit these pushes.
/// The owner keeps this connection while its account and process remain alive,
/// including background playback. Android's scheduled poll handles recovery
/// after process death and remains subject to system scheduling.
class KugouForegroundPush {
  KugouForegroundPush({
    required this.owner,
    required this.device,
    required this.isCurrent,
    required this.deliver,
    this.machine = 'Android',
    this.onState,
    DateTime Function()? clock,
    Future<WebSocket> Function(Uri uri)? connect,
  }) : _clock = clock ?? DateTime.now,
       _connect = connect ?? _open;

  final PlatformSession owner;
  final Future<Map<String, dynamic>> Function() device;
  final bool Function() isCurrent;
  final Future<void> Function(List<Map<String, dynamic>> rows) deliver;
  final String machine;
  // State contains fixed labels/counters only. Credentials, request URLs and
  // message contents never enter diagnostic callbacks or exception strings.
  final void Function(String state, int received)? onState;
  final DateTime Function() _clock;
  final Future<WebSocket> Function(Uri uri) _connect;
  final _random = Random();
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  Timer? _retry, _authentication;
  Future<void> _delivery = Future.value();
  bool _closed = false, _connecting = false, _authenticated = false;
  int _attempt = 0, _pendingFrames = 0, received = 0;
  int _generation = 0;
  String state = 'idle';

  static Future<WebSocket> _open(Uri uri) async {
    final client = Platform.isWindows
        ? await MusicSystemNetwork.shared.cacheClient(
            uri.replace(scheme: 'https'),
          )
        : null;
    try {
      return await WebSocket.connect(
        uri.toString(),
        compression: CompressionOptions.compressionOff,
        customClient: client,
      );
    } finally {
      // A successful upgrade detaches its socket from the HTTP client.
      client?.close();
    }
  }

  static Uri connectionUri(
    PlatformSession owner,
    Map<String, dynamic> device,
    String machine,
    DateTime now,
  ) {
    final base = kugouNoticeParameters(owner, device, machine, now);
    final query = <String, String>{
      'chl': '201', // SystemUtils channel's shipped fallback.
      'machine': machine,
      'uid': owner.userId,
      'utype': '0',
      'token': kugouNativeToken(owner, now.millisecondsSinceEpoch ~/ 1000),
      'syt': '',
      'sv': '1',
      for (final key in [
        'dfid',
        'appid',
        'mid',
        'uuid',
        'clientver',
        'clienttime',
      ])
        key: base[key]!,
      if (owner.kugouAppId == 3116) 'clientver': '11590',
    };
    query['signature'] = kugouNoticeSignature(owner, query, '');
    // The native serializer always retains '=' for blank syt. Sign exactly
    // the values that are placed on the wire, including empty values.
    final encoded = query.entries
        .map(
          (entry) =>
              '${Uri.encodeQueryComponent(entry.key)}='
              '${Uri.encodeQueryComponent(entry.value)}',
        )
        .join('&');
    return Uri(
      scheme: 'wss',
      host: 'online.kugou.com',
      port: 1029,
      path: '/v2/mobile',
      query: encoded,
    );
  }

  bool get _current => !_closed && isCurrent();

  void _state(String value) {
    state = value;
    if (kugouPlaybackDiagnosticsEnabled) {
      final identity = sha256
          .convert(utf8.encode(owner.userId))
          .toString()
          .substring(0, 8);
      traceKugouPlayback(
        'push appid=${owner.kugouAppId} owner=$identity state=$value received=$received',
      );
    }
    onState?.call(value, received);
  }

  void _diagnostic(
    MusicNetworkOutcome outcome,
    MusicDiagnosticPhase phase, {
    int? status,
  }) => MusicNetworkDiagnostics.shared.record(
    platform: 'kugou',
    operation: MusicNetworkOperation.kugouMessagePush,
    outcome: outcome,
    phase: phase,
    status: status,
  );

  Future<void> start() async {
    if (!_current || _connecting || _socket != null) return;
    _connecting = true;
    final generation = ++_generation;
    _retry?.cancel();
    _state('connecting');
    try {
      final registered = await device();
      if (!_current) return;
      final uri = connectionUri(owner, registered, machine, _clock());
      final pending = _connect(uri);
      // A timed-out upgrade can still finish. Close that late socket instead
      // of leaving an orphaned authenticated connection for this account.
      WebSocket? opened;
      pending.then((socket) {
        if (!_current || generation != _generation) {
          unawaited(socket.close());
        }
      }, onError: (Object _) {});
      opened = await pending.timeout(const Duration(seconds: 15));
      if (!_current || generation != _generation) {
        await opened.close();
        return;
      }
      _socket = opened;
      _diagnostic(
        MusicNetworkOutcome.success,
        MusicDiagnosticPhase.networkSend,
      );
      opened.pingInterval = const Duration(seconds: 30);
      _authenticated = false;
      _authentication = Timer(const Duration(seconds: 10), () {
        if (!_authenticated && identical(_socket, opened)) _disconnect();
      });
      _subscription = opened.listen(
        (frame) => _enqueue(frame, opened!),
        onError: (Object _) {
          if (identical(_socket, opened)) _disconnect();
        },
        onDone: () {
          if (identical(_socket, opened)) _disconnect();
        },
        cancelOnError: true,
      );
    } on Object {
      _generation++;
      _state('unavailable');
      _diagnostic(
        MusicNetworkOutcome.connection,
        MusicDiagnosticPhase.networkSend,
      );
      _scheduleRetry();
    } finally {
      _connecting = false;
    }
  }

  void _enqueue(Object? frame, WebSocket source) {
    if (!_current || !identical(_socket, source)) return;
    // Text is the official protocol. Bound both decode work and the queue
    // while an account-cache write is in progress.
    if (frame is! String ||
        frame.length > 1024 * 1024 ||
        _pendingFrames >= 16) {
      _disconnect();
      return;
    }
    _pendingFrames++;
    _delivery = _delivery
        .then((_) async {
          if (_current && identical(_socket, source)) {
            await _receive(frame, source);
          }
        })
        .catchError((Object _) {
          if (identical(_socket, source)) _disconnect();
        })
        .whenComplete(() => _pendingFrames--);
  }

  Future<void> _receive(String text, WebSocket source) async {
    final frame = noticeMap(jsonDecode(text));
    final kind = int.tryParse('${frame['_t']}');
    if (kind == 1) {
      _authentication?.cancel();
      if ('${frame['status']}' != '1') {
        // An explicit authentication rejection waits for a new app/account
        // lifecycle instead of repeatedly sending the same rejected login.
        _state('rejected');
        _diagnostic(
          MusicNetworkOutcome.business,
          MusicDiagnosticPhase.responseValidate,
          status: int.tryParse('${frame['status']}'),
        );
        _disconnect(retry: false);
        return;
      }
      _authenticated = true;
      _attempt = 0;
      _state('connected');
      _diagnostic(
        MusicNetworkOutcome.success,
        MusicDiagnosticPhase.responseValidate,
        status: 1,
      );
      return;
    }
    if (kind != 2 || !_authenticated) return;
    final batch = parseKugouPushMessages(frame, owner.userId);
    if (batch.rows.isNotEmpty) await deliver(batch.rows);
    if (!_current || !identical(_socket, source)) return;
    // Commit locally before acknowledging the original push envelope. The
    // account history then survives navigation and process death.
    if (batch.ids.isNotEmpty) {
      source.add(jsonEncode({'_t': 2, 'ids': batch.ids}));
    }
    received += batch.rows.length;
    if (batch.rows.isNotEmpty) {
      _diagnostic(
        MusicNetworkOutcome.success,
        MusicDiagnosticPhase.responseDecode,
        status: 2,
      );
    }
    _state('connected');
  }

  void _scheduleRetry() {
    if (!_current || _retry != null) return;
    final seconds = min(60, 5 * (1 << min(_attempt++, 4)));
    _retry = Timer(
      Duration(seconds: seconds, milliseconds: _random.nextInt(1000)),
      () {
        _retry = null;
        unawaited(start());
      },
    );
  }

  void _disconnect({bool retry = true}) {
    _generation++;
    _authentication?.cancel();
    _authentication = null;
    final old = _socket;
    _socket = null;
    _authenticated = false;
    unawaited(_subscription?.cancel());
    _subscription = null;
    unawaited(old?.close());
    if (retry) {
      _state('disconnected');
      _scheduleRetry();
    }
  }

  void close() {
    _closed = true;
    _retry?.cancel();
    _retry = null;
    _disconnect(retry: false);
    _state('closed');
  }
}

/// A websocket envelope contains JSON message strings in `m`. Keep the outer
/// delivery IDs separate from MsgEntity.msgid, which identifies inbox content.
({List<Map<String, dynamic>> rows, List<String> ids}) parseKugouPushMessages(
  Map<String, dynamic> frame,
  String ownerId,
) {
  if ('${frame['_t']}' != '2' || '${frame['uid']}' != ownerId) {
    return (rows: const [], ids: const []);
  }
  final messages = frame['messages'];
  if (messages is! List || messages.length > 1000) {
    throw const FormatException('Invalid realtime message batch');
  }
  final rows = <Map<String, dynamic>>[];
  final ids = <String>[];
  for (final value in messages) {
    final envelope = noticeMap(value);
    final id = envelope['id'];
    if (id is! String || id.isEmpty || id.length > 256) {
      throw const FormatException('Invalid realtime receipt identity');
    }
    final row = noticeMap(envelope['m']);
    final tag = NoticeTarget.messageTag(row['tag']);
    final content = noticeMap(row['message']);
    // Unsupported command tags are acknowledged by the transport but never
    // turned into executable actions. The account history applies its own
    // normal message validation before these content rows are committed.
    if (tag.isNotEmpty &&
        NoticeTarget.identifier(row['msgid']).isNotEmpty &&
        content.isNotEmpty) {
      rows.add({...row, 'md': envelope['md'], 'message': content});
    }
    ids.add(id);
  }
  return (rows: rows, ids: ids);
}
