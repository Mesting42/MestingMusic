import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/shared/widgets/beta_root_tab_viewport.dart';
import 'package:mesting_music/shared/widgets/beta_tab_navigation.dart';
import 'package:mesting_music/shared/models/song_list_sources.dart';
import 'package:mesting_music/shared/models/track.dart';

void main() {
  testWidgets(
    'optional work waits for the last real transition through reversal',
    (tester) async {
      final navigation = BetaTabNavigation();
      final selected = ValueNotifier(0);
      final prepared = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: ValueListenableBuilder<int>(
            valueListenable: selected,
            builder: (_, index, _) => BetaRootTabViewport(
              index: index,
              onMotionChanged: navigation.reportPresentationMotion,
              children: const [
                Text('zero'),
                Text('one'),
                Text('two'),
                Text('three'),
              ],
            ),
          ),
        ),
      );
      for (final index in [1, 3, 0, 2]) {
        selected.value = index;
        await tester.pump();
        navigation.deferUntilPresentationSettles(() => prepared.add(index));
        await tester.pump(const Duration(milliseconds: 140));
        expect(prepared, isEmpty);
      }
      await tester.pumpAndSettle();
      expect(prepared, [2]);
      expect(find.text('two').hitTestable(), findsOneWidget);
      // Leaving the shell/account cancels the old destination's optional work.
      navigation.reportPresentationMotion(true);
      navigation.deferUntilPresentationSettles(() => prepared.add(99));
      navigation.cancel();
      navigation.reportPresentationMotion(false);
      expect(prepared, [2]);
      await tester.pumpWidget(const SizedBox.shrink());
      selected.dispose();
      navigation.dispose();
    },
  );

  test(
    'replacing a section invalidates bookmarked cover and locate membership',
    () {
      Track track(String id, String cover) => Track(
        id: id,
        title: id,
        artist: '',
        album: '',
        duration: Duration.zero,
        audioAsset: '',
        coverAsset: cover,
        lyricsAsset: '',
      );
      final sources = SongListSources();
      final first = [track('one', 'old'), track('two', 'two')];
      expect(sources.register('section', first), isTrue);
      expect(sources.find('one')?.coverAsset, 'old');
      expect(sources.register('section', first), isFalse);
      expect(sources.register('section', [track('one', 'new')]), isTrue);
      expect(sources.find('one')?.coverAsset, 'new');
      expect(sources.find('two'), isNull);
      expect(sources.tracks.map((t) => t.id), ['one']);
      sources.clear();
      expect(sources.find('one'), isNull);
      expect(sources.tracks, isEmpty);
    },
  );
}
