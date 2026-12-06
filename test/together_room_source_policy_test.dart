import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mesting_music/features/music_platform/data/music_platform_api.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/guest_catalogue.dart';
import 'package:mesting_music/features/music_platform/netease/fallback/netease_fallback_source.dart';
import 'package:mesting_music/features/music_platform/netease/fallback/netease_source_transport.dart';
import 'package:mesting_music/features/music_platform/netease/messages/netease_messages_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_api.dart';
import 'package:mesting_music/features/music_platform/netease/netease_fallback.dart';
import 'package:mesting_music/features/music_platform/netease/netease_music_repository.dart';
import 'package:mesting_music/features/music_platform/netease/netease_playback_options.dart';
import 'package:mesting_music/features/music_platform/netease/netease_track_sources.dart';
import 'package:mesting_music/features/music_platform/netease/together/together_source_sync.dart';
import 'package:mesting_music/shared/models/track.dart';

import 'netease_v116_recovery_test.dart' show mp3Prefix;

const _song = Track(
  id: 'netease_1936727',
  platformSongId: '1936727',
  source: TrackSource.netease,
  title: 'Tonight (Best You Ever Had)',
  artist: 'Ludacris / John Legend',
  album: 'Think Like a Man',
  duration: Duration(seconds: 239),
  audioAsset: '',
  coverAsset: '',
  lyricsAsset: '',
);

class _Source implements NeteaseExactIdSource {
  _Source(this.label, this.lookup);

  @override
  final String label;
  final Future<Track?> Function(Track) lookup;

  @override
  Future<List<Track>> search(Track original) async => [original];

  @override
  Future<Track?> resolve(Track candidate) => lookup(candidate);
}

