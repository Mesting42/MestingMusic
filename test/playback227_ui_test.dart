import 'package:audio_service/audio_service.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_providers.dart';
import 'package:mesting_music/core/persistence/app_preferences.dart';
import 'package:mesting_music/features/experience/presentation/music_discovery_sections.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/music_platform/platform_backend_providers.dart';
import 'package:mesting_music/features/music_platform/platform_recommendation_providers.dart';
import 'package:mesting_music/features/music_platform/platform_catalog_providers.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/music_platform/presentation/platform_recommendations_page.dart';
import 'package:mesting_music/features/queue/presentation/beta_playback_queue.dart';
import 'package:mesting_music/shared/models/song_list_memory.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'package:mesting_music/shared/widgets/song_list_tools.dart';
import 'support/ui_fix_capture.dart';

Track _song(String id) => Track(
  id: id,
  title: '歌曲 $id',
  artist: '演唱者',
  album: '专辑',
  duration: const Duration(minutes: 4),
  audioAsset: 'assets/$id.mp3',
  coverAsset: '',
  lyricsAsset: '',
);

/// Rendering-only boundary: these checks neither initialize a decoder nor do IO.
class _UiHandler extends Fake implements MestingAudioHandler {
  _UiHandler([this.items = const []]);
  final List<Track> items;
  final delegate = BaseAudioHandler();
  @override
  get mediaItem => delegate.mediaItem;
  @override
  get playbackState => delegate.playbackState;
  @override
  get queue => delegate.queue;
  @override
  List<MediaItem> get upcomingQueue =>
      items.skip(1).map((t) => t.toMediaItem()).toList();
  @override
  Stream<List<MediaItem>> get upcomingQueueStream =>
      Stream.value(upcomingQueue);
  @override
  PlaybackOrder get playbackOrder => const PlaybackOrder();
  @override
  Stream<PlaybackOrder> get playbackOrderStream => Stream.value(playbackOrder);
  @override
  bool get randomUpcoming => false;
  @override
  Stream<bool> get randomUpcomingStream => Stream.value(false);
  @override
  bool isAutomaticallyQueued(String id) => false;
  @override
  List<MediaItem> get manuallyQueuedItems => upcomingQueue;
  @override
  Track? trackForId(String id) => items.where((t) => t.id == id).firstOrNull;
}

void main() {
  setUpAll(() async {
    LiquidGlassWidgets.initialize();
    await initializeUiFixCapture();
  });
  for (final netease in [true, false]) {
    testWidgets('recommendation insets match New Songs netease=$netease', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final tracks = [for (var i = 0; i < 6; i++) _song('$i')];
      final handler = _UiHandler();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            favoriteTrackIdsProvider.overrideWithValue({}),
            audioHandlerProvider.overrideWithValue(handler),
            platformAccountProvider.overrideWithBuild((_, _) => null),
            usesNeteaseProvider.overrideWithValue(netease),
            platformFmProvider.overrideWith((_) async => tracks),
            platformDiscoveryProvider.overrideWith((_) async => tracks),
            platformNewSongsProvider.overrideWith((_) async => tracks),
            favoriteTracksProvider.overrideWith((_) => Stream.value([])),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: RepaintBoundary(
                key: uiFixCaptureKey,
                child: Column(
                  children: [
                    MusicDiscoverySongGroups(),
                    PlatformRecommendedSection(title: '新歌速递', newSongs: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final titles = find.text('歌曲 0');
      expect(titles, findsNWidgets(2));
      expect(
        tester.getTopLeft(titles.at(0)).dx,
        closeTo(tester.getTopLeft(titles.at(1)).dx, .01),
      );
      expect(
        tester.getSize(titles.at(0)).width,
        closeTo(tester.getSize(titles.at(1)).width, .01),
      );
      expect(tester.takeException(), isNull);
      await captureUiFix(tester, netease ? 'netease-insets' : 'kugou-insets');
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets(
    'queue suppresses legacy bookmark while ordinary lists retain it',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final memory = SongListMemory(prefs);
      addTearDown(memory.dispose);
      memory.remember('fixture', 'playback-queue', _song('1'));
      final handler = _UiHandler([_song('0'), _song('1'), _song('2')]);

      Widget host(Widget child) => ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          favoriteTrackIdsProvider.overrideWithValue({}),
          audioHandlerProvider.overrideWithValue(handler),
          platformAccountProvider.overrideWithBuild((_, _) => null),
          favoriteTracksProvider.overrideWith((_) => Stream.value([])),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: SongListOwnerScope(
              owner: 'fixture',
              memory: memory,
              child: RepaintBoundary(key: uiFixCaptureKey, child: child),
            ),
          ),
        ),
      );
      await tester.pumpWidget(host(const BetaPlaybackQueue()));
      await tester.pumpAndSettle();
      expect(find.text('上次播放到这首'), findsNothing);
      await captureUiFix(tester, 'queue-without-bookmark');
      await tester.pumpWidget(
        host(
          SongListTools(
            listId: 'playback-queue',
            child: ListView(children: [Text('普通列表')]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('上次播放到这首'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
