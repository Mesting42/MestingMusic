import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:just_audio/just_audio.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/core/audio/playback_source_cache.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'playback_transition_test.dart' show Decoder, tune, until;

Track _remote(String id, {TrackSource source = TrackSource.netease}) => Track(
  id: id,
  title: 'Synthetic recording',
  artist: 'Synthetic artist',
  album: 'Synthetic album',
  source: source,
  audioAsset: 'https://audio.example/$id.mp3',
  coverAsset: '',
  lyricsAsset: '',
  duration: const Duration(minutes: 3),
  playbackQuality: '320',
);

class _CompletionDecoder extends Decoder {
  ProcessingState _state = ProcessingState.ready;
  int stops = 0;

  @override
  ProcessingState get processingState => _state;

  void completeTrack() {
    _state = ProcessingState.completed;
    states.add(_state);
  }

  @override
  Future<void> play() {
    _state = ProcessingState.ready;
    return super.play();
  }

  @override
  Future<void> stop() {
    _state = ProcessingState.idle;
    stops++;
    return super.stop();
  }
}

class _MatchingSource implements NeteaseFallbackSource {
  int searches = 0;
  int resolutions = 0;

  @override
  String get label => 'fixture';

  @override
  Future<List<Track>> search(Track original) async {
    searches++;
    return [_remote('matched-recording')];
  }

  @override
  Future<Track?> resolve(Track candidate) async {
    expect(candidate.id, 'matched-recording');
    return candidate.copyWith(
      audioAsset: 'https://audio.example/stream-${++resolutions}.mp3',
    );
  }
}