Future<WidgetRef> _screen(
  WidgetTester tester,
  List<NeteaseFallbackSource> sources,
  List<String> requests, {
  bool officialFull = false,
  NeteaseFallbackDiagnostics? diagnostics,
}) async {
  final guest = NeteaseMusicRepository(
    NeteaseApi(
      MockClient((request) async {
        requests.add('official');
        return http.Response(
          jsonEncode({
            'code': 200,
            'data': [
              {
                'id': 1936727,
                'code': 200,
                'level': 'standard',
                'br': 128000,
                'url': 'https://media.example.test/official.mp3',
                'time': officialFull ? 239000 : 30000,
                if (!officialFull) 'freeTrialInfo': {'start': 0, 'end': 30},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    ),
  );
  final resolver = NeteaseFallbackResolver(
    sources,
    MockClient(
      (_) async => http.Response.bytes(
        mp3Prefix(239),
        206,
        headers: {
          'content-type': 'audio/mpeg',
          'content-range': 'bytes 0-1023/3824000',
        },
      ),
    ),
    roomSearch: true,
    options: const NeteasePlaybackOptions(diagnostics: true),
    diagnostics: diagnostics,
  );
  late WidgetRef ref;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        guestNeteaseRepositoryProvider.overrideWithValue(guest),
        neteaseTogetherPublicFallbackProvider.overrideWithValue(resolver),
      ],
      child: Consumer(
        builder: (context, value, _) {
          ref = value;
          return const SizedBox();
        },
      ),
    ),
  );
  addTearDown(resolver.invalidate);
  return ref;
}

Future<Track> _resolve(
  WidgetRef ref, {
  NeteaseTrackSource preference = NeteaseTrackSource.automatic,
}) => resolveNeteaseRoomPlayback(
  ref,
  _song,
  PlatformAudioQuality.standard,
  limited: true,
  preferredSource: preference,
  current: () => true,
  abort: Completer<void>().future,
);

class _Messages implements NeteaseMessagesRepository {
  final sent = <(String, String)>[];

  @override
  String get self => '100';

  @override
  Future<List<NeteaseChatMessage>> sendText(String peer, String text) async {
    sent.add((peer, text));
    return [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

NeteaseChatMessage _receipt(
  String id,
  String room,
  NeteaseTrackSource source, {
  String sender = '200',
  String recipient = '100',
}) => NeteaseChatMessage(
  id: id,
  from: NeteasePerson(sender, '发送人', ''),
  to: NeteasePerson(recipient, '收件人', ''),
  text: TogetherSourcePreference(_song.platformSongId, source).encode(room),
  time: DateTime.fromMillisecondsSinceEpoch(1700000000000),
);

void main() {
  testWidgets('all definitive misses permit the official preview', (
    tester,
  ) async {
    final requests = <String>[];
    final ref = await _screen(tester, [
      _Source('source-a', (_) async {
        requests.add('source-a');
        throw const NeteaseSourceFailure('preview_rejected');
      }),
      _Source('source-b', (_) async {
        requests.add('source-b');
        throw const NeteaseSourceFailure('requested_quality_unavailable');
      }),
    ], requests);
    final track = await _resolve(ref);
    expect(track.isPreview, isTrue);
    expect(track.availabilityMessage, contains('完整音源均不可用'));
    expect(requests, ['official', 'source-a', 'source-b']);
  });

  testWidgets('a source timeout cannot authorize the preview', (tester) async {
    final requests = <String>[];
    final ref = await _screen(tester, [
      _Source('busy', (_) async => throw TimeoutException('fixture')),
      _Source('source-b', (_) async {
        requests.add('source-b');
        throw const NeteaseSourceFailure('preview_rejected');
      }),
    ], requests);
    await expectLater(
      _resolve(ref),
      throwsA(
        isA<MusicPlatformException>().having(
          (failure) => failure.code,
          'code',
          'together_check_pending',
        ),
      ),
    );
    expect(requests, contains('source-b'));
  });

  testWidgets('chosen source is checked first by the room player', (
    tester,
  ) async {
    final requests = <String>[];
    final chosen = NeteaseTrackSource.lxHelloworld;
    final diagnostics = NeteaseFallbackDiagnostics();
    addTearDown(diagnostics.dispose);
    final ref = await _screen(
      tester,
      [
        _Source(chosen.adapter!, (track) async {
          requests.add('chosen');
          return track.copyWith(
            audioAsset: 'https://media.example.test/full.mp3',
            playbackQuality: '128',
            audioBitrate: 128000,
          );
        }),
      ],
      requests,
      officialFull: true,
      diagnostics: diagnostics,
    );
    final track = (await tester.runAsync(
      () => _resolve(ref, preference: chosen),
    ))!;
    expect(
      track.audioOrigin?.adapter,
      chosen.adapter,
      reason: '$requests ${diagnostics.json}',
    );
    expect(track.isPreview, isFalse);
    expect(requests, ['chosen']);
  });

  testWidgets(
    'a verified complete recording wins even while another adapter is pending',
    (tester) async {
      final requests = <String>[];
      final blocked = Completer<Track?>();
      final ref = await _screen(tester, [
        _Source('slow adapter', (_) => blocked.future),
        _Source(
          'working adapter',
          (track) async => track.copyWith(
            audioAsset: 'https://media.example.test/complete.mp3',
            playbackQuality: '128',
            audioBitrate: 128000,
          ),
        ),
      ], requests);
      try {
        final track = (await tester.runAsync(
          () => _resolve(ref).timeout(const Duration(seconds: 2)),
        ))!;
        expect(track.isPreview, isFalse);
        expect(track.audioOrigin?.adapter, 'working adapter');
        expect(requests, ['official']);
      } finally {
        blocked.complete(null);
      }
    },
  );

  testWidgets(
    'automatic playback uses the official full version when available',
    (tester) async {
      final requests = <String>[];
      final ref = await _screen(
        tester,
        [
          _Source('third-party', (_) async {
            throw StateError('Full official audio should be used first');
          }),
        ],
        requests,
        officialFull: true,
      );
      final track = (await tester.runAsync(() => _resolve(ref)))!;
      expect(track.audioOrigin?.isNetease, isTrue);
      expect(track.isPreview, isFalse);
      expect(requests, ['official']);
    },
  );

  test('only the current room and partner can publish a preference', () async {
    final sync = TogetherSourceSync()..bind('room-a', '200');
    final messages = _Messages();
    const song = '1936727';
    const first = NeteaseTrackSource.lxHelloworld;
    const second = NeteaseTrackSource.lxHyw;
    expect(
      sync.accept([
        _receipt('1', 'room-b', first),
        _receipt('2', 'room-a', first, sender: '300'),
        _receipt('3', 'room-a', first, recipient: '300'),
      ], '100'),
      isEmpty,
    );
    expect(sync.accept([_receipt('4', 'room-a', first)], '100'), {song});
    await sync.send(const TogetherSourcePreference(song, second), messages);
    expect(sync.forSong(song), second);
    await sync.send(
      const TogetherSourcePreference(song, NeteaseTrackSource.automatic),
      messages,
    );
    sync.accept([_receipt('4', 'room-a', first)], '100');
    expect(sync.forSong(song), NeteaseTrackSource.automatic);
    final note = messages.sent.last;
    expect(note.$1, '200');
    expect(note.$2, isNot(contains('room-a')));
    expect(note.$2, isNot(contains('https://')));
    expect(sync.accept([_receipt('5', 'room-a', first)], '100'), {song});
    sync.bind('room-b', '200');
    expect(sync.forSong(song), NeteaseTrackSource.automatic);
  });
}
