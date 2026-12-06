import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/library/data/favorite_mutations.dart';
import 'package:mesting_music/features/library/library_providers.dart';
import 'package:mesting_music/features/music_platform/domain/platform_session.dart';
import 'package:mesting_music/features/music_platform/listening_sync/kugou_history_recording.dart';
import 'package:mesting_music/features/music_platform/listening_sync/listening_sync_models.dart';
import 'package:mesting_music/features/music_platform/music_platform_providers.dart';
import 'package:mesting_music/features/queue/kugou_song_history.dart';
import 'package:mesting_music/features/queue/presentation/kugou_queue_history_view.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'support/release_143_qa.dart' show initialize143QA, theme143;

const _fact = OfficialHistoryFact(
  '815472053',
  3,
  1794840000,
  title: '大眠 (鼓点节奏版)',
  artist: 'DJ九局',
);
const _hash = 'D97DC27376D8FEDCAAF0C48A9A6C45C0';

class _Account extends PlatformAccountController {
  @override
  Future<PlatformSession?> build() async =>
      const PlatformSession(userId: '1', token: 'synthetic-only');
  void switchOwner() => state = const AsyncData(
    PlatformSession(userId: '2', token: 'synthetic-other'),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initialize143QA);

  Future<ProviderContainer> mount(
    WidgetTester tester, {
    required KugouHistoryRecordingRepository repository,
    required Future<bool> Function(Track) onSong,
    FavoriteMutations? favorites,
    bool dark = false,
  }) async {
    final container = ProviderContainer(
      overrides: [
        platformAccountProvider.overrideWith(_Account.new),
        kugouQueueSongHistoryProvider.overrideWith((ref) async {
          ref.watch(platformAccountProvider);
          return [_fact];
        }),
        kugouHistoryRecordingProvider.overrideWithValue(repository),
        confirmedFavoriteTrackIdsProvider.overrideWithValue({}),
        favoriteMutationsProvider.overrideWith(
          (ref) =>
              favorites ??
              FavoriteMutations(write: (_, _) async {}, confirmed: () => {}),
        ),
      ],
    );
    await container.read(platformAccountProvider.future);
    tester.view.physicalSize = const Size(320, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: theme143(dark),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.5)),
            child: RepaintBoundary(
              key: const ValueKey('history-actions-render'),
              child: child!,
            ),
          ),
          home: Scaffold(
            body: KugouQueueHistoryView(
              playlists: false,
              localQueueActions: false,
              onSong: (track, {playAll, collection}) => onSong(track),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    });
    return container;
  }

  testWidgets(
    'a hashless row coalesces clicks and plays only after exact resolution',
    (tester) async {
      final pending = Completer<Map<String, dynamic>>();
      var calls = 0;
      final played = <Track>[];
      await mount(
        tester,
        repository: KugouHistoryRecordingRepository((path, _) async {
          if (path == '/krm/audio') return {};
          calls++;
          return pending.future;
        }),
        onSong: (track) async {
          played.add(track);
          return true;
        },
      );
      expect(find.byTooltip('收藏歌曲'), findsOneWidget);
      expect(find.byTooltip('歌曲操作'), findsOneWidget);
      await tester.tap(find.text(_fact.title));
      await tester.pump();
      await tester.tap(find.text(_fact.title));
      expect(calls, 1);
      expect(played, isEmpty);
      pending.complete({
        'data': {
          'lists': [
            {
              'MixSongID': '815472053',
              'FileHash': _hash,
              'SongName': _fact.title,
              'SingerName': _fact.artist,
            },
          ],
        },
      });
      await tester.pump();
      expect(played.single.platformSongId, '815472053');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('switching accounts drops an in-flight history selection', (
    tester,
  ) async {
    final pending = Completer<Map<String, dynamic>>();
    var played = 0;
    final container = await mount(
      tester,
      repository: KugouHistoryRecordingRepository((path, _) async {
        if (path == '/krm/audio') return {};
        return pending.future;
      }),
      onSong: (_) async {
        played++;
        return true;
      },
    );
    await tester.tap(find.text(_fact.title));
    await tester.pump();
    (container.read(platformAccountProvider.notifier) as _Account)
        .switchOwner();
    await tester.pump();
    pending.complete({
      'data': {
        'lists': [
          {
            'MixSongID': '815472053',
            'FileHash': _hash,
            'SongName': _fact.title,
          },
        ],
      },
    });
    await tester.pump();
    expect(played, 0);
    expect(tester.takeException(), isNull);
  });

  for (final dark in [false, true]) {
    testWidgets(
      'history favorite resolves without starting playback dark=$dark',
      (tester) async {
        final writes = <String>[];
        var played = 0;
        await mount(
          tester,
          dark: dark,
          favorites: FavoriteMutations(
            write: (track, next) async =>
                writes.add('${track.platformSongId}:$next'),
            confirmed: () => {},
            quietWindow: Duration.zero,
            minimumWriteInterval: Duration.zero,
          ),
          repository: KugouHistoryRecordingRepository((path, _) async {
            if (path == '/krm/audio') return {};
            return {
              'data': {
                'lists': [
                  {
                    'MixSongID': '815472053',
                    'FileHash': _hash,
                    'SongName': _fact.title,
                    'SingerName': _fact.artist,
                  },
                ],
              },
            };
          }),
          onSong: (_) async {
            played++;
            return true;
          },
        );
        await tester.tap(find.byTooltip('收藏歌曲'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 10));
        expect(writes, ['815472053:true']);
        expect(played, 0);
        expect(find.byTooltip('取消收藏'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
