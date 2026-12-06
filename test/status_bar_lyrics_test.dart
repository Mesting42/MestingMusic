import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/core/platform/lyric_presentation.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/lyrics/lyrics_providers.dart';
import 'package:mesting_music/features/lyrics/status_bar_lyrics.dart';
import 'package:mesting_music/features/lyrics/status_text_lyrics.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_tracks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final (source, id, saved, locator) in [
    (
      TrackSource.netease,
      'netease_41',
      'mesting-lyrics://netease/41',
      'mesting-lyrics://netease/41',
    ),
    (
      TrackSource.kugou,
      'kugou_AABBCCDDEE',
      '',
      'mesting-lyrics://kugou/AABBCCDDEE',
    ),
    (TrackSource.qishui, 'qishui_43', '', 'mesting-lyrics://qishui/43'),
  ]) {
    test('plain Android status lyric resolves and follows $source', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'external_lyric_presentation_v1': 'statusText',
      });
      final states = StreamController<PlaybackState>(sync: true);
      final positions = StreamController<Duration>(sync: true);
      final person = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          currentTrackProvider.overrideWithValue(
            Track(
              id: id,
              source: source,
              title: '测试歌曲',
              artist: '测试歌手',
              album: '',
              duration: const Duration(minutes: 4),
              audioAsset: '',
              coverAsset: '',
              lyricsAsset: saved,
            ),
          ),
          playbackStateProvider.overrideWith((_) => states.stream),
          positionProvider.overrideWith((_) => positions.stream),
          lyricsProvider.overrideWith((_, path) async {
            expect(path, startsWith(locator));
            return const LyricsDocument(
              isSynced: true,
              lines: [
                LyricsLine(time: Duration.zero, text: '第一句'),
                LyricsLine(time: Duration(seconds: 4), text: '第二句'),
              ],
            );
          }),
        ],
      );
      addTearDown(states.close);
      addTearDown(positions.close);
      addTearDown(person.dispose);
      final observed = <String?>[];
      person.listen(
        statusTextLyricProvider,
        (_, value) => observed.add(value?.line),
      );
      states.add(
        PlaybackState(
          playing: true,
          processingState: AudioProcessingState.ready,
        ),
      );
      await person.pump();
      await person.read(currentTimedLyricsProvider.future);
      await person.pump();
      positions.add(const Duration(seconds: 5));
      await person.pump();
      states.add(
        PlaybackState(
          playing: false,
          processingState: AudioProcessingState.ready,
        ),
      );
      await person.pump();
      expect(observed, ['第一句', '第二句', null]);
      expect(person.read(statusBarLyricProvider), isNull);
    });
  }

  test(
    'bridge carries both island areas and the full notification line',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      const channel = MethodChannel('com.mesting.music/status_bar_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final messages = <MethodCall>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        messages.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      const bridge = StatusBarLyricsBridge();
      await bridge.publish((
        mediaId: 'fixture',
        title: '测试歌曲',
        line: '第一段词第二段词后续歌词',
        frame: (compact: '第一段歌词啊', left: '第一段词', right: '第二段词'),
      ));
      await bridge.publish((
        mediaId: 'fixture',
        title: '测试歌曲',
        line: '短句',
        frame: (compact: '短句', left: '', right: '短句'),
      ));
      await bridge.publish(null);
      expect(messages.map((message) => message.method), [
        'publish',
        'publish',
        'publish',
      ]);
      expect(messages.first.arguments, containsPair('line', '第一段词第二段词后续歌词'));
      expect(messages.first.arguments, containsPair('paddedSegment', '第一段歌词啊'));
      expect(messages[1].arguments, containsPair('segment', '短句'));
      expect(
        messages[1].arguments,
        containsPair('paddedSegment', '短句\u3000\u3000\u3000\u3000'),
      );
      expect(messages.first.arguments, containsPair('islandLeft', '第一段词'));
      expect(messages.first.arguments, containsPair('islandRight', '第二段词'));
      expect(messages.last.arguments, containsPair('line', null));
    },
  );

  test(
    'the opted-in publisher emits line changes and clears on pause and disable',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      final positions = StreamController<Duration>(sync: true);
      final states = StreamController<PlaybackState>(sync: true);
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(
            await SharedPreferences.getInstance(),
          ),
          currentTrackProvider.overrideWithValue(testTracks.first),
          playbackStateProvider.overrideWith((ref) => states.stream),
          positionProvider.overrideWith((ref) => positions.stream),
          currentTimedLyricsProvider.overrideWith(
            (ref) async => const LyricsDocument(
              isSynced: true,
              lines: [
                LyricsLine(
                  time: Duration.zero,
                  text: '穿过大雨走向远方',
                  words: [
                    (text: '穿过大雨走向', at: Duration.zero),
                    (text: '远方', at: Duration(milliseconds: 1400)),
                  ],
                ),
                LyricsLine(time: Duration(seconds: 2), text: '第二句'),
              ],
            ),
          ),
        ],
      );
      addTearDown(positions.close);
      addTearDown(states.close);
      addTearDown(container.dispose);

      final updates = <(String, String)?>[];
      container.listen(
        statusBarLyricProvider,
        (_, lyric) => updates.add(
          lyric == null ? null : (lyric.line, lyric.frame.compact),
        ),
      );
      expect(
        await container.read(statusBarLyricsEnabledProvider.future),
        isFalse,
      );
      expect(container.read(statusBarLyricProvider), isNull);

      final settings = container.read(statusBarLyricsEnabledProvider.notifier);
      await settings.setEnabled(true);
      await container.pump();
      states.add(
        PlaybackState(
          playing: true,
          processingState: AudioProcessingState.ready,
        ),
      );
      await container.pump();
      await container.read(currentTimedLyricsProvider.future);
      await container.pump();
      for (var ms = 100; ms < 2000; ms += 100) {
        positions.add(Duration(milliseconds: ms));
        await container.pump();
      }
      expect(updates, [('穿过大雨走向远方', '穿过大雨走向'), ('穿过大雨走向远方', '远方')]);
      positions.add(const Duration(seconds: 2));
      await container.pump();
      states.add(
        PlaybackState(
          playing: false,
          processingState: AudioProcessingState.ready,
        ),
      );
      await container.pump();
      expect(updates.skip(2), [('第二句', '第二句'), null]);

      states.add(
        PlaybackState(
          playing: true,
          processingState: AudioProcessingState.ready,
        ),
      );
      await container.pump();
      await settings.setEnabled(false);
      await container.pump();
      expect(updates.skip(4), [('第二句', '第二句'), null]);
      expect(
        (await SharedPreferences.getInstance()).getString(
          'external_lyric_presentation_v1',
        ),
        'off',
      );
      final mode = container.read(lyricPresentationProvider.notifier);
      await mode.select(LyricPresentation.statusText);
      expect(container.read(statusTextLyricProvider)?.line, '第二句');
      expect(container.read(statusBarLyricProvider), isNull);
      await mode.select(LyricPresentation.desktop);
      expect(container.read(statusTextLyricProvider), isNull);
    },
  );

  test(
    'the old island preference migrates and a new choice replaces it',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        'status_bar_lyrics_enabled_v1': true,
      });
      final preferences = await SharedPreferences.getInstance();
      final calls = <String>[];
      const channel = MethodChannel('com.mesting.music/status_bar_lyrics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'selectPresentation') {
          calls.add(call.arguments as String);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      );
      addTearDown(container.dispose);
      final mode = container.read(lyricPresentationProvider.notifier);
      expect(
        container.read(lyricPresentationProvider),
        LyricPresentation.island,
      );
      await mode.select(LyricPresentation.statusText);
      expect(
        await container.read(statusBarLyricsEnabledProvider.future),
        isFalse,
      );
      expect(container.read(statusBarLyricProvider), isNull);
      await mode.select(LyricPresentation.desktop);
      expect(container.read(statusTextLyricProvider), isNull);
      await mode.select(LyricPresentation.off);
      expect(calls, ['statusText', 'desktop', 'off']);
      expect(preferences.getString('external_lyric_presentation_v1'), 'off');
    },
  );
}
