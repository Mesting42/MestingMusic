/// Account-owned local inbox removal. The server conversation and history are
/// never deleted. A newer message automatically makes a removed row visible.
class NeteaseConversationVisibility {
  NeteaseConversationVisibility({
    Map<String, int> restored = const {},
    this.persist,
  }) : _hiddenThrough = {...restored};

  final Map<String, int> _hiddenThrough;
  final Future<void> Function(Map<String, int>)? persist;

  bool hides(String peer, DateTime latest) =>
      _hiddenThrough.containsKey(peer) &&
      latest.millisecondsSinceEpoch <= _hiddenThrough[peer]!;

  Future<void> remove(Map<String, int> through) async {
    final next = {..._hiddenThrough};
    for (final entry in through.entries) {
      if (entry.key.isEmpty) continue;
      final previous = next[entry.key];
      if (previous == null || entry.value > previous) {
        next[entry.key] = entry.value;
      }
    }
    // Persist before changing the visible inbox, so a failed disk write is
    // reported to the caller rather than appearing to succeed until restart.
    await persist?.call(Map.unmodifiable(next));
    _hiddenThrough
      ..clear()
      ..addAll(next);
  }
}
