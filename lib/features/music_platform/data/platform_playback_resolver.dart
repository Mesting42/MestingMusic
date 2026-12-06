import 'dart:async';

import 'package:http/http.dart' as http;

import '../../../core/network/kugou_playback_diagnostics.dart';
import '../../../shared/models/track.dart';
import '../domain/platform_session.dart';
import 'music_platform_api.dart';
import 'platform_song_identity.dart';
import 'platform_quality_catalog.dart';
import 'platform_artwork.dart';
import 'platform_track_duration.dart';
import '../domain/platform_audio_quality.dart';

/// Resolves media independently of search, catalog UI and the audio engine.
/// Guest requests keep the upstream permitted-preview fallback. A membership
/// credential is never replaced with an anonymous preview after a VIP failure.
class PlatformPlaybackResolver {
  PlatformPlaybackResolver(this.api);
  final MusicPlatformApi api;
  Future<void>? _registration;

  static Map<String, dynamic> audioData(Map<String, dynamic> payload) {
    final data = payload['data'];
    return MusicPlatformApi.objectMap(
      data is List && data.isNotEmpty ? data.first : data ?? payload,
    );
  }

  static String mediaUrl(Map<String, dynamic> data) {
    final urls = [
      for (final raw in [data['url'], data['play_url']])
        if (raw is List) ...raw else raw,
    ];
    for (final candidate in urls) {
      if (candidate is! String) continue;
      final uri = Uri.tryParse(candidate.trim());
      if (uri != null &&
          uri.host.isNotEmpty &&
          {'http', 'https'}.contains(uri.scheme)) {
        return uri.toString();
      }
    }
    return '';
  }

  /// Prefer measured lossy bitrate over a native adapter's requested label.
  /// Explicit lossless labels remain meaningful when bitrate is unavailable.
  static PlatformAudioQuality? deliveredQuality(Map<String, dynamic> data) {
    final raw = num.tryParse(
      '${data['bitRate'] ?? data['bit_rate'] ?? data['bitrate'] ?? ''}',
    );
    final bitrate = raw == null
        ? null
        : raw < 1000
        ? raw * 1000
        : raw;
    if (bitrate != null && bitrate > 0 && bitrate <= 400000) {
      return bitrate > 220000
          ? PlatformAudioQuality.high
          : PlatformAudioQuality.standard;
    }
    return PlatformAudioQuality.fromCode(data['quality']);
  }

  bool _sameAccount(PlatformSession? expected) =>
      api.session?.userId == expected?.userId &&
      api.session?.token == expected?.token;

  Future<void> _register() =>
      _registration ??= api.registerDevice().whenComplete(() {
        _registration = null;
      });

