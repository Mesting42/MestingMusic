import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/cache/playback_disk_storage.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'repeated authorized streams keep a per-account cache identity',
    () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp('mesting-cache190-');
      addTearDown(() => root.delete(recursive: true));
      final storage = PlaybackDiskStorage(
        await SharedPreferences.getInstance(),
        temporary: () async => root,
      );
      const owner = 'netease:fixture';
      const initial = Track(
        id: 'netease_1',
        title: '测试歌曲',
        artist: '测试艺人',
        album: '',
        duration: Duration(minutes: 2),
        coverAsset: '',
        lyricsAsset: '',
        source: TrackSource.netease,
        audioAsset: 'https://example.com/fixture.mp3?signature=one',
        playbackQuality: 'netease_jyeffect',
      );
      final uri = Uri.parse(initial.audioAsset);
      await storage.saveAutoCache(true);
      await storage.saveThreshold(2);
      expect(await storage.stableFile(owner, initial, uri), isNull);
      storage.notePlay(owner, initial);
      final file = (await storage.stableFile(owner, initial, uri))!;
      final renew = uri.replace(queryParameters: {'signature': 'two'});
      expect(
        (await storage.stableFile(owner, initial, renew))?.path,
        file.path,
      );
      expect(await storage.stableFile('netease:other', initial, renew), isNull);
      expect(
        (await storage.stableFile(
          owner,
          initial.copyWith(playbackQuality: 'netease_sky'),
          renew,
        ))?.path,
        isNot(file.path),
      );
      expect(
        await storage.stableFile(
          owner,
          initial.copyWith(isPreview: true),
          renew,
        ),
        isNull,
      );

      await file.parent.create(recursive: true);
      await file.writeAsBytes([1, 2, 3]);
      final old = File('${file.parent.path}/${'a' * 64}.mp3');
      await old.writeAsBytes([4, 5]);
      final partial = File('${old.path}.part');
      await partial.writeAsBytes([6]);
      expect(
        await storage.trim(
          clear: true,
          protectedPaths: () async => {file.path},
        ),
        2,
      );
      expect(await file.exists(), isTrue);
      expect(await partial.exists(), isTrue);
      expect(await old.exists(), isFalse);
    },
  );
}
