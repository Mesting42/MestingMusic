import 'dart:io';

import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Match a native check to a public IPv4 UDP candidate from this peer.
/// Addresses are kept in memory for this negotiation only.
class ReceiverFirstIce {
  static const holdLimit = Duration(seconds: 3);
  static const checkWindow = Duration(milliseconds: 650);

  static (String, int)? publicEndpoint(String? candidate) {
    if (candidate == null) return null;
    final fields = candidate.trim().split(RegExp(r'\s+'));
    if (fields.length < 8 ||
        fields[1] != '1' ||
        fields[2].toLowerCase() != 'udp' ||
        fields[6] != 'typ' ||
        fields[7] != 'srflx') {
      return null;
    }
    final address = _ipv4(fields[4]);
    final port = int.tryParse(fields[5]);
    if (address == null || port == null || port < 1 || port > 65535) {
      return null;
    }
    final bytes = address.rawAddress;
    final first = bytes[0], second = bytes[1];
    if (first == 0 ||
        first == 10 ||
        first == 127 ||
        first >= 224 ||
        first == 100 && second >= 64 && second <= 127 ||
        first == 169 && second == 254 ||
        first == 172 && second >= 16 && second <= 31 ||
        first == 192 && second == 168 ||
        first == 198 && (second == 18 || second == 19)) {
      return null;
    }
    return (address.address, port);
  }

  static InternetAddress? _ipv4(Object? value) {
    final address = value is String ? InternetAddress.tryParse(value) : null;
    return address?.type == InternetAddressType.IPv4 ? address : null;
  }

  static bool sentPublicCheck(
    List<StatsReport> reports,
    Set<(String, int)> endpoints,
  ) {
    if (reports.length > 160 || endpoints.isEmpty) return false;
    final byId = {for (final report in reports) report.id: report};
    for (final pair in reports) {
      if (pair.type != 'candidate-pair') continue;
      final sentValue = pair.values['requestsSent'];
      final sent = sentValue is num ? sentValue : int.tryParse('$sentValue');
      if (sent == null || !sent.isFinite || sent < 1) continue;
      final remote = byId[pair.values['remoteCandidateId']];
      final local = byId[pair.values['localCandidateId']];
      if (remote?.type != 'remote-candidate' ||
          local?.type != 'local-candidate') {
        continue;
      }
      final values = remote!.values;
      final localValues = local!.values;
      final localAddress = _ipv4(localValues['address'] ?? localValues['ip']);
      final address = _ipv4(values['address'] ?? values['ip']);
      final port = int.tryParse('${values['port']}');
      if (values['protocol'] == 'udp' &&
          values['candidateType'] == 'srflx' &&
          localValues['protocol'] == 'udp' &&
          localValues['candidateType'] != 'relay' &&
          localAddress != null &&
          !localAddress.isLoopback &&
          !localAddress.isLinkLocal &&
          localAddress.rawAddress.first != 0 &&
          address != null &&
          port != null &&
          endpoints.contains((address.address, port))) {
        return true;
      }
    }
    return false;
  }
}
