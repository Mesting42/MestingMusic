import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uuid/uuid.dart';
import '../core/services/app_upgrade_receive_buffer.dart';
import 'models.dart';

/// One RTC receive owner. Signalling never awaits tuning. Closing fences new
/// calls and requests native closure before RTC teardown, with a fixed bound.
class RingRtcReceiveBufferOwner
    implements AppUpgradeReceiveBufferOwner, AppUpgradeReceiveBufferObserver {
  RingRtcReceiveBufferOwner({
    MethodChannel? channel,
    void Function(String)? onResult,
    void Function(RingDownloadDiagnostic)? onDiagnostic,
    this.observeSelectedSocket = false,
    this.largeBufferForLab = false,
  }) : _channel = channel ?? const MethodChannel('ring_download_sdk/network'),
       _onResult = onResult,
       _onDiagnostic = onDiagnostic {
    _begin = _call<bool>('beginRtcReceiveBuffer', {'owner': _owner});
  }
  final MethodChannel _channel;
  final void Function(String)? _onResult;
  final void Function(RingDownloadDiagnostic)? _onDiagnostic;
  final bool observeSelectedSocket;
  final bool largeBufferForLab;
  final _owner = const Uuid().v4().replaceAll('-', '');
  late final Future<bool?> _begin;
  final _seen = <String>{};
  final _portBindingCounts = <String, int>{};
  final _hostBindings = <String>{};
  final _pending = <Map<String, Object>>[];
  bool _closed = false, _busy = false;
  int _batches = 0;
  Timer? _scheduled;
  Future<void>? _closing;

  static Map<String, Object>? hostBinding(String? candidate) {
    if (candidate == null || candidate.length > 1024) return null;
    final parts = candidate.trim().split(RegExp(r'\s+'));
    if (parts.length < 8 ||
        parts.length > 32 ||
        !RegExp(r'^candidate:[a-zA-Z0-9+/]{1,32}$').hasMatch(parts[0]) ||
        parts[1] != '1' ||
        parts[2].toLowerCase() != 'udp' ||
        parts[6] != 'typ' ||
        parts[7] != 'host') {
      return null;
    }
    if (!RegExp(r'^[0-9]{1,10}$').hasMatch(parts[3]) ||
        int.parse(parts[3]) < 1 ||
        int.parse(parts[3]) > 0xffffffff ||
        !RegExp(r'^[0-9]{1,5}$').hasMatch(parts[5])) {
      return null;
    }
    return _binding(parts[4], parts[5]);
  }

  static Map<String, Object>? _binding(Object? ip, Object? rawPort) {
    if (ip is! String || ip.length > 45) return null;
    final address = InternetAddress.tryParse(ip);
    final port = switch (rawPort) {
      int value => value,
      String value when RegExp(r'^[0-9]{1,5}$').hasMatch(value) => int.tryParse(
        value,
      ),
      _ => null,
    };
    if (address == null ||
        address.isLoopback ||
        address.isLinkLocal ||
        address.isMulticast ||
        address.address == '0.0.0.0' ||
        address.address == '::' ||
        address.address.startsWith('::ffff:') ||
        ip.contains('%') ||
        port == null ||
        port < 1 ||
        port > 65535) {
      return null;
    }
    return {
      'address': address.address,
      'port': port,
      'family': address.type == InternetAddressType.IPv4 ? 4 : 6,
    };
  }

  static String _bindingKey(Map<String, Object> binding) {
    // Numeric host bindings are already validated. Compare address bytes so
    // equivalent IPv6 spellings retain only one tuning reservation.
    final address = InternetAddress.tryParse(binding['address'] as String)!;
    final numeric = address.rawAddress.join('.');
    return '${binding['family']}:$numeric:${binding['port']}';
  }

  Future<T?> _call<T>(String method, Map<String, Object> arguments) async {
    try {
      return await _channel
          .invokeMethod<T>(method, arguments)
          .timeout(const Duration(milliseconds: 250));
    } catch (_) {
      return null;
    }
  }

  @override
  void addCandidate(String? candidate) {
    if (_closed || (_batches >= 2 && !observeSelectedSocket)) return;
    final binding = hostBinding(candidate);
    if (binding == null) return;
    if (observeSelectedSocket && _hostBindings.length < 16) {
      _hostBindings.add(_bindingKey(binding));
    }
    if (_batches >= 2) return;
    final key = _bindingKey(binding);
    final portKey = '${binding['family']}:${binding['port']}';
    // At most two native batches can visit one family/port. Do not let
    // further interfaces consume reservations needed by other ports.
    if (_seen.length >= 8 ||
        _seen.contains(key) ||
        (_portBindingCounts[portKey] ?? 0) >= 2) {
      return;
    }
    _seen.add(key);
    _portBindingCounts.update(portKey, (count) => count + 1, ifAbsent: () => 1);
    _pending.add(binding);
    _schedule();
  }

  static Map<String, Object>? _selectedBinding(List<StatsReport> reports) {
    if (reports.length > 160) return null;
    final byId = {for (final report in reports) report.id: report};
    if (byId.length != reports.length) return null;
    final pairIds = reports
        .where((report) => report.type == 'transport')
        .map((report) => report.values['selectedCandidatePairId'])
        .whereType<String>()
        .toSet();
    if (pairIds.length != 1) return null;
    final pair = byId[pairIds.single];
    if (pair?.type != 'candidate-pair' ||
        pair?.values['state'] != 'succeeded') {
      return null;
    }
    final local = byId[pair!.values['localCandidateId']];
    final remote = byId[pair.values['remoteCandidateId']];
    if (local?.type != 'local-candidate' ||
        remote?.type != 'remote-candidate' ||
        local?.values['protocol'] != 'udp' ||
        remote?.values['protocol'] != 'udp' ||
        !const {
          'host',
          'srflx',
          'prflx',
        }.contains(remote?.values['candidateType'])) {
      return null;
    }
    final values = local!.values;
    return switch (values['candidateType']) {
      'host' => _binding(values['address'] ?? values['ip'], values['port']),
      'srflx' ||
      'prflx' => _binding(values['relatedAddress'], values['relatedPort']),
      _ => null,
    };
  }

  @override
  Future<void> observeSelectedBuffer(
    Future<List<StatsReport>> Function() readStats,
    String attempt,
  ) async {
    final emit = _onDiagnostic;
    if (!observeSelectedSocket || _closed || emit == null) return;
    if (await _begin != true || _closed) return;
    Map<String, Object>? binding;
    try {
      final reports = await readStats().timeout(
        const Duration(milliseconds: 150),
      );
      binding = _selectedBinding(reports);
    } catch (_) {}
    if (_closed) return;
    int? bufferBytes;
    if (binding != null && _hostBindings.contains(_bindingKey(binding))) {
      final result = await _call<Object?>('readRtcReceiveBuffer', {
        'owner': _owner,
        'bindings': [
          {'address': binding['address']!, 'port': binding['port']!},
        ],
        'expiresAt': DateTime.now().millisecondsSinceEpoch + 250,
      });
      if (_closed) return;
      final bytes = result is Map ? result['minBufferBytes'] : null;
      if (result is Map &&
          result['code'] == 'unchanged' &&
          result['matched'] == 1 &&
          bytes is int &&
          bytes > 0 &&
          bytes <= 64 * 1024 * 1024) {
        bufferBytes = bytes;
      }
    }
    try {
      emit(
        RingDownloadDiagnostic(
          stage: 'rtc',
          code: bufferBytes == null
              ? 'receive_buffer_selected_unknown'
              : 'receive_buffer_selected_read',
          attempt: attempt,
          matchedReceiveSockets: bufferBytes == null ? null : 1,
          minReceiveBufferBytes: bufferBytes,
        ),
      );
    } catch (_) {}
  }

  void _schedule() {
    _scheduled ??= Timer(Duration.zero, () {
      unawaited(_flush());
    });
  }

  Future<void> _flush() async {
    _scheduled = null;
    if (_closed || _busy || _pending.isEmpty || _batches >= 2) return;
    _busy = true;
    try {
      final available = await _begin;
      if (_closed || available != true) {
        _pending.clear();
        return;
      }
      // Native tuning accepts at most one address per family/port per call.
      // Keep a distinct interface using that port for the remaining bounded
      // batch instead of silently treating it as the first interface's socket.
      // Three or more such interfaces still do not gain a third native call.
      final ports = <String>{};
      final bindings = <Map<String, Object>>[];
      _pending.removeWhere((binding) {
        if (!ports.add('${binding['family']}:${binding['port']}')) return false;
        bindings.add({
          'address': binding['address']!,
          'port': binding['port']!,
        });
        return true;
      });
      _batches++;
      final method = largeBufferForLab
          ? 'tuneLargeRtcReceiveBuffer'
          : 'tuneRtcReceiveBuffer';
      final result = await _call<Object?>(method, {
        'owner': _owner,
        'bindings': bindings,
        'expiresAt': DateTime.now().millisecondsSinceEpoch + 250,
      });
      const codes = {
        'adjusted',
        'unchanged',
        'unavailable',
        'expired',
        'scan_limit',
        'ambiguous',
        'unmatched',
        'partial',
      };
      final observation = result is Map && codes.contains(result['code'])
          ? result
          : const <Object?, Object?>{};
      final code = observation['code'] as String? ?? 'unavailable';
      if (!_closed) {
        try {
          _onResult?.call('receive_buffer_$code');
        } catch (_) {}
        if (_closed) return;
        final matched = observation['matched'];
        final bytes = observation['minBufferBytes'];
        final matchedSockets = matched is int && matched >= 0 && matched <= 8
            ? matched
            : null;
        final minimumBytes =
            matchedSockets != null &&
                matchedSockets > 0 &&
                bytes is int &&
                bytes > 0 &&
                bytes <= 64 * 1024 * 1024
            ? bytes
            : null;
        try {
          _onDiagnostic?.call(
            RingDownloadDiagnostic(
              stage: 'rtc',
              code: 'receive_buffer_$code',
              matchedReceiveSockets: matchedSockets,
              minReceiveBufferBytes: minimumBytes,
            ),
          );
        } catch (_) {}
      }
    } finally {
      _busy = false;
      if (!_closed && _pending.isNotEmpty && _batches < 2) _schedule();
    }
  }

  @override
  Future<void> close() {
    if (_closing != null) return _closing!;
    _closed = true;
    _scheduled?.cancel();
    _scheduled = null;
    _pending.clear();
    _seen.clear();
    _portBindingCounts.clear();
    _hostBindings.clear();
    return _closing = () async {
      // begin and close use one serial platform actor. Even a late begin reply
      // cannot reopen a retired owner; a queued tune after close finds no owner.
      await _call<bool>('closeRtcReceiveBuffer', {'owner': _owner});
    }();
  }
}
