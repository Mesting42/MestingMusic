import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_preferences.dart';
import 'package:mesting_music/core/audio/playback_mode.dart';
import 'package:mesting_music/core/audio/playback_transition.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/shared/models/track.dart';

/// Real handler, fake decoder boundary: no URL lookup, actual sound or session
/// is created. Events exercise queue ownership and cancellation, not UI mocks.
class Decoder extends AudioPlayer {
  Decoder({this.produceProgress = false})
    : super(
        handleInterruptions: false,
        handleAudioSessionActivation: false,
        androidApplyAudioAttributes: false,
      );
  final bool produceProgress;
  final positions = StreamController<Duration>.broadcast(sync: true);
  final states = StreamController<ProcessingState>.broadcast(sync: true);
  final events = StreamController<PlaybackEvent>.broadcast(sync: true);
  bool active = false, released = false;
  int loads = 0;
  int pauses = 0;
  int starts = 0;
  Duration at = Duration.zero;
  double gain = 1;
  Completer<void>? handoffGate;
  Duration? Function()? windowsPosition;
  bool windowsPausedReady = true;
  final gains = <double>[];
  List<IndexedAudioSource> sources = [];
  @override
  Stream<PlaybackEvent> get playbackEventStream => events.stream;
  @override
  Stream<int?> get currentIndexStream => const Stream.empty();
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<Duration?> get durationStream =>
      Stream.value(const Duration(seconds: 20));
  @override
  Stream<ProcessingState> get processingStateStream => states.stream;
  @override
  Duration get position => at;
  @override
  Duration? get duration => const Duration(seconds: 20);
  @override
  bool get playing => active;
  @override
  ProcessingState get processingState => ProcessingState.ready;
  @override
  double get volume => gain;
  @override
  List<IndexedAudioSource> get sequence => sources;
  @override
  int? get currentIndex => sources.isEmpty ? null : 0;
  @override
  Future<Duration?> setAudioSources(
    List<AudioSource> input, {
    bool preload = true,
    int? initialIndex,
    Duration? initialPosition,
    ShuffleOrder? shuffleOrder,
  }) async {
    sources = input.cast<IndexedAudioSource>();
    at = initialPosition ?? Duration.zero;
    loads++;
    return duration;
  }

  @override
  Future<void> setMusicOutputOwner(String owner) async {
    if (owner == 'mesting-tail') await handoffGate?.future;
  }

  @override
  Future<void> setShuffleModeEnabled(bool value) async {}
  @override
  Future<void> setLoopMode(LoopMode mode) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<Duration?> windowsPlayingPosition() async => windowsPosition?.call();
  @override
  Future<Duration?> windowsPausedPosition() async =>
      active || !windowsPausedReady ? null : at;
  @override
  Future<void> setVolume(double value) async {
    gain = value;
    gains.add(value);
  }

  @override
  Future<void> play() async {
    starts++;
    active = true;
    // Native progress is delivered after the play command, not synchronously.
    if (produceProgress) {
      Future<void>.delayed(const Duration(milliseconds: 5), () {
        if (!released && active) emit(const Duration(milliseconds: 50));
      });
    }
  }

  @override
  Future<void> pause() async {
    pauses++;
    active = false;
  }

  @override
  Future<void> stop() async {
    active = false;
  }

  @override
  Future<void> seek(Duration? value, {int? index}) async {
    at = value ?? Duration.zero;
  }

  void emit(Duration value) {
    at = value;
    positions.add(value);
  }

  @override
  Future<void> dispose() async {
    if (released) return;
    released = true;
    active = false;
    await positions.close();
    await states.close();
    await events.close();
    await super.dispose();
  }
}

