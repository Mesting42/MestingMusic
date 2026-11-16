import 'dart:collection';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/shared/models/song_list_memory.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/song_list_tools.dart';

/// Counts real list traversal by the production floating bookmark, rather
/// than timing a duplicate of the collection implementation in this test.
class _ObservedTracks extends ListBase<Track> {
  _ObservedTracks(this.values);
  final List<Track> values;
  int reads = 0;
  @override
  int get length => values.length;
  @override
  set length(int value) => throw UnsupportedError('immutable fixture');
  @override
  Track operator [](int index) {
    reads++;
    return values[index];
  }

  @override
  void operator []=(int index, Track value) =>
      throw UnsupportedError('immutable fixture');
}

void main() {
  setUpAll(LiquidGlassWidgets.initialize);
  testWidgets(
    'scrolling a bookmarked large library keeps collection work bounded',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final memory = SongListMemory(await SharedPreferences.getInstance());
      final scroll = ScrollController();
      final tracks = _ObservedTracks(
        List.generate(
          10000,
          (i) => Track(
            id: 'local-$i',
            title: '歌曲 $i',
            artist: '合成艺人',
            album: '',
            duration: Duration.zero,
            audioAsset: '',
            coverAsset: '',
            lyricsAsset: '',
          ),
        ),
      );
      memory.remember('fixture', 'large', tracks.last);
      await memory.flush();
      addTearDown(memory.dispose);
      addTearDown(scroll.dispose);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          child: MaterialApp(
            home: Scaffold(
              body: SongListOwnerScope(
                owner: 'fixture',
                memory: memory,
                child: SongListTools(
                  listId: 'large',
                  child: ListView.builder(
                    controller: scroll,
                    itemExtent: 72,
                    itemCount: tracks.length,
                    itemBuilder: (_, i) => SongListEntry(
                      track: tracks[i],
                      tracks: tracks,
                      child: Text('歌曲 $i'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      tracks.reads = 0;
      for (var frame = 0; frame < 40; frame++) {
        scroll.jumpTo((frame + 1) * 24.0);
        await tester.pump(const Duration(microseconds: 8333));
      }
      await tester.pump();
      debugPrint(
        'PERF242_SCROLL ${jsonEncode({'songs': tracks.length, 'frames': 40, 'trackReads': tracks.reads, 'offset': scroll.offset})}',
      );
      if (const bool.fromEnvironment('PERF242_ASSERT_OPTIMIZED')) {
        expect(
          tracks.reads,
          lessThan(1000),
          reason: 'Pixel updates must not scan 10,000 songs per frame.',
        );
      }
      expect(find.byKey(const ValueKey('song-list-top')), findsOneWidget);
      // The same controls must disappear on return, and the bookmark still works.
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(find.byKey(const ValueKey('song-list-top')), findsNothing);
      expect(find.text('歌曲 9999'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
