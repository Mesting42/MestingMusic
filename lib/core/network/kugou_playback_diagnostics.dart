import 'dart:io';

import 'package:flutter/foundation.dart';

/// Local diagnostic builds record timings, flags and anonymous track tags.
const kugouPlaybackDiagnosticsEnabled = bool.fromEnvironment(
  'TOGETHER_SYNC_DIAGNOSTICS',
);

Future<void> _fileWrites = Future.value();

void traceKugouPlayback(String trace) {
  if (!kugouPlaybackDiagnosticsEnabled) return;
  final line = '[KugouRoomQA] $trace';
  debugPrintSynchronously(line);
  if (kIsWeb || !Platform.isWindows) return;
  final path = Platform.environment['MESTING_KUGOU_TRACE_FILE'];
  if (path == null || path.isEmpty) return;
  final entry = '${DateTime.now().toIso8601String()} $line\n';
  // Serialize file appends so one high-frequency callback cannot drop another.
  _fileWrites = _fileWrites
      .then((_) => File(path).writeAsString(entry, mode: FileMode.append))
      .then<void>((_) {}, onError: (Object _, StackTrace _) {});
}
