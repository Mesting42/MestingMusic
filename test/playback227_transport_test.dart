import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/core/audio/mesting_audio_handler.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/shared/models/track.dart';
import 'playback_transition_test.dart' show Decoder, tune, until;
import 'support/deterministic_audio_player.dart';

class _LongDecoder extends Decoder {
  @override
  Duration? get duration => const Duration(minutes: 4);
  @override
  Stream<Duration?> get durationStream => Stream.value(duration);
}

class _ProbeSource implements NeteaseFallbackSource {
  _ProbeSource(this.label, {this.gate});
  @override
  final String label;
  final Completer<void>? gate;
  @override
  Future<List<Track>> search(Track original) async {
    await gate?.future;
    return [original];
  }

  @override
  Future<Track?> resolve(Track track) async => track.copyWith(
    audioAsset: 'https://audio.example/song',
    playbackQuality: '320',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final lateFailure in [false, true]) {
    test(
      'repeated Next overtakes unresolved songs; stale failure=$lateFailure',
      () async {
        final player = DeterministicAudioPlayer();
        final handler = MestingAudioHandler(tracks: [], player: player);
        addTearDown(handler.debugDispose);
        await handler.replaceQueue([
          for (final id in ['a', 'b', 'c', 'd']) tune(id),
        ]);
        final blocked = <String, Completer<Track>>{};
        handler.configureTrackPlaybackResolver((track) {
          if (track.id == 'b' || track.id == 'c') {
            return (blocked[track.id] = Completer<Track>()).future;
          }
          return Future.value(track);
        });
        final b = handler.skipToNext();
        await until(() => blocked.containsKey('b'));
        final c = handler.skipToNext();
        await until(() => blocked.containsKey('c'));
        await handler.skipToNext().timeout(const Duration(seconds: 1));
        expect(handler.mediaItem.value!.id, 'd');
        expect(player.active, isTrue);
        // Old finally blocks must not release a newer decision or show an error.
        for (final entry in blocked.entries) {
          if (lateFailure) {
            entry.value.completeError(StateError('obsolete source'));
          } else {
            entry.value.complete(tune(entry.key));
          }
        }
        await Future.wait([b, c]);
        expect(handler.mediaItem.value!.id, 'd');
        expect(player.active, isTrue);
        expect(handler.playbackState.value.errorMessage, isNull);
      },
    );
  }
  test(
    'ordinary paused playback starts the song selected with Next or Previous',
    () async {
      final player = DeterministicAudioPlayer();
      final handler = MestingAudioHandler(tracks: [], player: player);
      addTearDown(handler.debugDispose);
      await handler.replaceQueue([
        tune('a'),
        tune('b'),
        tune('c'),
      ], autoplay: false);
      expect(player.active, isFalse);
      await handler.skipToNext();
      expect(handler.mediaItem.value!.id, 'b');
      expect(player.active, isTrue);
      await handler.pause();
      expect(player.active, isFalse);
      await handler.skipToPrevious();
      expect(handler.mediaItem.value!.id, 'a');
      expect(player.active, isTrue);
    },
  );

  test('Previous and direct selection interrupt a blocked Next', () async {
    final player = DeterministicAudioPlayer();
    final handler = MestingAudioHandler(tracks: [], player: player);
    addTearDown(handler.debugDispose);
    await handler.replaceQueue([tune('a'), tune('b'), tune('c')]);
    final blocked = Completer<Track>();
    var entered = false;
    handler.configureTrackPlaybackResolver((track) {
      if (track.id == 'b') {
        entered = true;
        return blocked.future;
      }
      return Future.value(track);
    });
    final old = handler.skipToNext();
    await until(() => entered);
    await handler.skipToPrevious().timeout(const Duration(seconds: 1));
    expect(handler.mediaItem.value!.id, 'a');
    await handler.playSingleTrack(tune('chosen'));
    blocked.complete(tune('b'));
    await old;
    expect(handler.mediaItem.value!.id, 'chosen');
  });
  test(
    'next decoder is prepared at 1s of a four minute song and reused',
    () async {
      final primary = _LongDecoder();
      final prepared = <Decoder>[];
      final handler = MestingAudioHandler(
        tracks: [],
        player: primary,
        preparedPlayerFactory: () {
          final decoder = Decoder();
          prepared.add(decoder);
          return decoder;
        },
      );
      addTearDown(handler.debugDispose);
      await handler.replaceQueue([tune('a'), tune('b'), tune('c')]);
      primary.emit(const Duration(milliseconds: 500));
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prepared, isEmpty);
      primary.emit(const Duration(seconds: 1));
      await until(() => prepared.isNotEmpty && prepared.first.loads == 1);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      for (var i = 2; i < 8; i++) {
        primary.emit(Duration(seconds: i));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(prepared, hasLength(1));
      expect(prepared.single.active, isFalse);
      await handler.skipToNext();
      expect(handler.mediaItem.value!.id, 'b');
      expect(prepared.single.loads, 1);
      expect(prepared.single.active, isTrue);
    },
  );
  test(
    'verified preferred fallback returns without slower secondary probe',
    () async {
      final slow = Completer<void>();
      final original = tune('n').copyWith(duration: const Duration(minutes: 4));
      final client = MockClient(
        (_) async => http.Response.bytes(
          [73, 68, 51, 0],
          206,
          headers: {'content-type': 'audio/mpeg'},
        ),
      );
      addTearDown(client.close);
      final resolver = NeteaseFallbackResolver(
        [_ProbeSource('preferred'), _ProbeSource('slow', gate: slow)],
        client,
        orderedParallelism: 2,
      );
      try {
        final result = await resolver
            .resolve(original, current: () => true)
            .timeout(const Duration(seconds: 1));
        expect(result!.audioOrigin!.adapter, 'preferred');
      } finally {
        slow.complete();
        resolver.invalidate();
      }
    },
  );
}
