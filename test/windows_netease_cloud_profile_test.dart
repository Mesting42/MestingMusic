import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/music_platform/netease/netease_cloud_file_picker.dart';
import 'package:mesting_music/features/music_platform/netease/netease_profile_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a Windows upload hashes a private copy and preserves the original',
    () async {
      final dir = await Directory.systemTemp.createTemp('mesting-cloud-test-');
      addTearDown(() => dir.delete(recursive: true));
      final input = File('${dir.path}/测试音乐.mp3');
      await input.writeAsString('abc');

      final picked = await prepareNeteaseCloudFile(input.path);
      addTearDown(() => discardNeteaseCloudFile(picked));
      expect(picked['path'], isNot(input.path));
      expect(picked['name'], '测试音乐.mp3');
      expect(picked['length'], 3);
      expect(picked['md5'], '900150983cd24fb0d6963f7d28e17f72');
      await input.writeAsString('new');
      final copy = File(picked['path'] as String);
      expect(await copy.readAsString(), 'abc');

      await discardNeteaseCloudFile(picked);
      expect(await copy.exists(), isFalse);
      expect(await input.readAsString(), 'new');
    },
  );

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
