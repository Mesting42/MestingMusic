import 'package:flutter/foundation.dart';

/// Local release candidates can trace entitlement and decoder boundaries.
/// Public builds compile the trace sites out. Values exclude URLs and credentials.
const kugouPlaybackDiagnosticsEnabled = bool.fromEnvironment(
  'TOGETHER_SYNC_DIAGNOSTICS',
);

void traceKugouPlayback(String trace) {
  if (kugouPlaybackDiagnosticsEnabled) {
    debugPrintSynchronously('[KugouRoomQA] $trace');
  }
}
