import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Optional local-only capability. No service, signal or public SDK contract.
abstract interface class AppUpgradeReceiveBufferOwner {
  void addCandidate(String? candidate);
  Future<void> close();
}

/// Private lab measurement triggered after a source verifies its first piece.
abstract interface class AppUpgradeReceiveBufferObserver {
  Future<void> observeSelectedBuffer(
    Future<List<StatsReport>> Function() readStats,
    String attempt,
  );
}

typedef AppUpgradeReceiveBufferFactory =
    AppUpgradeReceiveBufferOwner Function();