  Future<Track> resolve(
    Track track, {
    Future<void>? abortTrigger,
    PlatformAudioQuality quality = PlatformAudioQuality.standard,
    bool requireRequestedQuality = false,
  }) async {
    final identity = api.session;
    final abort = Completer<void>();
    var timedOut = false;
    final timer = Timer(const Duration(seconds: 40), () {
      timedOut = true;
      if (!abort.isCompleted) abort.complete();
    });
    if (abortTrigger != null) {
      unawaited(
        abortTrigger.then((_) {
          if (!abort.isCompleted) abort.complete();
        }),
      );
    }
    var registered = false;
    var guestLoginRequired = false;
    final query = <String, String>{
      'hash': track.id.substring('kugou_'.length).toLowerCase(),
      'quality': quality.code,
      // Room and catalogue recordings must use the same album audio identity.
      if ((int.tryParse(track.platformSongId) ?? 0) > 0)
        'album_audio_id': track.platformSongId,
    };

    Future<Map<String, dynamic>> request(
      String path, {
      bool preview = false,
    }) async {
      if (!_sameAccount(identity)) {
        throw const MusicPlatformException('账号已变化，请重新选择歌曲');
      }
      if (abort.isCompleted) throw http.RequestAbortedException();
      final payload = await api.get(
        path,
        query: {...query, if (preview) 'free_part': '1'},
        allowBusinessError: true,
        abortTrigger: abort.future,
        expectedSession: identity,
      );
      if (!_sameAccount(identity)) {
        throw const MusicPlatformException('账号已变化，请重新选择歌曲');
      }
      return payload;
    }

    Future<Map<String, dynamic>> load(
      String path, {
      bool preview = false,
    }) async {
      var payload = await request(path, preview: preview);
      String codeOf(Map<String, dynamic> value) {
        final data = audioData(value);
        return '${data['errcode'] ?? data['error_code'] ?? data['err_code'] ?? value['errcode'] ?? value['error_code'] ?? value['err_code'] ?? ''}';
      }

      final error = codeOf(payload);
      if (error == '20028' && !registered) {
        registered = true;
        await _register();
        payload = await request(path, preview: preview);
      }
      if (identity == null && {'20017', '20018'}.contains(codeOf(payload))) {
        guestLoginRequired = true;
      }
      final data = audioData(payload);
      if (kugouPlaybackDiagnosticsEnabled) {
        final failure = data['fail_process'];
        traceKugouPlayback(
          'reply track=${track.id.hashCode} path=$path tier=${query['quality']} '
          'vip=${identity?.vipToken.isNotEmpty == true} '
          'standardVip=${identity?.kugouStandardVipToken.isNotEmpty == true} '
          'albumIdSent=${query.containsKey('album_audio_id')} '
          'hasAudio=${mediaUrl(data).isNotEmpty} durationMs=${PlatformTrackDuration.fromFields(data)?.inMilliseconds} '
          'explicitTrial=$preview upstreamTrial=${data['freeTrialInfo'] is Map || '${data['is_free_part'] ?? data['isFreePart']}' == '1' || data['isFreePart'] == true} '
          'requiresPurchase=${failure is List && failure.contains('buy')} '
          'permitted=${data['priv_status']?.toString() == '1'}',
        );
      }
      return data;
    }

    bool isTrial(Map<String, dynamic> data) {
      final fail = data['fail_process'];
      final length = PlatformTrackDuration.fromFields(data);
      final size =
          int.tryParse('${data['fileSize'] ?? data['file_size'] ?? 0}') ?? 0;
      return (fail is List && fail.contains('buy')) ||
          data['freeTrialInfo'] is Map ||
          '${data['is_free_part'] ?? data['isFreePart']}' == '1' ||
          data['isFreePart'] == true ||
          (length != null &&
              (identity == null
                  ? length + const Duration(seconds: 5) < track.duration
                  : track.duration >= const Duration(seconds: 45) &&
                        length + const Duration(seconds: 12) < track.duration &&
                        length.inMilliseconds * 5 <
                            track.duration.inMilliseconds * 4)) ||
          (size > 0 && size < 200 * 1024);
    }

    Track resolved(Map<String, dynamic> data, {bool preview = false}) {
      final isPreview = preview || isTrial(data);
      if (requireRequestedQuality) {
        if (isPreview) {
          throw const MusicPlatformException('需要会员／相应权限');
        }
        // Some native adapters stamp the requested tier into `quality` when
        // upstream omits it. A supplied measured bitrate must take precedence
        // for lossy sources; otherwise a 320kbps stream can claim 128 success.
        final delivered = deliveredQuality(data);
        if (delivered == null) {
          throw const MusicPlatformException('平台未确认所选音质，已保留原音源');
        }
        if (delivered != quality) {
          throw const MusicPlatformException('平台暂未提供所选音质，已保留原音源');
        }
      }
      final length = PlatformTrackDuration.fromFields(data);
      if (kugouPlaybackDiagnosticsEnabled) {
        traceKugouPlayback(
          'chosen track=${track.id.hashCode} tier=${deliveredQuality(data)?.code} '
          'catalogMs=${track.duration.inMilliseconds} reportedMs=${length?.inMilliseconds} '
          'preview=$isPreview',
        );
      }
      final reportedHash = '${data['hash'] ?? data['FileHash'] ?? ''}';
      final mediaHash = RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(reportedHash)
          ? reportedHash.toLowerCase()
          : query['hash']!;
      return track.copyWith(
        // A permitted preview's short stream length is not the song's total.
        duration: isPreview ? null : length,
        audioAsset: mediaUrl(data),
        audioAlternatives: publicAudioAlternatives(
          (data['url'] ?? data['play_url']) is List
              ? ((data['url'] ?? data['play_url']) as List)
                    .whereType<String>()
                    .where((url) => url != mediaUrl(data))
                    .toList()
              : const [],
        ),
        audioOrigin: AudioOrigin(
          AudioOrigin.kugou,
          track.id,
          mediaHash: mediaHash,
          albumRecordingId: PlatformSongIdentity.albumRecording(data),
        ),
        coverAsset: PlatformArtwork.fromPayload(data).isEmpty
            ? track.coverAsset
            : PlatformArtwork.fromPayload(data),
        playbackQuality: deliveredQuality(data)?.code ?? '',
        platformSongId: PlatformSongIdentity.fromPayload(data).isEmpty
            ? track.platformSongId
            : PlatformSongIdentity.fromPayload(data),
        isPreview: isPreview,
        availabilityMessage: isPreview ? '酷狗试听片段' : '',
      );
    }

    try {
      if (requireRequestedQuality) {
        // Metadata describes resources independently of membership. Use the
        // selected encoding's hash instead of reusing the current FLAC hash.
        final metadata = await request('/audio');
        final resources = PlatformQualityCatalog.resources(metadata);
        final hash = resources[quality];
        if (hash != null) query['hash'] = hash.toLowerCase();
      }
      final vip = identity?.vipToken.isNotEmpty == true;
      Track? permittedTrial;
      for (final tier
          in requireRequestedQuality ? [quality] : quality.fallbackChain) {
        query['quality'] = tier.code;
        if (vip) {
          final data = await load('/song/url/new');
          final fail = data['fail_process'];
          if (mediaUrl(data).isNotEmpty &&
              '${data['priv_status']}' == '1' &&
              (fail is! List || fail.isEmpty) &&
              !isTrial(data) &&
              (!requireRequestedQuality ||
                  PlatformAudioQuality.fromCode(data['quality']) == quality)) {
            return resolved(data);
          }
        }
        final data = await load('/song/url');
        final fail = data['fail_process'];
        if (requireRequestedQuality) {
          if ((fail is List && fail.contains('buy')) ||
              '${data['priv_status']}' == '0') {
            throw const MusicPlatformException('需要会员／相应权限');
          }
          final delivered = PlatformAudioQuality.fromCode(data['quality']);
          if (delivered != null && delivered != quality) {
            throw const MusicPlatformException('平台暂未提供所选音质，已保留原音源');
          }
        }
        if (mediaUrl(data).isEmpty) continue;
        if (!isTrial(data)) return resolved(data);
        if (!requireRequestedQuality) {
          permittedTrial ??= resolved(data, preview: true);
        }
      }
      // A shorter official response must not hide full audio at a lower tier.
      if (permittedTrial != null) return permittedTrial;
      if (!vip && !requireRequestedQuality) {
        // Trial availability belongs to the ordinary encoding, independent
        // of a preferred tier set by a previous authenticated account.
        if (identity == null) {
          query['quality'] = PlatformAudioQuality.standard.code;
        }
        final preview = await load('/song/url', preview: true);
        if (mediaUrl(preview).isNotEmpty) {
          return resolved(preview, preview: true);
        }
      }
      if (guestLoginRequired) {
        throw const MusicPlatformException('请登录酷狗后播放', code: '20017');
      }
      if (identity == null && registered) {
        // A device rejection says nothing about this guest's song rights.
        // Keep it retriable and separate from the login prompt.
        return track.copyWith(
          audioAsset: '',
          audioAlternatives: const [],
          isPreview: false,
          availabilityMessage: '酷狗设备暂未取得可用播放地址，请重试',
        );
      }
      return track.copyWith(
        audioAsset: '',
        audioAlternatives: const [],
        isPreview: false,
        availabilityMessage: identity == null
            ? '酷狗暂未提供游客播放或试听地址'
            : '平台暂未提供可用播放地址，请核对账号权限或稍后重试',
      );
    } on http.RequestAbortedException {
      if (timedOut) throw const MusicPlatformException('获取播放地址超时，请重试');
      rethrow;
    } finally {
      timer.cancel();
    }
  }
}
