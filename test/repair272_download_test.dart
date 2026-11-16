import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesting_music/features/downloads/netease_download_options.dart';
import 'package:mesting_music/features/downloads/netease_download_resolver.dart';
import 'package:mesting_music/features/music_platform/domain/platform_audio_quality.dart';
import 'package:mesting_music/features/music_platform/netease/netease_track_sources.dart';
import 'package:mesting_music/shared/models/track.dart';

const recording272 = Track(
  id: 'netease_7',
  title: '会员下载测试',
  artist: '测试歌手',
  album: '测试专辑',
  duration: Duration(minutes: 3),
  audioAsset: 'netease://7',
  coverAsset: '',
  lyricsAsset: '',
  source: TrackSource.netease,
);

Map<String, dynamic> downloadPayload272(
  PlatformAudioQuality quality, [
  Map<String, dynamic> changes = const {},
]) => {
  'code': 200,
  'data': {
    'id': 7,
    'code': 200,
    'url': 'https://media.example/full.flac',
    'time': 180000,
    'level': quality.neteaseLevel,
    ...changes,
  },
};

void main() {
  for (final quality in PlatformAudioQuality.neteaseOrder) {
    test(
      'exact official downloadable ${quality.neteaseLevel} is recognized',
      () {
        expect(
          officialNeteaseDownloadRow(
            downloadPayload272(quality),
            recording272,
            quality,
          ),
          isNotNull,
        );
      },
    );
  }
  for (final (name, changes) in <(String, Map<String, dynamic>)>[
    ('denied', {'code': -110}),
    ('wrong-recording', {'id': 8}),
    ('missing-identity', {'id': null}),
    ('downgraded', {'level': 'standard'}),
    (
      'preview',
      {
        'freeTrialInfo': {'end': 30000},
      },
    ),
    ('short-preview', {'time': 30000}),
    ('missing-url', {'url': null}),
    ('invalid-url', {'url': 'file:///full.flac'}),
    ('unknown-tier', {'level': null}),
  ]) {
    test('$name cannot establish member download entitlement', () {
      expect(
        officialNeteaseDownloadRow(
          downloadPayload272(PlatformAudioQuality.jyMaster, changes),
          recording272,
          PlatformAudioQuality.jyMaster,
        ),
        isNull,
      );
    });
  }
  test(
    'master and effect are found without song-detail resource fields',
    () async {
      final calls = <PlatformAudioQuality>[];
      final choices = await verifiedNeteaseDownloadQualities(
        track: recording272,
        current: () => true,
        request: (quality) async {
          calls.add(quality);
          return downloadPayload272(quality, {
            if (!{
              PlatformAudioQuality.jyMaster,
              PlatformAudioQuality.jyEffect,
              PlatformAudioQuality.hiRes,
            }.contains(quality))
              'url': null,
          });
        },
      );
      expect(calls.toSet(), PlatformAudioQuality.values.toSet());
      expect(choices, {
        PlatformAudioQuality.jyMaster,
        PlatformAudioQuality.jyEffect,
        PlatformAudioQuality.hiRes,
      });
      expect(
        neteaseDownloadPreference.firstWhere(choices.contains),
        PlatformAudioQuality.jyMaster,
      );
    },
  );
  test(
    'discovery has three concurrent requests and discards retired account replies',
    () async {
      var current = true;
      final requests = <Completer<Map<String, dynamic>>>[];
      final result = verifiedNeteaseDownloadQualities(
        track: recording272,
        current: () => current,
        request: (quality) {
          final pending = Completer<Map<String, dynamic>>();
          requests.add(pending);
          return pending.future;
        },
      );
      expect(requests.length, 3);
      current = false;
      for (final pending in requests) {
        pending.complete(downloadPayload272(PlatformAudioQuality.jyMaster));
      }
      expect(await result, isEmpty);
      expect(requests.length, 3);
    },
  );
  test(
    'a member can explicitly choose third-party without an official attempt',
    () async {
      var officialCalls = 0;
      NeteaseTrackSource? selected;
      final resolved = await resolveNeteaseDownload(
        track: recording272,
        quality: PlatformAudioQuality.lossless,
        selectedSource: NeteaseTrackSource.kuwo,
        current: () => true,
        official: (_, _) async {
          officialCalls++;
          return null;
        },
        alternative: (track, quality, source) async {
          selected = source;
          return track.copyWith(
            audioAsset: 'https://media.example/third.flac',
            playbackQuality: quality.code,
          );
        },
      );
      expect(officialCalls, 0);
      expect(selected, NeteaseTrackSource.kuwo);
      expect(resolved.playbackQuality, PlatformAudioQuality.lossless.code);
    },
  );
}