class _CountingRandom implements Random {
  final _delegate = Random(42);
  int draws = 0;
  @override
  bool nextBool() => _delegate.nextBool();
  @override
  double nextDouble() => _delegate.nextDouble();
  @override
  int nextInt(int max) {
    draws++;
    return _delegate.nextInt(max);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    final directory = await Directory.systemTemp.createTemp(
      'mesting-prefix-fixture-',
    );
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(paths, (_) async => directory.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(paths, null);
      // The fixture creates no audio files; remove its empty temporary directory.
      await directory.delete();
    });
  });

  for (final source in [
    TrackSource.netease,
    TrackSource.kugou,
    TrackSource.qishui,
  ]) {
    test('completion keeps the live decoder for ${source.name}', () async {
      final primary = _CompletionDecoder();
      final prepared = Decoder();
      final resolved = <String>[];
      final handler = MestingAudioHandler(
        tracks: [],
        player: primary,
        preparedPlayerFactory: () => prepared,
      );
      addTearDown(handler.debugDispose);
      handler.configureTrackPlaybackResolver((track) async {
        resolved.add(track.id);
        return track;
      });
      await handler.replaceQueue([
        _remote('current', source: source),
        _remote('next', source: source),
      ]);
      primary.emit(const Duration(seconds: 1));
      await until(() => prepared.loads == 1);
      expect(prepared.released, isFalse);
      await primary.setVolume(.1);
      final stopsBeforeCompletion = primary.stops;
      final loadsBeforeCompletion = primary.loads;

      primary.completeTrack();
      await until(
        () =>
            handler.mediaItem.value?.id == 'next' &&
            primary.loads > loadsBeforeCompletion &&
            primary.active,
      );

      expect(resolved, ['current', 'next']);
      expect(primary.stops, stopsBeforeCompletion);
      expect(primary.released, isFalse);
      expect(primary.gain, .1);
      await until(() => prepared.released);

      await handler.stop();
      expect(primary.stops, stopsBeforeCompletion + 1);
    });
  }

  test(
    'ten upcoming songs roll forward and only the missing tail is warmed',
    () async {
      final first = Decoder();
      final opened = <Decoder>[];
      final resolved = <String>[];
      final byteReads = <String>[];
      final handler = MestingAudioHandler(
        tracks: [],
        player: first,
        preparedPlayerFactory: () {
          final decoder = Decoder();
          opened.add(decoder);
          return decoder;
        },
        prefixWarmer: (track) async => byteReads.add(track.id),
      );
      addTearDown(handler.debugDispose);
      handler.configureTrackPlaybackResolver((track) async {
        resolved.add(track.id);
        return track;
      });
      await handler.replaceQueue([
        tune('playing'),
        for (var i = 1; i <= 14; i++) _remote('$i'),
      ]);
      first.emit(const Duration(seconds: 1));
      await until(() => byteReads.length == 9);
      expect(resolved, ['playing', for (var i = 1; i <= 10; i++) '$i']);
      expect(byteReads, [for (var i = 2; i <= 10; i++) '$i']);
      expect(opened, hasLength(1));
      expect(opened.single.loads, 1);
      expect(handler.mediaItem.value?.id, 'playing');

      for (var i = 1; i <= 2; i++) {
        await handler.skipToNext();
        expect(handler.mediaItem.value?.id, '$i');
        opened[i - 1].emit(const Duration(seconds: 1));
        await until(() => byteReads.length == 9 + i);
        expect(opened, hasLength(1 + i));
        expect(opened[i - 1].loads, 1);
        expect(resolved, ['playing', for (var n = 1; n <= 10 + i; n++) '$n']);
        expect(byteReads, [for (var n = 2; n <= 10 + i; n++) '$n']);
      }
    },
  );

  test(
    'foreground next joins the pending warm lookup and plays once',
    () async {
      final first = Decoder();
      final next = Completer<Track>();
      var nextCalls = 0, cancellations = 0;
      final handler = MestingAudioHandler(
        tracks: [],
        player: first,
        preparedPlayerFactory: Decoder.new,
      );
      addTearDown(handler.debugDispose);
      handler.configureTrackPlaybackResolver((track) async {
        if (track.id != 'next') return track;
        nextCalls++;
        return next.future;
      }, cancelResolution: () => cancellations++);
      await handler.replaceQueue([tune('playing'), _remote('next')]);
      first.emit(const Duration(seconds: 1));
      await until(() => nextCalls == 1);
      final before = cancellations;
      final operation = handler.skipToNext();
      await until(() => handler.mediaItem.value?.id == 'next');
      next.complete(_remote('next'));
      await operation;
      expect(nextCalls, 1);
      expect(cancellations, before);
      expect(first.active, isTrue);
    },
  );

  test(
    'random playback ticks keep the prepared window after it is full',
    () async {
      final primary = Decoder();
      final random = _CountingRandom();
      final buffers = <String>[];
      final handler = MestingAudioHandler(
        tracks: [],
        player: primary,
        random: random,
        preparedPlayerFactory: Decoder.new,
        prefixWarmer: (track) async => buffers.add(track.id),
      );
      addTearDown(handler.debugDispose);
      await handler.replaceQueue([
        tune('current'),
        for (var i = 0; i < 50; i++) _remote('$i'),
      ]);
      await handler.setRandomUpcoming(true);
      primary.emit(const Duration(seconds: 1));
      await until(() => buffers.length == 9);
      final draws = random.draws;
      for (var second = 2; second <= 8; second++) {
        primary.emit(Duration(seconds: second));
      }
      expect(random.draws, draws);
      expect(buffers, hasLength(9));
    },
  );

  test(
    'recent replay uses the verified result for ten recordings, isolated by scope',
    () async {
      final cache = PlaybackSourceCache();
      final requests = <String>[];
      Future<Track> lookup(Track track, bool Function() current) async {
        expect(current(), isTrue);
        requests.add(track.id);
        return track;
      }

      for (var i = 0; i < 11; i++) {
        cache.rememberPlayed(('account', i), _remote('$i'));
      }
      for (var i = 1; i < 11; i++) {
        expect(
          (await cache.resolve(
            ('account', i),
            _remote('$i'),
            lookup,
            speculative: false,
          )).reused,
          isTrue,
        );
      }
      expect(requests, isEmpty);
      await cache.resolve(
        ('account', 0),
        _remote('0'),
        lookup,
        speculative: false,
      );
      await cache.resolve(
        ('new account', 10),
        _remote('10'),
        lookup,
        speculative: false,
      );
      expect(requests, ['0', '10']);
    },
  );

  test(
    'Previous uses the already resolved recording after it played',
    () async {
      final first = Decoder();
      final calls = <String>[];
      final handler = MestingAudioHandler(tracks: [], player: first);
      addTearDown(handler.debugDispose);
      handler.configureTrackPlaybackResolver((track) async {
        calls.add(track.id);
        return track;
      });
      await handler.playSingleTrack(_remote('one'));
      await handler.playSingleTrack(_remote('two'));
      await handler.skipToPrevious();
      expect(handler.mediaItem.value?.id, 'one');
      expect(handler.currentPosition, Duration.zero);
      expect(first.active, isTrue);
      expect(calls, ['one', 'two']);
    },
  );

  test(
    'third-party playback refreshes a verified recording without another search',
    () async {
      final source = _MatchingSource();
      var probes = 0;
      final client = MockClient((_) async {
        probes++;
        return http.Response.bytes(
          [73, 68, 51, 0],
          206,
          headers: {'content-type': 'audio/mpeg'},
        );
      });
      addTearDown(client.close);
      final resolver = NeteaseFallbackResolver([source], client);
      addTearDown(resolver.invalidate);
      Future<Track?> lookup({bool fresh = false}) => resolver.resolve(
        _remote('original'),
        current: () => true,
        playbackReuse: true,
        freshAddress: fresh,
      );
      final first = (await lookup())!;
      expect((await lookup())?.audioAsset, first.audioAsset);
      expect(probes, 2);
      resolver.rejectCachedUrl(first);
      final renewed = (await lookup(fresh: true))!;
      expect(renewed.audioAsset, isNot(first.audioAsset));
      expect(source.searches, 1);
      expect(source.resolutions, 2);
      expect(probes, 3);
    },
  );
}
