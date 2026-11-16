import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Bound inactive provider retention by count, per container/account lifetime.
/// A timer per page keeps clocks alive and can accumulate idle callbacks;
/// an LRU gives returning pages their existing result with no periodic work.
final _idleBrowseResults = Expando<Map<Ref, void Function()>>();

void retainBrowseResult(Ref ref) {
  final idle = _idleBrowseResults[ref.container] ??= {};
  final link = ref.keepAlive();
  ref.onCancel(() {
    if (!ref.mounted) return;
    idle.remove(ref);
    idle[ref] = link.close;
    while (idle.length > 16) {
      final oldest = idle.keys.first;
      final close = idle.remove(oldest)!;
      close();
    }
  });
  ref.onResume(() => idle.remove(ref));
  ref.onDispose(() => idle.remove(ref));
}
