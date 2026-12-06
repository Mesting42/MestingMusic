import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart' as easy;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:audio_service/audio_service.dart';
import 'package:mesting_music/core/audio/music_rhythm.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mesting_music/features/experience/presentation/fullscreen_lyrics_stage.dart';
import 'package:mesting_music/features/experience/presentation/player_more_menu.dart';
import 'package:mesting_music/features/lyrics/domain/lyrics_document.dart';
import 'package:mesting_music/features/lyrics/lyric_timing.dart';
import 'package:mesting_music/features/themes/glass_interaction.dart';
import 'package:mesting_music/features/themes/glass_rendering_mode.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/collection_play_all_button.dart';
import 'package:mesting_music/shared/widgets/collection_track_search.dart';

import 'support/test_tracks.dart';

void main() {
  setUpAll(LiquidGlassWidgets.initialize);

  testWidgets(
    'adaptive player menu keeps full glass through the opening spring',
    (tester) async {
      final activity = GlassInteraction();
      addTearDown(activity.dispose);
      await tester.pumpWidget(
        LiquidGlassWidgets.wrap(
          adaptiveQuality: false,
          child: GlassRenderingModeScope(
            mode: GlassRenderingMode.adaptive,
            child: GlassRendererScope(
              performance: false,
              interaction: activity,
              child: GlassInteractionScope(
                controller: activity,
                child: MaterialApp(
                  home: Scaffold(
                    body: Align(
                      alignment: Alignment.topRight,
                      child: PlayerMoreMenu(
                        trigger: const Text('更多'),
                        groups: const [
                          [
                            PlayerMenuAction(
                              'share',
                              '分享歌曲',
                              CupertinoIcons.share,
                            ),
                          ],
                        ],
                        onSelected: (_) {},
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('更多'));
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final finder = find.byType(easy.LiquidGlassMorph);
      final opening = tester.widget<easy.LiquidGlassMorph>(finder);
      expect(opening.style.liteGlass, isFalse);
      expect(opening.style.blur, greaterThan(0));
      expect(opening.useEngineBlur, isTrue);
      expect(activity.value, isFalse);
      await tester.pumpAndSettle();
      final settled = tester.widget<easy.LiquidGlassMorph>(finder);
      expect(settled.style.blur, opening.style.blur);
      expect(settled.style.color, opening.style.color);
      await tester.tapAt(const Offset(5, 400));
      await tester.pumpAndSettle();
      expect(finder, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('fullscreen reading stage follows the active timed lyric', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final sampler = MusicRhythmSampler((_) async => const {});
    addTearDown(sampler.dispose);
    final changes = StreamController<Duration>();
    addTearDown(changes.close);
    var exited = false;
    const lyrics = LyricsDocument(
      isSynced: true,
      lines: [
        LyricsLine(time: Duration.zero, text: 'First line'),
        LyricsLine(time: Duration(seconds: 2), text: 'Second line'),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          currentTrackProvider.overrideWithValue(testTracks.first),
          playbackStateProvider.overrideWith(
            (_) => Stream.value(PlaybackState()),
          ),
          musicRhythmSamplerProvider.overrideWithValue(sampler),
          currentTimedLyricsProvider.overrideWith((_) async => lyrics),
          positionProvider.overrideWith((_) => changes.stream),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: FullscreenLyricsStage(onExit: () => exited = true),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('First line'), findsOneWidget);
    changes.add(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Second line'), findsOneWidget);
    await tester.tap(find.byTooltip('退出全屏歌词'));
    expect(exited, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('collection search includes tracks beyond the loaded window', (
    tester,
  ) async {
    String? selected;
    final completeTracks = Completer<List<Track>>();
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CollectionTrackSearch(
              tracks: [testTracks.first],
              loadAll: () => completeTracks.future,
              onSelected: (track) => selected = track.id,
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.enterText(field, 'Track Three');
    await tester.pump();
    expect(find.byType(CupertinoActivityIndicator), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    completeTracks.complete(testTracks);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('inline-collection-search-results')),
      findsOneWidget,
    );
    expect(find.text('Test Track One'), findsNothing);
    await tester.tap(find.text('Test Track Three'));
    await tester.pumpAndSettle();
    expect(selected, testTracks[2].id);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets(
    'collection transport distinguishes ordered and shuffled playback',
    (tester) async {
      final actions = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlaylistSongToolbar(
              total: 12,
              onPlay: () => actions.add('ordered'),
              onShuffle: () => actions.add('shuffle'),
            ),
          ),
        ),
      );
      expect(find.text('12 首歌曲'), findsOneWidget);
      await tester.tap(find.byTooltip('随机播放'));
      await tester.tap(find.text('播放全部'));
      expect(actions, ['shuffle', 'ordered']);
    },
  );
}
