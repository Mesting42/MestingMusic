import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/features/downloads/audio_downloads.dart';
import 'package:mesting_music/features/downloads/downloaded_playback.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'support/deterministic_audio_player.dart';

Track song(int n, [TrackSource source = TrackSource.netease]) => Track(
  id: '${source.name}_$n',
  platformSongId: '$n',
  title: 'Song $n',
  artist: 'Artist',
  album: '',
  duration: const Duration(minutes: 3),
  source: source,
  audioAsset: 'mesting-platform://${source.name}/$n',
  coverAsset: 'https://art.example.invalid/$n.jpg',
  lyricsAsset: '',
  audioOrigin: AudioOrigin(AudioOrigin.netease, '$n'),
);
AudioDownloadTask saved(
  Track track, {
  String owner = 'owner',
  String? uri,
  AudioDownloadPhase phase = AudioDownloadPhase.completed,
}) => AudioDownloadTask(
  id: 'saved-${track.id}',
  owner: owner,
  track: track,
  phase: phase,
  uri: uri ?? 'content://media/external/audio/media/${track.platformSongId}',
);

AudioDownloadManager manager(List<AudioDownloadTask> tasks) =>
    AudioDownloadManager(
      client: MockClient(
        (_) async => throw StateError('No download HTTP on playback'),
      ),
      resolve: (_) async =>
          throw StateError('No download resolver on playback'),
      publish: (_, _, _, _) async => throw StateError('No export on playback'),
      currentOwner: () => 'owner',
      directory: () async => Directory.systemTemp,
      persist: (_) async {},
      restored: tasks,
    );

