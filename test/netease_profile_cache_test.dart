import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/features/music_platform/netease/netease_profile_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'restores an account snapshot and revalidates without clearing it',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      var now = DateTime.utc(2026, 11, 25, 12);
      final writer = NeteaseProfileCache(prefs, now: () => now);
      writer.store('netease:1', NeteaseProfileField.level, 8);
      writer.store('netease:2', NeteaseProfileField.level, 4);
      final cache = NeteaseProfileCache(prefs, now: () => now);
      Completer<int> network = Completer<int>();
      var requests = 0;
      final level = FutureProvider.autoDispose(
        (ref) => cache.load<int>(
          ref,
          'netease:1',
          NeteaseProfileField.level,
          decode: (value) => value as int,
          encode: (value) => value,
          fetch: () {
            requests++;
            return network.future;
          },
        ),
        retry: (_, _) => null,
      );
      final container = ProviderContainer();
      addTearDown(container.dispose);
      container.listen(level, (_, _) {});

      expect(await container.read(level.future), 8);
      expect(requests, 0);
      now = now.add(neteaseProfileCacheLifetime);
      container.invalidate(level);
      expect(await container.read(level.future), 8);
      expect(requests, 1);
      network.completeError(StateError('offline'));
      await container.pump();
      expect(container.read(level).value, 8);

      network = Completer<int>();
      container.invalidate(level);
      expect(await container.read(level.future), 8);
      network.complete(9);
      await container.pump();
      expect(await container.read(level.future), 9);
      expect(cache.read('netease:2', NeteaseProfileField.level)?.value, 4);
    },
  );
}