Track tune(String id, {TrackSource source = TrackSource.local}) => Track(
  id: id,
  title: id,
  artist: 'Test',
  album: '',
  duration: const Duration(seconds: 20),
  audioAsset: 'assets/$id.mp3',
  coverAsset: '',
  lyricsAsset: '',
  source: source,
);
Future<void> until(bool Function() check) async {
  for (var i = 0; i < 200 && !check(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(check(), isTrue);
}

void main() {
  test('a retired silent decoder is detached before releasing it', () async {
    final decoder = Decoder();
    final transition = PlaybackTransition()..loading = decoder;
    final release = transition.holdDecoderRelease();
    final retirement = transition.clearPreparation();
    expect(transition.loading, isNull);
    expect(decoder.released, isFalse);
    release();
    release();
    await retirement;
    expect(decoder.released, isTrue);
  });

  TestWidgetsFlutterBinding.ensureInitialized();
  for (final (advances, playing) in [
    (false, true),
    (false, false),
    (true, false),
    (true, true),
  ]) {
    test(
      'Windows quality switch keeps its checkpoint, output=$advances playing=$playing',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.windows;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const paths = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(paths, (_) async {
          return Directory.systemTemp.path;
        });
        addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
        final original = Decoder();
        var sample = 0;
        final staged = Decoder()..windowsPausedReady = advances;
        staged.windowsPosition = () => advances
            ? staged.at + Duration(milliseconds: sample++ * 80)
            : staged.at;
        final handler = MestingAudioHandler(
          tracks: [],
          player: original,
          preparedPlayerFactory: () => staged,
        );
        addTearDown(handler.debugDispose);
        final track = tune('netease_3436826990', source: TrackSource.netease)
            .copyWith(
              audioOrigin: const AudioOrigin(
                AudioOrigin.netease,
                'netease_3436826990',
              ),
              audioAsset: 'https://example.test/original.mp3',
              playbackQuality: PlatformAudioQuality.standard.code,
            );
        await handler.replaceQueue([track], autoplay: playing);
        const checkpoint = Duration(seconds: 6);
        await handler.seek(checkpoint);
        final originalLoads = original.loads;
        final switching = handler.refreshVerifiedSource(
          (current) async => current.copyWith(
            audioAsset: 'https://example.test/svip.flac',
            playbackQuality: PlatformAudioQuality.jyMaster.code,
          ),
        );
        if (advances) {
          expect(await switching, isTrue);
          expect(staged.at, checkpoint);
          expect(staged.playing, playing);
          // A paused deck never plays, and a live deck is never paused.
          expect(staged.pauses, 0);
          if (!playing) expect(staged.starts, 0);
          expect(
            handler.trackForId(track.id)?.playbackQuality,
            PlatformAudioQuality.jyMaster.code,
          );
        } else {
          await expectLater(
            switching,
            throwsA(isA<PlaybackContinuationException>()),
          );
          expect(original.at, checkpoint);
          expect(original.playing, playing);
          expect(original.loads, originalLoads);
          expect(staged.gain, 0);
          expect(
            handler.trackForId(track.id)?.playbackQuality,
            PlatformAudioQuality.standard.code,
          );
        }
      },
      // The non-advancing master exercises the native clock deadline.
      timeout: const Timeout(Duration(seconds: 50)),
    );
  }

  test('equal power envelope endpoints and energy', () {
    expect(crossfadeGains(0).$1, 1);
    expect(crossfadeGains(1).$2, 1);
    final midpoint = crossfadeGains(.5);
    expect(
      midpoint.$1 * midpoint.$1 + midpoint.$2 * midpoint.$2,
      closeTo(1, .00001),
    );
  });
  Future<(Decoder, MestingAudioHandler, List<Decoder>)> setup({
    bool fade = false,
  }) async {
    final primary = Decoder(), prepared = <Decoder>[];
    final handler = MestingAudioHandler(
      tracks: [],
      player: primary,
      preparedPlayerFactory: () {
        final d = Decoder(produceProgress: true);
        prepared.add(d);
        return d;
      },
    );
    handler.configurePlaybackPreferences(
      PlaybackPreferences(crossfade: fade, seconds: 1),
    );
    await handler.replaceQueue([tune('first'), tune('second'), tune('third')]);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    addTearDown(handler.debugDispose);
    return (primary, handler, prepared);
  }

  test(
    'cold restore transfers a silent decoder at the saved position',
    () async {
      final original = Decoder();
      final warm = Decoder();
      final handler = MestingAudioHandler(
        tracks: [],
        player: original,
        preparedPlayerFactory: () => warm,
      );
      addTearDown(handler.debugDispose);
      var foreground = 0;
      var speculativeLoads = 0;
      handler.configureTrackPlaybackResolver(
        (track) async {
          foreground++;
          return track;
        },
        restoreResolver: (track, current, {required speculative}) async {
          expect(speculative, isTrue);
          expect(current(), isTrue);
          speculativeLoads++;
          return track;
        },
      );
      const checkpoint = Duration(seconds: 11);
      await handler.restoreSession(
        tracks: [tune('saved')],
        currentIndex: 0,
        position: checkpoint,
        mode: PlaybackMode.sequential,
        deferSource: true,
      );
      await until(() => warm.loads == 1);
      expect(warm.active, isFalse);
      expect(warm.gain, 0);
      expect(handler.currentPosition, checkpoint);
      expect(handler.mediaItem.value!.id, 'saved');
      await handler.play();
      expect(warm.active, isTrue);
      expect(warm.at, checkpoint);
      expect(warm.gain, 1);
      expect(warm.loads, 1);
      expect(original.released, isTrue);
      expect(foreground, 0);
      expect(speculativeLoads, 1);
    },
  );

  for (final platform in [
    TrackSource.netease,
    TrackSource.kugou,
    TrackSource.qishui,
  ]) {
    test(
      'a paused restart warms both ten-track windows for $platform',
      () async {
        final master = Decoder();
        final staged = Decoder();
        final warmed = <String>[];
        final resolved = <String>[];
        final handler = MestingAudioHandler(
          tracks: [],
          player: master,
          preparedPlayerFactory: () => staged,
          prefixWarmer: (track) async => warmed.add(track.id),
        );
        addTearDown(handler.debugDispose);
        Track stream(int index) => tune(
          '${platform.name}_$index',
          source: platform,
        ).copyWith(audioAsset: 'https://audio.example.test/$index.mp3');

        handler.configureTrackPlaybackResolver(
          (track) async => track,
          ownedResolver: (track, current, {required speculative}) async {
            expect(speculative, isTrue);
            resolved.add(track.id);
            return track;
          },
          restoreResolver: (track, current, {required speculative}) async {
            resolved.add(track.id);
            return track;
          },
        );
        await handler.restoreSession(
          tracks: [for (var i = 11; i <= 23; i++) stream(i)],
          previousQueue: [for (var i = 10; i >= 0; i--) stream(i)],
          currentIndex: 0,
          position: const Duration(seconds: 8),
          mode: PlaybackMode.sequential,
          deferSource: true,
        );
        await until(() => warmed.length == 20);
        expect(resolved.first, stream(11).id);
        expect(warmed, [
          for (var i = 12; i <= 21; i++) stream(i).id,
          for (var i = 10; i >= 1; i--) stream(i).id,
        ]);
        expect(staged.gain, 0);
        expect(handler.currentPosition, const Duration(seconds: 8));
        expect(handler.mediaItem.value!.id, stream(11).id);
        expect(handler.previewSkipTarget(forward: false)?.id, stream(10).id);
        expect(handler.upcomingQueue.first.id, stream(12).id);
        expect(master.active || staged.active, isFalse);
      },
    );
  }

  test('the preparation switch also covers cold startup', () async {
    final primary = Decoder();
    var opened = 0;
    final handler = MestingAudioHandler(
      tracks: [],
      player: primary,
      preparedPlayerFactory: () {
        opened++;
        return Decoder();
      },
    );
    addTearDown(handler.debugDispose);
    handler.configurePlaybackPreferences(
      const PlaybackPreferences(prepareNext: false),
    );
    var attempted = 0;
    handler.configureTrackPlaybackResolver(
      (track) async => track,
      restoreResolver: (track, current, {required speculative}) async {
        attempted++;
        return track;
      },
    );
    await handler.restoreSession(
      tracks: [tune('saved'), tune('next')],
      currentIndex: 0,
      position: const Duration(seconds: 8),
      mode: PlaybackMode.sequential,
      deferSource: true,
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(opened, 0);
    expect(attempted, 0);
    expect(handler.currentPosition, const Duration(seconds: 8));
    expect(primary.active, isFalse);
  });

  test(
    'leaving together resumes preparation and advancing refills the window',
    () async {
      final primary = Decoder();
      final staged = <Decoder>[];
      final warmed = <String>[];
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        paths,
        (_) async => Directory.systemTemp.path,
      );
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      final handler = MestingAudioHandler(
        tracks: [],
        player: primary,
        preparedPlayerFactory: () {
          final decoder = Decoder();
          staged.add(decoder);
          return decoder;
        },
        prefixWarmer: (track) async => warmed.add(track.id),
      );
      addTearDown(handler.debugDispose);
      var inTogether = true;
      handler.configureSynchronizedPlayback(() => inTogether);
      handler.configureTrackPlaybackResolver((track) async => track);
      final tracks = [
        for (var i = 0; i <= 12; i++)
          tune(
            'netease_$i',
            source: TrackSource.netease,
          ).copyWith(audioAsset: 'https://audio.example.test/$i.mp3'),
      ];
      await handler.replaceQueue(tracks, togetherGuard: () => true);
      await until(() => primary.active);
      primary.emit(const Duration(seconds: 4));
      expect(warmed, isEmpty);

      inTogether = false;
      primary.emit(const Duration(seconds: 5));
      await until(() => warmed.length == 10);
      expect(warmed, tracks.skip(1).take(10).map((track) => track.id));
      await handler.skipToNext();
      await until(
        () =>
            handler.mediaItem.value?.id == tracks[1].id &&
            (primary.active || staged.any((decoder) => decoder.active)),
      );
      final current =
          staged.where((decoder) => decoder.active).lastOrNull ?? primary;
      current.emit(const Duration(seconds: 3));
      await until(() => warmed.contains(tracks[11].id));
      expect(warmed.where((id) => id == tracks[2].id), hasLength(1));
      expect(warmed.where((id) => id == tracks[10].id), hasLength(1));
    },
  );

  test('seek retires warm checkpoint and plays at the new position', () async {
    final original = Decoder();
    final stale = Decoder();
    final handler = MestingAudioHandler(
      tracks: [],
      player: original,
      preparedPlayerFactory: () => stale,
    );
    addTearDown(handler.debugDispose);
    handler.configureTrackPlaybackResolver(
      (track) async => track,
      restoreResolver: (track, current, {required speculative}) async => track,
    );
    await handler.restoreSession(
      tracks: [tune('saved')],
      currentIndex: 0,
      position: const Duration(seconds: 6),
      mode: PlaybackMode.sequential,
      deferSource: true,
    );
    await until(() => stale.loads == 1);
    const newPosition = Duration(seconds: 12);
    await handler.seek(newPosition);
    await handler.play();
    expect(stale.released, isTrue);
    expect(original.active, isTrue);
    expect(original.at, newPosition);
  });

  test(
    'silent preparation emits no listening; manual Next reuses its decoder',
    () async {
      final (primary, handler, prepared) = await setup();
      final consumed = <String>[];
      final sub = handler.consumedTrackStream.listen((t) => consumed.add(t.id));
      addTearDown(sub.cancel);
      primary.emit(const Duration(seconds: 8));
      await until(() => prepared.isNotEmpty && prepared.first.loads > 0);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(handler.mediaItem.value!.id, 'first');
      expect(prepared.first.active, isFalse);
      expect(prepared.first.gain, 0);
      expect(consumed, isEmpty);
      await handler.skipToNext();
      expect(handler.mediaItem.value!.id, 'second');
      expect(primary.released, isTrue);
      expect(prepared.first.loads, 1);
      expect(prepared.first.gain, 1);
    },
  );
  test(
    'queue removal rejects late resolver and never changes current track',
    () async {
      final (primary, handler, prepared) = await setup();
      final late = Completer<Track>();
      handler.configureTrackPlaybackResolver(
        (track) => track.id == 'second' ? late.future : Future.value(track),
      );
      primary.emit(const Duration(seconds: 8));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await handler.removeFromUpcomingQueue('second');
      late.complete(tune('second'));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(handler.mediaItem.value!.id, 'first');
      expect(prepared, isEmpty);
    },
  );
  test(
    'automatic overlap transfers metadata once; seek immediately stops tail',
    () async {
      final (primary, handler, prepared) = await setup(fade: true);
      primary.emit(const Duration(seconds: 8));
      await until(() => prepared.isNotEmpty && prepared.first.loads > 0);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      primary.emit(const Duration(milliseconds: 19000));
      await until(() => handler.mediaItem.value!.id == 'second');
      expect(primary.active, isTrue);
      expect(prepared.first.active, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(prepared.first.gain, greaterThan(0));
      expect(primary.gain, lessThan(1));
      await handler.seek(const Duration(seconds: 4));
      await until(() => primary.released);
      expect(prepared.first.gain, 1);
      expect(handler.mediaItem.value!.id, 'second');
      expect(handler.currentPosition, const Duration(seconds: 4));
    },
  );
  test(
    'source configuration invalidation during overlap restores active volume',
    () async {
      final (primary, handler, prepared) = await setup(fade: true);
      primary.emit(const Duration(seconds: 8));
      await until(() => prepared.isNotEmpty && prepared.first.loads > 0);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      primary.emit(const Duration(seconds: 19));
      await until(() => handler.mediaItem.value!.id == 'second');
      handler.configureTrackPlaybackResolver((t) async => t);
      await until(() => primary.released);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(prepared.first.gain, 1);
      expect(prepared.first.active, isTrue);
    },
  );
  test(
    'slow native handoff cannot leave old metadata after a newer seek',
    () async {
      final (primary, handler, prepared) = await setup(fade: true);
      primary.handoffGate = Completer<void>();
      primary.emit(const Duration(seconds: 8));
      await until(() => prepared.isNotEmpty && prepared.first.loads > 0);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      primary.emit(const Duration(seconds: 19));
      await until(() => handler.mediaItem.value!.id == 'second');
      await handler.seek(const Duration(seconds: 7));
      primary.handoffGate!.complete();
      await until(() => primary.released);
      expect(handler.mediaItem.value!.id, 'second');
      expect(handler.currentPosition, const Duration(seconds: 7));
      expect(prepared.first.gain, 1);
    },
  );
  test(
    'natural overlap completes old recording once and never skips incoming',
    () async {
      final (primary, handler, prepared) = await setup(fade: true);
      final completions = <String>[];
      final sub = handler.completedTrackStream.listen(
        (t) => completions.add(t.id),
      );
      addTearDown(sub.cancel);
      primary.emit(const Duration(seconds: 8));
      await until(() => prepared.isNotEmpty && prepared.first.loads > 0);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      primary.emit(const Duration(seconds: 19));
      await until(() => handler.mediaItem.value!.id == 'second');
      primary.states.add(ProcessingState.completed);
      await until(() => primary.released);
      expect(completions, ['first']);
      expect(handler.mediaItem.value!.id, 'second');
      expect(prepared.first.gain, 1);
      expect(prepared.first.active, isTrue);
    },
  );
  test(
    'pause during overlap never lets a late envelope resume playback',
    () async {
      final (primary, handler, prepared) = await setup(fade: true);
      primary.emit(const Duration(seconds: 8));
      await until(() => prepared.isNotEmpty && prepared.first.loads > 0);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      primary.emit(const Duration(seconds: 19));
      await until(() => handler.mediaItem.value!.id == 'second');
      await handler.pause();
      await until(() => primary.released);
      expect(prepared.first.active, isFalse);
      expect(prepared.first.gain, 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(prepared.first.active, isFalse);
    },
  );
  test(
    'NetEase room rolls ten tracks forward, transfers the ready decoder and reuses recent URLs',
    () async {
      final cache = await Directory.systemTemp.createTemp('mesting-room-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => cache.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await cache.delete(recursive: true);
      });
      final primary = Decoder();
      final warmed = <Decoder>[];
      final handler = MestingAudioHandler(
        tracks: [],
        player: primary,
        preparedPlayerFactory: () {
          final decoder = Decoder();
          warmed.add(decoder);
          return decoder;
        },
      );
      addTearDown(handler.debugDispose);
      handler.configureSynchronizedPlayback(() => true);
      handler.configureSynchronizedAddressWarmup(() => true);
      final visited = <(String, bool)>[];
      handler.configureTrackPlaybackResolver(
        (track) async => track,
        ownedResolver: (track, current, {required speculative}) async {
          expect(current(), isTrue);
          visited.add((track.id, speculative));
          return track;
        },
      );
      final ids = List.generate(12, (index) => 'song-$index');
      final tracks = [
        for (final id in ids)
          tune(
            id,
            source: TrackSource.netease,
          ).copyWith(audioAsset: 'https://audio.example.test/$id.mp3'),
      ];
      await handler.replaceQueue(tracks, togetherGuard: () => true);
      await until(() => primary.active);
      primary.emit(const Duration(seconds: 3));
      await until(() => visited.contains(('song-10', true)));
      expect(visited, [
        ('song-0', false),
        for (final id in ids.skip(1).take(10)) (id, true),
      ]);
      await until(() => warmed.isNotEmpty && warmed.single.loads == 1);
      final prepared = warmed.single;
      expect(prepared.gain, 0);
      expect(prepared.active, isFalse);
      expect(handler.mediaItem.value?.id, 'song-0');
      await handler.replaceQueue(
        tracks,
        initialIndex: 1,
        initialPosition: const Duration(seconds: 2),
        togetherGuard: () => true,
      );
      expect(handler.mediaItem.value?.id, 'song-1');
      await until(() => prepared.active);
      expect(prepared.loads, 1);
      expect(prepared.position, const Duration(seconds: 2));
      prepared.emit(const Duration(seconds: 3));
      await until(() => visited.contains(('song-11', true)));
      for (var index = 2; index <= 10; index++) {
        await handler.replaceQueue(
          tracks,
          initialIndex: index,
          togetherGuard: () => true,
        );
      }
      expect(handler.mediaItem.value?.id, 'song-10');
      await handler.replaceQueue(tracks, togetherGuard: () => true);
      expect(handler.mediaItem.value?.id, 'song-0');
      expect(visited, [
        ('song-0', false),
        for (final id in ids.skip(1)) (id, true),
      ]);
    },
  );
  test(
    'Kugou room prepares a single repeat and keeps the reserve private',
    () async {
      final cache = await Directory.systemTemp.createTemp('mesting-room-');
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => cache.path);
      addTearDown(() async {
        messenger.setMockMethodCallHandler(channel, null);
        await cache.delete(recursive: true);
      });
      final primary = Decoder();
      final warmed = <Decoder>[];
      final handler = MestingAudioHandler(
        tracks: [],
        player: primary,
        preparedPlayerFactory: () {
          final decoder = Decoder();
          warmed.add(decoder);
          return decoder;
        },
      );
      addTearDown(handler.debugDispose);
      handler.configureSynchronizedPlayback(() => true);
      handler.configureSynchronizedAddressWarmup(
        () => true,
        kugouRoom: () => true,
      );
      final owner = Object();
      handler.bindTogetherAdvance(owner, (_, _) async => false);
      final resolved = <(String, bool)>[];
      handler.configureTrackPlaybackResolver(
        (track) async => track,
        ownedResolver: (track, current, {required speculative}) async {
          resolved.add((track.id, speculative));
          return track;
        },
      );
      final tracks = [
        for (final id in ['current', 'next', 'reserve'])
          tune(
            id,
            source: TrackSource.kugou,
          ).copyWith(audioAsset: 'https://audio.example.test/$id.mp3'),
      ];
      await handler.replaceQueue(
        tracks.take(2).toList(),
        togetherGuard: () => true,
      );
      await until(() => primary.active);
      handler.prefetchTogetherTracks(
        owner,
        next: tracks.first,
        recommendations: [tracks.last],
      );
      primary.emit(const Duration(seconds: 3));
      await until(() => warmed.isNotEmpty && warmed.single.loads == 1);
      await until(() => resolved.contains(('reserve', true)));
      expect(
        (warmed.single.sources.single as UriAudioSource).uri.toString(),
        tracks.first.audioAsset,
      );
      expect(warmed.single.gain, 0);
      expect(handler.mediaItem.value?.id, 'current');
      expect(handler.queue.value.map((track) => track.id), ['current', 'next']);
    },
  );

  test(
    'sleep boundary and together suppress speculative preparation',
    () async {
      final (primary, handler, prepared) = await setup(fade: true);
      handler.sleepTimer.afterCurrentTrack();
      primary.emit(const Duration(seconds: 8));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prepared, isEmpty);
      handler.sleepTimer.cancel();
      handler.configureSynchronizedPlayback(() => true);
      primary.emit(const Duration(seconds: 8));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prepared, isEmpty);
    },
  );
}