class _Player extends DeterministicAudioPlayer {
  final opened = <Uri>[];
  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> sources, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    if (sources.isNotEmpty) opened.add((sources.single as UriAudioSource).uri);
    return super.setAudioSources(
      sources,
      preload: preload,
      initialIndex: initialIndex,
      initialPosition: initialPosition,
      shuffleOrder: shuffleOrder,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final origin in [
    const AudioOrigin('fixture-third-party', 'other'),
    null,
  ]) {
    test(
      'download provenance outranks current catalogue origin: $origin',
      () async {
        final stored = song(
          1,
        ).copyWith(audioOrigin: origin, clearAudioOrigin: origin == null);
        final store = manager([saved(stored)]);
        addTearDown(store.dispose);
        final resolver = DownloadedPlaybackResolver(
          manager: store,
          owner: () => 'owner',
          readable: (_) async => true,
        );
        expect((await resolver.resolve(song(1)))!.audioOrigin, origin);
      },
    );
  }
  test(
    'audio owner consumes a hydrating download index without treating it as a stale intent',
    () async {
      final store = manager([]);
      addTearDown(store.dispose);
      final snapshot = Completer<List<AudioDownloadTask>>();
      unawaited(store.restoreSnapshot(snapshot.future));
      final resolver = DownloadedPlaybackResolver(
        manager: store,
        owner: () => 'owner',
        readable: (_) async => true,
      );
      final player = _Player();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      handler.configureTrackPlaybackResolver(
        (_) async => throw StateError('No online request'),
        localResolver: (track, current) =>
            resolver.resolve(track, current: current),
        sourceScope: (_) => resolver.revision,
      );
      final playing = handler.replaceQueue([song(1)]);
      await Future<void>.delayed(Duration.zero);
      snapshot.complete([saved(song(1))]);
      await playing;
      expect(player.opened.single.scheme, 'content');
    },
  );
  for (final source in [
    TrackSource.netease,
    TrackSource.kugou,
    TrackSource.qishui,
  ]) {
    test(
      '$source remote catalogue entry selects exact completed file offline',
      () async {
        final requested = song(1, source);
        final store = manager([saved(requested)]);
        addTearDown(store.dispose);
        final reads = <String>[];
        final resolver = DownloadedPlaybackResolver(
          manager: store,
          owner: () => 'owner',
          readable: (uri) async {
            reads.add(uri);
            return true;
          },
        );
        final result = (await resolver.resolve(requested))!;
        expect(result.audioAsset, saved(requested).uri);
        expect(reads, [result.audioAsset]);
        expect(result.source, requested.source);
        expect(result.platformSongId, requested.platformSongId);
        expect(result.audioHeaders, isEmpty);
        expect(result.audioOrigin, requested.audioOrigin);
        expect(result.audioAlternatives, isEmpty);
      },
    );
  }
  test(
    'partial, other account and different recording cannot substitute',
    () async {
      final requested = song(1);
      final store = manager([
        saved(requested, phase: AudioDownloadPhase.downloading),
        saved(requested, owner: 'another'),
        saved(song(2)),
        saved(requested.copyWith(platformSongId: 'different')),
      ]);
      addTearDown(store.dispose);
      final resolver = DownloadedPlaybackResolver(
        manager: store,
        owner: () => 'owner',
        readable: (_) async =>
            throw StateError('No matching file should be opened'),
      );
      expect(await resolver.resolve(requested), isNull);
    },
  );
  test(
    'unreadable completed file falls back to the saved source track',
    () async {
      final store = manager([saved(song(1))]);
      addTearDown(store.dispose);
      final resolver = DownloadedPlaybackResolver(
        manager: store,
        owner: () => 'owner',
        readable: (_) async => false,
      );
      final result = await resolver.resolve(song(1));
      expect(result?.audioAsset, song(1).audioAsset);
      expect(result?.hasLocalAudio, isFalse);
    },
  );
  test(
    'large cold index hydration completes before the local decision',
    () async {
      final store = manager([]);
      addTearDown(store.dispose);
      final snapshot = Completer<List<AudioDownloadTask>>();
      unawaited(store.restoreSnapshot(snapshot.future));
      final resolver = DownloadedPlaybackResolver(
        manager: store,
        owner: () => 'owner',
        readable: (_) async => true,
      );
      var done = false;
      final selected = resolver.resolve(song(1)).then((value) {
        done = true;
        return value;
      });
      await Future<void>.delayed(Duration.zero);
      expect(done, false);
      snapshot.complete([saved(song(1))]);
      expect((await selected)!.hasLocalAudio, true);
    },
  );
  test(
    'account change while checking a file discards the old result',
    () async {
      final store = manager([saved(song(1))]);
      addTearDown(store.dispose);
      var owner = 'owner';
      final check = Completer<bool>();
      final resolver = DownloadedPlaybackResolver(
        manager: store,
        owner: () => owner,
        readable: (_) => check.future,
      );
      final selected = resolver.resolve(song(1));
      await Future<void>.delayed(Duration.zero);
      owner = 'another';
      check.complete(true);
      expect(await selected, isNull);
    },
  );
  test(
    'shared audio owner plays catalogue entry and next from files with no online resolver',
    () async {
      final store = manager([saved(song(1)), saved(song(2))]);
      addTearDown(store.dispose);
      final resolver = DownloadedPlaybackResolver(
        manager: store,
        owner: () => 'owner',
        readable: (_) async => true,
      );
      final player = _Player();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      var network = 0;
      handler.configureTrackPlaybackResolver(
        (_) async {
          network++;
          throw StateError('Offline: source server unavailable');
        },
        localResolver: (track, current) =>
            resolver.resolve(track, current: current),
        sourceScope: (_) => resolver.revision,
      );
      await handler.replaceQueue([song(1), song(2)]);
      expect(player.opened.first.scheme, 'content');
      expect(handler.mediaItem.value!.id, song(1).id);
      await handler.skipToNext();
      expect(player.opened.last.pathSegments.last, '2');
      expect(network, 0);
      expect(handler.trackForId(song(2).id)!.audioOrigin, song(2).audioOrigin);
    },
  );
}
