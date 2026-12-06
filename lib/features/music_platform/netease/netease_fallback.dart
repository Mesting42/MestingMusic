import '../../../core/network/system_music_io_client.dart';
import 'netease_track_sources.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../../../core/persistence/app_preferences.dart';
import '../../../core/diagnostics/app_exit_diagnostics.dart';
import '../../../shared/models/track.dart';
import '../data/embedded_kugou_music_source.dart';
import '../data/music_platform_api.dart';
import '../domain/platform_audio_quality.dart';
import '../membership_badge_provider.dart';
import '../music_platform_providers.dart';
import '../platform_backend_providers.dart';
import '../retained_kugou_scope.dart';
import 'fallback/netease_kugou_account_source.dart';
import 'netease_music_repository.dart';
import 'netease_preview.dart';
import 'netease_playback_options.dart';
import 'netease_playback_recovery.dart';
import '../guest_catalogue.dart';
import 'together/netease_together_rights.dart';
import 'fallback/netease_fallback_source.dart';
import 'fallback/netease_public_sources.dart';
import 'fallback/netease_kuwo_source.dart';
import 'fallback/netease_audio_probe.dart';
import 'fallback/netease_source_transport.dart';
import 'fallback/lx_netease_source.dart';
import 'fallback/lx_script_engine.dart';
export 'fallback/netease_fallback_source.dart';
export 'fallback/netease_audio_probe.dart';
export 'fallback/netease_source_transport.dart';

final neteaseFallbackEnabledProvider =
    NotifierProvider<NeteaseFallbackSetting, bool>(NeteaseFallbackSetting.new);

class NeteaseFallbackSetting extends Notifier<bool> {
  static const key = 'netease_same_recording_fallback_v1';
  @override
  bool build() => ref.watch(sharedPreferencesProvider).getBool(key) ?? true;
  Future<void> setEnabled(bool value) async {
    if (!await ref.read(sharedPreferencesProvider).setBool(key, value)) {
      throw const MusicPlatformException('补源设置未保存，请重试');
    }
    state = value;
  }
}

/// Exact NetEase IDs avoid cross-platform title matching. This public service
/// is anonymous: only a song ID and requested quality leave the device.
/// Calls are serialized at >=1s intervals per the provider's published limit.
class BugpkRequestGate {
  Future<void> _tail = Future.value();
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);
  Future<Track?> run(
    Future<Track?> Function() request,
    bool Function() current,
  ) {
    final result = _tail.then((_) async {
      if (!current()) return null;
      final delay =
          const Duration(milliseconds: 1100) -
          DateTime.now().difference(_lastRequest);
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (!current()) return null;
      _lastRequest = DateTime.now();
      return request();
    });
    _tail = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }
}

class BugpkNeteaseFallback implements NeteaseExactIdSource {
  BugpkNeteaseFallback(this.client, {BugpkRequestGate? gate})
    : gate = gate ?? BugpkRequestGate();
  final http.Client client;
  final BugpkRequestGate gate;
  @override
  String get label => 'BugPk · 网易云同曲';
  @override
  Future<List<Track>> search(Track original) async => [original];
  @override
  Future<Track?> resolve(Track candidate) {
    return gate.run(
      () async {
        final id = candidate.platformSongId.isNotEmpty
            ? candidate.platformSongId
            : candidate.id.replaceFirst('netease_', '');
        final response = await client
            .get(
              Uri.https('api.bugpk.com', '/api/163_music', {
                'type': 'url',
                'id': id,
                'level': switch (candidate.playbackQuality) {
                  'flac' => 'lossless',
                  'high' => 'hires',
                  '320' => 'exhigh',
                  _ => 'standard',
                },
              }),
            )
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200) {
          throw NeteaseSourceFailure(
            'resolve_http_error',
            httpStatus: response.statusCode,
          );
        }
        final payload = MusicPlatformApi.objectMap(
          jsonDecode(utf8.decode(response.bodyBytes)),
        );
        if (payload['code'] != 200) {
          throw const NeteaseSourceFailure('provider_unavailable');
        }
        final rows = payload['data'];
        final row = MusicPlatformApi.objectMap(
          rows is List && rows.isNotEmpty ? rows.first : rows,
        );
        if ('${row['id']}' != id) {
          throw const NeteaseSourceFailure('wrong_song_id');
        }
        if (row['freeTrialInfo'] is Map) {
          throw const NeteaseSourceFailure('preview_rejected');
        }
        final supplied = Uri.tryParse('${row['url'] ?? ''}');
        if (supplied == null) return null;
        final url = await _audioUrl(supplied, id);
        if (url == null) return null;
        if (neteaseResponseIsPreview(row, candidate.duration)) {
          throw const NeteaseSourceFailure('preview_rejected');
        }
        final delivered = switch ('${row['level']}') {
          'standard' => '128',
          'higher' || 'exhigh' => '320',
          'lossless' => 'flac',
          'hires' => 'high',
          _ => '',
        };
        // Some provider responses silently downgrade. Keep the delivered tier.
        return candidate.copyWith(
          audioAsset: url.toString(),
          audioHeaders: const {},
          audioBitrate:
              int.tryParse('${row['br']}') ??
              switch ('${row['level']}') {
                'standard' => 128000,
                'higher' => 192000,
                'exhigh' => 320000,
                _ => 0,
              },
          isPreview: false,
          playbackQuality: delivered,
        );
      },
      () =>
          client is! NeteaseSourceClient ||
          !(client as NeteaseSourceClient).isClosed,
    );
  }

  /// The provider also returns official outer links. Resolve those anonymously
  /// with redirects disabled, validate every hop, and upgrade only known music
  /// CDN HTTP redirects to HTTPS. An arbitrary third-party location is rejected.
  Future<Uri?> _audioUrl(Uri uri, String songId) async {
    for (var hop = 0; hop < 3; hop++) {
      if (uri.userInfo.isNotEmpty || !{'http', 'https'}.contains(uri.scheme)) {
        throw const NeteaseSourceFailure('redirect_not_audio');
      }
      if (uri.host.endsWith('.music.126.net')) {
        return uri.replace(scheme: 'https');
      }
      if (uri.host != 'music.163.com' ||
          uri.path != '/song/media/outer/url' ||
          (uri.queryParameters['id'] ?? '').replaceFirst(
                RegExp(r'\.mp3$'),
                '',
              ) !=
              songId) {
        throw const NeteaseSourceFailure('redirect_not_audio');
      }
      final request = http.Request('GET', uri.replace(scheme: 'https'))
        ..followRedirects = false
        ..headers['Range'] = 'bytes=0-1023';
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 8));
      final location = response.headers['location'];
      await response.stream.take(1).drain<void>();
      if (![301, 302, 303, 307, 308].contains(response.statusCode) ||
          location == null) {
        throw NeteaseSourceFailure(
          'media_redirect_failed',
          httpStatus: response.statusCode,
        );
      }
      uri = uri.resolve(location);
    }
    return null;
  }
}

/// This anonymous API is owned exclusively by the fallback module. It never
/// observes either saved platform session, including a retained Kugou login.
class AnonymousKugouFallback implements NeteaseFallbackSource {
  AnonymousKugouFallback(this.source);
  final EmbeddedKugouMusicSource source;
  @override
  String get label => '酷狗公开音源';
  @override
  Future<List<Track>> search(Track original) =>
      source.search('${original.title} ${original.artist}', limit: 12);
  @override
  Future<Track?> resolve(Track candidate) async {
    final result = await source.resolveTrack(
      candidate,
      quality:
          PlatformAudioQuality.fromCode(candidate.playbackQuality) ??
          PlatformAudioQuality.high,
    );
    if (result.isPreview) throw const NeteaseSourceFailure('preview_rejected');
    return result;
  }
}

/// Preserve the existing exported adapter name; its transport now follows the
/// anonymous mobile API instead of the failing desktop HTML search page.
class AnonymousKuwoFallback extends KuwoPublicSource {
  AnonymousKuwoFallback(super.client);
}

class NeteaseFallbackDiagnostics extends ChangeNotifier {
  final List<Map<String, Object?>> _rows = [];
  bool _disposed = false;
  bool _exitHistoryRead = false;
  List<Map<String, Object?>> get rows => List.unmodifiable(_rows);
  String get json => const JsonEncoder.withIndent('  ').convert(_rows);

  Future<void> includeExitHistory() async {
    if (_exitHistoryRead || _disposed) return;
    _exitHistoryRead = true;
    for (final exit in await AppExitDiagnostics.recent()) {
      if (_disposed) return;
      _rows.add({
        'time': DateTime.fromMillisecondsSinceEpoch(
          exit.timestampMs,
          isUtc: true,
        ).toIso8601String(),
        'source': 'Android历史退出',
        'result': exit.reason,
        'exitStatus': exit.status,
        'pssKiB': exit.pssKiB,
        'rssKiB': exit.rssKiB,
        'versionUnknown': true,
        'nativeTrace': ?exit.nativeTrace?.toJson(),
      });
      if (_rows.length > 80) _rows.removeAt(0);
    }
    if (!_disposed) notifyListeners();
  }

  // Deliberately excludes URLs, song names, account IDs and exception strings.
  void record(
    String source,
    String outcome,
    int elapsedMs, {
    int bitrate = 0,
    int? candidates,
    int? matches,
    int? httpStatus,
    int? mediaBytes,
    int? mediaDurationMs,
  }) {
    if (_disposed) return;
    _rows.add({
      'time': DateTime.now().toUtc().toIso8601String(),
      'source': source,
      'result': outcome,
      'elapsedMs': elapsedMs,
      if (bitrate > 0) 'bitrate': bitrate,
      'candidates': ?candidates,
      'matches': ?matches,
      'httpStatus': ?httpStatus,
      'mediaBytes': ?mediaBytes,
      'mediaDurationMs': ?mediaDurationMs,
    });
    if (_rows.length > 80) _rows.removeAt(0);
    notifyListeners();
  }

  void clear() {
    if (_disposed) return;
    _rows.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

final neteaseFallbackDiagnosticsProvider = Provider<NeteaseFallbackDiagnostics>(
  (ref) {
    final value = NeteaseFallbackDiagnostics();
    ref.listen(neteasePlaybackOptionsProvider.select((o) => o.diagnostics), (
      _,
      enabled,
    ) {
      if (enabled) unawaited(value.includeExitHistory());
    });
    if (ref.read(neteasePlaybackOptionsProvider).diagnostics) {
      unawaited(value.includeExitHistory());
    }
    ref.onDispose(value.dispose);
    return value;
  },
);

enum NeteaseFallbackMiss { noCompleteRecording, addressUnavailable }

class NeteaseFallbackResolver {
  NeteaseFallbackResolver(
    this.sources,
    this.client, {
    this.options = const NeteasePlaybackOptions(),
    this.diagnostics,
    this.sourceTimeout = const Duration(seconds: 10),
    this.groupTimeout = const Duration(seconds: 20),
    this.orderedParallelism = 1,
    this.sourceFactories = const [],
    this.sessionCurrent,
    this.acceptQuality,
    this.roomSearch = false,
  });
  final bool roomSearch;
  final bool Function(String)? acceptQuality;
  final List<NeteaseFallbackSource> sources;
  final http.Client client;
  final NeteasePlaybackOptions options;
  final NeteaseFallbackDiagnostics? diagnostics;
  final Duration sourceTimeout, groupTimeout;
  final int orderedParallelism;
  final List<NeteaseSourceFactory> sourceFactories;
  final bool Function()? sessionCurrent;
  final Map<String, ({Track track, DateTime until})> _cache = {};
  final _verifiedMatches = <String, ({String adapter, Track recording})>{};
  bool _disposed = false;
  final _activeCancellations = <void Function()>{};

  /// Older downloads retain the source's exact recording ID. Re-read only
  /// that adapter's metadata and compare recording/performer/version/duration;
  /// never resolve or download a second audio file merely for reporting.
  Future<bool> verifySavedRecording(Track original) async {
    final origin = original.audioOrigin;
    if (_disposed || origin == null || origin.recordingId.isEmpty) return false;
    final available = [
      ...sources,
      for (final factory in sourceFactories) factory.create(client),
    ];
    for (final source in available) {
      if (source.label != origin.adapter) continue;
      try {
        final candidates = await source.search(original).timeout(sourceTimeout);
        return !_disposed &&
            sessionCurrent?.call() != false &&
            candidates.any(
              (candidate) =>
                  candidate.id == origin.recordingId &&
                  isSameNeteaseRecording(
                    original,
                    candidate,
                    allowMissingAlbum: source is NeteasePublicMetadataSource,
                    durationTolerance: recordingDurationTolerance(
                      source,
                      original,
                    ),
                  ),
            );
      } on Object {
        return false;
      }
    }
    return false;
  }

  void clearCache() {
    _cache.clear();
    _verifiedMatches.clear();
  }

  void rejectCachedUrl(Track track) {
    _cache.removeWhere(
      (_, cached) =>
          cached.track.id == track.id &&
          cached.track.audioAsset == track.audioAsset,
    );
  }

  void invalidate() {
    _disposed = true;
    for (final cancel in _activeCancellations.toList()) {
      cancel();
    }
    clearCache();
  }

  Future<Track?> resolve(
    Track original, {
    required bool Function() current,
    String? requiredQuality,
    String? onlySource,
    Set<String> excludedSources = const {},
    String? requiredRecordingId,
    Future<void>? abortTrigger,
    bool playbackReuse = false,
    bool freshAddress = false,
    void Function(NeteaseFallbackMiss)? onMiss,
  }) async {
    final clients = <NeteaseFallbackSource, NeteaseSourceClient>{};
    final cacheProbe = NeteaseSourceClient(client);
    var cancelled = false;
    for (final factory in sourceFactories) {
      final scoped = NeteaseSourceClient(client, timeout: sourceTimeout);
      clients[factory.create(scoped)] = scoped;
    }
    void cancel() {
      cancelled = true;
      cacheProbe.close();
      for (final scoped in clients.values) {
        scoped.close();
      }
    }

    _activeCancellations.add(cancel);
    if (abortTrigger != null) unawaited(abortTrigger.then((_) => cancel()));
    try {
      return await _resolve(
        original,
        current: () =>
            !_disposed &&
            !cancelled &&
            (sessionCurrent?.call() ?? true) &&
            current(),
        requiredQuality: requiredQuality,
        requiredRecordingId: requiredRecordingId,
        activeSources: [...sources, ...clients.keys]
            .where(
              (source) =>
                  !excludedSources.contains(source.label) &&
                  (onlySource == null || source.label == onlySource),
            )
            .toList(),
        clients: clients,
        cacheProbeClient: cacheProbe,
        playbackReuse: playbackReuse,
        freshAddress: freshAddress,
        onMiss: onMiss,
      );
    } finally {
      _activeCancellations.remove(cancel);
      cancel();
    }
  }

  Future<Track?> _resolve(
    Track original, {
    required bool Function() current,
    required List<NeteaseFallbackSource> activeSources,
    required Map<NeteaseFallbackSource, NeteaseSourceClient> clients,
    required http.Client cacheProbeClient,
    required bool playbackReuse,
    required bool freshAddress,
    required void Function(NeteaseFallbackMiss)? onMiss,
    String? requiredQuality,
    String? requiredRecordingId,
  }) async {
    // Matching the recording is independent of which providers remain eligible
    // during this playback attempt. URL entries still include the source set.
    final recordingKey =
        '${original.id}|${original.title}|${original.artist}|${original.album}|${original.duration.inMilliseconds}|${original.playbackQuality}|$requiredQuality';
    final key =
        '$recordingKey|$requiredRecordingId|${activeSources.map((s) => s.label).join(',')}';
    final cached = options.cache && !freshAddress ? _cache[key] : null;
    if (cached != null && cached.until.isAfter(DateTime.now()) && current()) {
      try {
        if ((await inspectNeteaseAudio(
              cacheProbeClient,
              cached.track.audioAsset,
              headers: cached.track.audioHeaders,
              expectedDuration: original.duration,
              requireLossless: {
                'flac',
                'high',
              }.contains(cached.track.playbackQuality),
            )).playable &&
            current()) {
          return cached.track;
        }
      } catch (_) {
        /* Expired CDN URLs are resolved again, never replayed. */
      }
      _cache.remove(key);
    }
    if (!current()) return null;
    final groupWatch = Stopwatch()..start();
    final checkedRecordings = <String, Track>{};
    var addressUnavailable = false;
    Future<Track?> attempt(
      NeteaseFallbackSource source, {
      bool terminal = false,
      Track? remembered,
    }) async {
      if (!current() ||
          (!roomSearch && !terminal && groupWatch.elapsed >= groupTimeout)) {
        return null;
      }
      final watch = Stopwatch()..start();
      var alive = true;
      var outcome = 'no_complete_stream';
      int? candidateCount, matchCount;
      NeteaseAudioProbe? media;
      bool valid() =>
          alive &&
          current() &&
          (roomSearch || terminal || groupWatch.elapsed < groupTimeout);
      Future<Track?> work() async {
        final seen = <String>{};
        Stream<Track> matchingCandidates() async* {
          // Use the complete provider-specific recording descriptor. Some
          // adapters require more than its ID to request a new URL.
          if (remembered != null &&
              (requiredRecordingId == null ||
                  remembered.id == requiredRecordingId) &&
              valid()) {
            seen.add(remembered.id);
            yield remembered;
          }
          for (var pass = 0; pass < 2; pass++) {
            if (!valid()) return;
            if (pass == 1 && source is! NeteaseAlternativeSearchSource) return;
            final candidates = pass == 0
                ? await source.search(original)
                : await (source as NeteaseAlternativeSearchSource)
                      .searchAlternative(original);
            if (!valid()) return;
            candidateCount = (candidateCount ?? 0) + candidates.length;
            final matched = candidates
                .where(
                  (c) =>
                      source is NeteaseExactIdSource ||
                      isSameNeteaseRecording(
                        original,
                        c,
                        allowMissingAlbum:
                            source is NeteasePublicMetadataSource,
                        durationTolerance: recordingDurationTolerance(
                          source,
                          original,
                        ),
                      ),
                )
                .where(
                  (candidate) =>
                      (requiredRecordingId == null ||
                          candidate.id == requiredRecordingId) &&
                      seen.add(candidate.id),
                )
                .toList();
            matchCount = (matchCount ?? 0) + matched.length;
            if (matchCount == 0) {
              outcome = candidateCount == 0
                  ? 'no_search_results'
                  : 'recording_mismatch';
            }
            for (final candidate in matched) {
              yield candidate;
            }
          }
        }

        final matches = matchingCandidates();
        await for (final candidate in roomSearch ? matches : matches.take(2)) {
          if (!valid()) return null;
          final wanted =
              requiredQuality ??
              (!terminal &&
                      options.strategy ==
                          NeteaseSourceStrategy.highestQuality &&
                      options.lossless
                  ? 'flac'
                  : original.playbackQuality);
          for (final requestQuality in {
            options.lossless
                ? wanted
                : ({'flac', 'high'}.contains(wanted) ? '320' : wanted),
            if (roomSearch && requiredQuality == null) '128',
          }) {
            Track? resolved;
            try {
              resolved = await source.resolve(
                candidate.copyWith(
                  // A new provider must establish its own media requirements;
                  // history may still carry a previous provider's header/bitrate.
                  audioHeaders: const {},
                  audioBitrate: 0,
                  playbackQuality: requestQuality,
                ),
              );
            } on NeteaseSourceFailure catch (error) {
              if (error.httpStatus != null ||
                  !_definitiveRecordingMiss(error.reason)) {
                addressUnavailable = true;
              }
              outcome = error.reason;
              // One removed/preview candidate must not suppress another matched
              // recording. All candidates still share the same time/I/O budget.
              continue;
            }
            if (!valid()) return null;
            if (resolved == null) {
              addressUnavailable = true;
              outcome = 'no_complete_stream';
              continue;
            }
            if (resolved.isPreview) {
              outcome = 'preview_rejected';
              continue;
            }
            if (source is! AccountKugouFallback &&
                requiredQuality != null &&
                resolved.playbackQuality.isNotEmpty &&
                resolved.playbackQuality != requiredQuality) {
              outcome = 'requested_quality_unavailable';
              continue;
            }
            var bitrate = resolved.audioBitrate > 0
                ? resolved.audioBitrate
                : (int.tryParse(resolved.playbackQuality) ?? 0) * 1000;
            final address = roomSearch
                ? _roomAudioAddress(resolved.audioAsset)
                : resolved.audioAsset;
            media = await inspectNeteaseAudio(
              clients[source] ?? client,
              address,
              headers: resolved.audioHeaders,
              requireLossless: {
                'flac',
                'high',
              }.contains(resolved.playbackQuality),
              minimumBytes: original.duration.inSeconds > 60 && bitrate > 0
                  ? (original.duration.inSeconds * bitrate / 8 * .4).round()
                  : 0,
              expectedDuration: original.duration,
              prefixBytes: source is LxNeteaseSource ? 64 * 1024 : 1024,
            );
            if (!media!.playable) {
              outcome = media!.reason;
              if (!_definitiveRecordingMiss(outcome)) {
                addressUnavailable = true;
              }
              continue;
            }
            if (source is LxNeteaseSource) {
              final measuredDuration =
                  media!.duration ??
                  (media!.bitrate > 0 && media!.totalBytes != null
                      ? Duration(
                          milliseconds:
                              (media!.totalBytes! * 8000 / media!.bitrate)
                                  .round(),
                        )
                      : null);
              if (measuredDuration == null ||
                  original.duration <= Duration.zero) {
                outcome = 'media_duration_unknown';
                addressUnavailable = true;
                continue;
              }
              final tolerance = Duration(
                milliseconds: (original.duration.inMilliseconds * .015)
                    .round()
                    .clamp(3000, 5000),
              );
              if ((measuredDuration - original.duration).abs() > tolerance) {
                outcome = 'recording_duration_mismatch';
                continue;
              }
            }
            if (source is AccountKugouFallback || source is LxNeteaseSource) {
              // Account adapters may echo the requested tier. Measured MP3
              // frames and FLAC STREAMINFO, rather than that label, own the badge.
              bitrate = media!.bitrate > 0
                  ? media!.bitrate
                  : resolved.audioBitrate;
            } else if (bitrate == 0) {
              bitrate = media!.bitrate;
            }
            final delivered =
                (source is AccountKugouFallback || source is LxNeteaseSource) &&
                    media!.format == 'flac'
                ? (media!.hiRes ? 'high' : 'flac')
                : source is AccountKugouFallback || source is LxNeteaseSource
                ? (media!.bitrate > 0
                      ? (media!.bitrate > 220000 ? '320' : '128')
                      : '')
                : resolved.playbackQuality.isNotEmpty
                ? resolved.playbackQuality
                : media!.format == 'mp3' && bitrate > 0 && bitrate <= 400000
                ? (bitrate > 220000 ? '320' : '128')
                : '';
            if ((requiredQuality != null && delivered != requiredQuality) ||
                acceptQuality?.call(delivered) == false) {
              outcome = 'requested_quality_unavailable';
              continue;
            }
            if (options.minimumBitrate > 0 &&
                !{'flac', 'high'}.contains(delivered) &&
                bitrate < options.minimumBitrate) {
              if (bitrate == 0) addressUnavailable = true;
              outcome = bitrate == 0
                  ? 'bitrate_unknown'
                  : 'below_minimum_bitrate';
              continue;
            }
            if (media!.totalBytes != null &&
                original.duration.inSeconds > 90 &&
                bitrate > 0 &&
                !{'flac', 'high'}.contains(delivered) &&
                media!.totalBytes! <
                    original.duration.inSeconds * bitrate / 8 * .4) {
              outcome = 'media_too_short';
              continue;
            }
            if (!valid()) return null;
            checkedRecordings[source.label] = candidate;
            return original.copyWith(
              audioAsset: address,
              audioOrigin: AudioOrigin(source.label, candidate.id),
              audioHeaders: publicAudioHeaders(resolved.audioHeaders),
              audioBitrate: bitrate,
              isPreview: false,
              playbackQuality: delivered,
              availabilityMessage: '备用音源 · ${source.label}',
            );
          }
        }
        return null;
      }

      try {
        final result = await work().timeout(sourceTimeout);
        if (options.diagnostics && current()) {
          diagnostics?.record(
            source.label,
            result == null ? outcome : 'ready',
            watch.elapsedMilliseconds,
            bitrate: result?.audioBitrate ?? 0,
            candidates: candidateCount,
            matches: matchCount,
            mediaBytes: media?.totalBytes,
            mediaDurationMs: media?.duration?.inMilliseconds,
          );
        }
        return result;
      } catch (error) {
        if (error is! NeteaseSourceFailure ||
            error.httpStatus != null ||
            !_definitiveRecordingMiss(error.reason)) {
          addressUnavailable = true;
        }
        if (options.diagnostics && current()) {
          diagnostics?.record(
            source.label,
            error is NeteaseSourceFailure
                ? error.reason
                : error is TimeoutException
                ? 'request_timed_out'
                : error is http.RequestAbortedException
                ? 'request_cancelled_or_timed_out'
                : error is FormatException
                ? 'response_invalid'
                : 'request_failed',
            watch.elapsedMilliseconds,
            candidates: candidateCount,
            matches: matchCount,
            httpStatus: error is NeteaseSourceFailure ? error.httpStatus : null,
          );
        }
        return null;
      } finally {
        alive = false;
        clients[source]?.close();
      }
    }

    final match = freshAddress && playbackReuse && options.cache
        ? _verifiedMatches[recordingKey]
        : null;
    Track? rememberedFor(NeteaseFallbackSource source) =>
        match?.adapter == source.label ? match?.recording : null;
    Track? accountResult;
    for (final source in activeSources.whereType<AccountKugouFallback>()) {
      accountResult = await attempt(source, remembered: rememberedFor(source));
      if (accountResult != null || !current()) break;
    }
    if (!current()) return null;
    final newer = activeSources
        .where((s) => s is! BugpkNeteaseFallback && s is! AccountKugouFallback)
        .toList();
    Track? result = accountResult;
    if (result == null && roomSearch) {
      // The explicit source has already had first refusal. Let the automatic
      // repair use the first complete stream without waiting for slower peers.
      final ready = Completer<Track?>();
      var next = 0;
      var remaining = 2;
      Future<void> find() async {
        try {
          while (current() && !ready.isCompleted && next < newer.length) {
            final source = newer[next++];
            final recording = await attempt(
              source,
              remembered: rememberedFor(source),
            );
            if (recording != null && !ready.isCompleted) {
              ready.complete(recording);
            }
          }
        } finally {
          // Report an empty search only after both workers have finished and
          // neither already produced a playable recording.
          if (--remaining == 0 && !ready.isCompleted) ready.complete(null);
        }
      }

      unawaited(find());
      unawaited(find());
      result = await ready.future;
    } else if (result == null &&
        options.strategy == NeteaseSourceStrategy.ordered) {
      for (
        var index = 0;
        index < newer.length;
        index += orderedParallelism.clamp(1, 2)
      ) {
        final batch = newer.skip(index).take(orderedParallelism.clamp(1, 2));
        final attempts = batch
            .map((source) => attempt(source, remembered: rememberedFor(source)))
            .toList();
        for (final pending in attempts) {
          result = await pending;
          if (result != null || !current()) break;
        }
        if (result != null || !current()) break;
      }
    } else if (result == null) {
      // At most two metadata/media probes at once. BugPk is a separate final
      // stage, so a high bitrate there cannot override a working new source.
      var cursor = 0;
      final ready = <Track>[];
      Future<void> worker() async {
        while (cursor < newer.length &&
            current() &&
            (roomSearch || groupWatch.elapsed < groupTimeout)) {
          final source = newer[cursor++];
          final found = await attempt(
            source,
            remembered: rememberedFor(source),
          );
          if (found != null) ready.add(found);
        }
      }

      await Future.wait([worker(), worker()]);
      int rank(Track track) => switch (track.playbackQuality) {
        'high' => 20000000,
        'flac' => 10000000,
        _ => track.audioBitrate,
      };
      ready.sort((a, b) => rank(b).compareTo(rank(a)));
      result = ready.firstOrNull;
    }
    if (!current()) return null;
    if (result == null) {
      for (final source in activeSources.whereType<BugpkNeteaseFallback>()) {
        result = await attempt(source, terminal: true);
        if (result != null || !current()) break;
      }
    }
    if (!current()) return null;
    if (result != null && options.cache) {
      final adapter = result.audioOrigin?.adapter;
      final recording = checkedRecordings[adapter];
      if (playbackReuse && adapter != null && recording != null) {
        _verifiedMatches.remove(recordingKey);
        if (_verifiedMatches.length >= 64) {
          _verifiedMatches.remove(_verifiedMatches.keys.first);
        }
        _verifiedMatches[recordingKey] = (
          adapter: adapter,
          recording: recording,
        );
      }
      if (_cache.length >= 32) _cache.remove(_cache.keys.first);
      _cache[key] = (
        track: result,
        until: DateTime.now().add(const Duration(seconds: 45)),
      );
    }
    if (result == null) {
      // Deadline exits can leave sources unqueried. A partial search cannot
      // confirm that this recording is missing from every allowed source.
      onMiss?.call(
        addressUnavailable ||
                (!roomSearch && groupWatch.elapsed >= groupTimeout)
            ? NeteaseFallbackMiss.addressUnavailable
            : NeteaseFallbackMiss.noCompleteRecording,
      );
    }
    return result;
  }
}

// An address, a decoder error or a transient HTTP failure cannot establish
// that the recording is absent. Only explicit match/length/tier evidence can.
bool _definitiveRecordingMiss(String reason) => const {
  'preview_rejected',
  'media_duration_too_short',
  'media_too_short',
  'wrong_song_id',
  'requested_quality_unavailable',
}.contains(reason);

String _roomAudioAddress(String address) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return address;
  final uri = Uri.tryParse(address);
  if (uri == null || uri.scheme != 'http' || (uri.hasPort && uri.port != 80)) {
    return address;
  }
  final host = uri.host.toLowerCase();
  if (const [
    'kugou.com',
    'stream.tencentmusic.com',
  ].any((domain) => host == domain || host.endsWith('.$domain'))) {
    return address;
  }
  // The Android release player rejects other cleartext origins. Probe the
  // exact TLS address handed to the player, preserving its path and query.
  return uri.replace(scheme: 'https', port: 443).toString();
}

final neteaseFallbackResolverProvider = Provider<NeteaseFallbackResolver>(
  (ref) => _makeFallbackResolver(ref),
);
NeteaseFallbackResolver _makeFallbackResolver(
  Ref ref, {
  bool room = false,
  bool limited = false,
}) {
  final client = SystemMusicIoClient();
  // A session epoch owns its own anonymous caches, even though no credential
  // is sent to these adapters. Account switches dispose all pending I/O.
  ref.watch(
    platformAccountProvider.select((a) => (a.value?.ownerId, a.value?.token)),
  );
  final options = ref.watch(neteasePlaybackOptionsProvider);
  ref.onDispose(client.close);
  final server = ref.watch(musicServerProvider);
  final bugpkGate = BugpkRequestGate();
  final lxPool = productionLxEnginePool;
  final account = room && limited
      ? null
      : ref.watch(retainedKugouScopeProvider);
  final resolver = NeteaseFallbackResolver(
    const [],
    client,
    sessionCurrent: () =>
        ref.mounted &&
        ((room && limited) ||
            identical(ref.read(retainedKugouScopeProvider), account)),
    sourceFactories: [
      if (account != null)
        NeteaseSourceFactory(
          (scoped) => AccountKugouFallback(
            EmbeddedKugouMusicSource(
              scoped,
              MusicPlatformApi(
                server: server,
                client: scoped,
                sessionCurrent: () =>
                    account.current &&
                    ref.mounted &&
                    identical(ref.read(retainedKugouScopeProvider), account),
              )..session = account.owner,
            ),
            current: () =>
                account.current &&
                ref.mounted &&
                identical(ref.read(retainedKugouScopeProvider), account),
          ),
        ),
      if (options.enabledSources.contains(NeteasePublicSource.kugou))
        NeteaseSourceFactory(
          (scoped) => AnonymousKugouFallback(
            EmbeddedKugouMusicSource(
              scoped,
              MusicPlatformApi(server: server, client: scoped),
            ),
          ),
        ),
      if (options.enabledSources.contains(NeteasePublicSource.kuwo))
        NeteaseSourceFactory(AnonymousKuwoFallback.new),
      if (options.enabledSources.contains(NeteasePublicSource.bilibili))
        NeteaseSourceFactory(BilibiliAudioSource.new),
      if (options.enabledSources.contains(NeteasePublicSource.bilivideo))
        NeteaseSourceFactory(BilibiliVideoSource.new),
      for (final source
          in options.enabledSources.toList()
            ..sort((a, b) => a.index.compareTo(b.index)))
        if (source.lx != null)
          NeteaseSourceFactory(
            (scoped) => LxNeteaseSource(source.lx!, scoped, pool: lxPool),
          ),
      NeteaseSourceFactory(
        (scoped) => BugpkNeteaseFallback(scoped, gate: bugpkGate),
      ),
    ],
    options: room ? options.copyWith(minimumBitrate: 0) : options,
    // More adapters need a fair, bounded opportunity. Probe pairs preserve
    // source preference order while keeping only two workers active.
    orderedParallelism: 2,
    sourceTimeout: room
        ? const Duration(seconds: 12)
        : const Duration(seconds: 10),
    roomSearch: room,
    groupTimeout: const Duration(seconds: 90),
    diagnostics: ref.watch(neteaseFallbackDiagnosticsProvider),
  );
  ref.onDispose(resolver.invalidate);
  return resolver;
}

/// Separate lifetimes prevent member URLs or a solo source override from
/// becoming a cached URL used under the room's common permissions.
final neteaseTogetherPublicFallbackProvider = Provider<NeteaseFallbackResolver>(
  (ref) => _makeFallbackResolver(ref, room: true, limited: true),
);
final _neteaseTogetherMemberFallbackProvider =
    Provider<NeteaseFallbackResolver>(
      (ref) => _makeFallbackResolver(ref, room: true),
    );

void rejectNeteaseRoomAddress(WidgetRef ref, Track track) {
  ref
      .read(
        ref.read(neteaseTogetherLimitedProvider)
            ? neteaseTogetherPublicFallbackProvider
            : _neteaseTogetherMemberFallbackProvider,
      )
      .rejectCachedUrl(track);
}

NeteaseTrackSource? _roomSourceOf(Track track) {
  if (track.audioOrigin?.isNetease == true) return NeteaseTrackSource.official;
  final adapter = track.audioOrigin?.adapter;
  if (adapter == null) return null;
  return NeteaseTrackSource.values
      .where((source) => source.adapter == adapter)
      .firstOrNull;
}

/// Called by playback, warmup and the source picker. The picker probes only
/// its displayed adapter, so a trial or a rescue from another source cannot
/// make a row appear selectable.
Future<Track> resolveNeteaseRoomPlayback(
  WidgetRef ref,
  Track track,
  PlatformAudioQuality quality, {
  required bool limited,
  bool strict = false,
  NeteaseTrackSource preferredSource = NeteaseTrackSource.automatic,
  NeteaseTrackSource? onlySource,
  Set<String> excluded = const {},
  bool allowPreview = true,
  bool freshAddress = false,
  required bool Function() current,
  required Future<void> abort,
}) async {
  if (Uri.tryParse(
        track.lyricsAsset,
      )?.queryParameters.containsKey('cloudUid') ==
      true) {
    throw const MusicPlatformException(
      '这首云盘歌曲仅供上传账号播放，请换一首歌',
      code: 'together_private_recording',
    );
  }
  if (strict && limited && !togetherFreeQuality(quality)) {
    throw const MusicPlatformException('一起听房间当前按非会员音质播放');
  }
  final preferred = limited ? togetherCappedQuality(quality) : quality;
  final guest = ref.read(guestNeteaseRepositoryProvider);
  final music = limited ? guest : ref.read(neteaseMusicRepositoryProvider);
  final fallback = ref.read(
    limited
        ? neteaseTogetherPublicFallbackProvider
        : _neteaseTogetherMemberFallbackProvider,
  );
  final original = await guest.playbackCatalog(
    track.copyWith(
      audioAsset: '',
      audioAlternatives: const [],
      audioHeaders: const {},
      audioBitrate: 0,
      clearAudioOrigin: true,
    ),
    abortTrigger: abort,
  );
  bool pending = !current();
  Track? trial;

  Future<Track?> official() async {
    if (!current() || excluded.contains(AudioOrigin.netease)) return null;
    try {
      final result = await music
          .resolveRoomOfficial(
            original,
            preferred,
            limited: limited,
            strict: strict,
            current: current,
            abortTrigger: abort,
          )
          .timeout(const Duration(seconds: 9));
      pending |= result.pending;
      trial = result.preview;
      final song = result.full;
      if (song == null || !current()) return null;
      if (song.audioOrigin?.encoding == AudioOrigin.av3a) return song;
      final expected = original.duration;
      final media = await inspectNeteaseAudio(
        fallback.client,
        song.audioAsset,
        headers: song.audioHeaders,
        expectedDuration: expected > Duration.zero ? expected : null,
        minimumBytes: expected.inSeconds > 90 && song.audioBitrate > 0
            ? (expected.inSeconds * song.audioBitrate / 8 * .4).floor()
            : 0,
        prefixBytes: 64 * 1024,
        abortTrigger: abort,
      ).timeout(const Duration(seconds: 6));
      if (media.playable && current()) return song;
      if (!_definitiveRecordingMiss(media.reason)) pending = true;
    } on Object {
      pending = true;
    }
    return null;
  }

  final skipped = {...excluded};
  Future<Track?> alternatives({String? only}) => fallback.resolve(
    original.copyWith(playbackQuality: preferred.code),
    current: current,
    abortTrigger: abort,
    requiredQuality: strict ? preferred.code : null,
    onlySource: only,
    excludedSources: skipped,
    playbackReuse: true,
    freshAddress: freshAddress,
    onMiss: (result) {
      pending |= result == NeteaseFallbackMiss.addressUnavailable;
    },
  );

  Track? ready;
  final priority = (onlySource ?? preferredSource).adapter;
  if (priority != null && !skipped.contains(priority)) {
    ready = await alternatives(only: priority);
    skipped.add(priority);
  }
  if (ready == null &&
      (onlySource == null || onlySource == NeteaseTrackSource.official)) {
    ready = await official();
  }
  if (ready == null && onlySource == null && current()) {
    ready = await alternatives();
  }
  if (!current()) {
    throw const MusicPlatformException(
      '一起听房间或播放请求已变化',
      code: 'together_playback_cancelled',
    );
  }
  if (ready != null) return ready;
  if (!pending &&
      !strict &&
      onlySource == null &&
      allowPreview &&
      excluded.isEmpty &&
      trial != null) {
    return trial!.copyWith(availabilityMessage: '网易云官方试听 · 完整音源均不可用');
  }
  throw MusicPlatformException(
    pending ? '还有同曲音源暂时无法确认，请重试或在房间内选择音源' : '未找到同一录音的完整音源，可在房间内重新检测',
    code: pending ? 'together_check_pending' : 'together_no_complete_recording',
  );
}

/// A newer explicit selection cancels the previous playback lookup, including
/// its HTTP requests. Downloads call the resolver independently and keep their
/// own scope, so playback cancellation cannot abort a user's download queue.
class NeteasePlaybackRequests {
  int _epoch = 0;
  Completer<void>? _pending;
  ({int epoch, Future<void> abort}) begin() {
    cancel();
    _pending = Completer<void>();
    return (epoch: _epoch, abort: _pending!.future);
  }

  bool current(int epoch) => epoch == _epoch && _pending != null;
  void finish(int epoch) {
    if (current(epoch)) cancel();
  }

  void cancel() {
    ++_epoch;
    if (_pending?.isCompleted == false) _pending!.complete();
    _pending = null;
  }
}

final neteasePlaybackRequestsProvider = Provider<NeteasePlaybackRequests>((
  ref,
) {
  final requests = NeteasePlaybackRequests();
  ref.onDispose(requests.cancel);
  return requests;
});

Future<Track> resolveNeteasePlayback(
  WidgetRef ref,
  Track track,
  PlatformAudioQuality quality, {
  bool requireQuality = false,
  bool officialPreparation = false,
  bool speculative = false,
  bool Function()? ownerCurrent,
  Track? refreshSource,
  Set<String> excludedPlaybackAdapters = const {},
  bool joinedRoom = false,
  NeteaseTrackSource roomSource = NeteaseTrackSource.automatic,
  bool allowRoomPreview = true,
}) async {
  final music = ref.read(neteaseMusicRepositoryProvider);
  final credential = music.credential;
  // Room warmup can overlap a foreground retry. Each speculative read owns
  // its own abort signal and is also scoped by the queue cache's current check.
  final requests = speculative
      ? NeteasePlaybackRequests()
      : ref.read(neteasePlaybackRequestsProvider);
  final request = requests.begin();
  final limited = ref.read(neteaseTogetherLimitedProvider);
  bool current() =>
      ref.context.mounted &&
      ownerCurrent?.call() != false &&
      requests.current(request.epoch) &&
      ref.read(neteaseTogetherLimitedProvider) == limited &&
      ref.read(usesNeteaseProvider) &&
      ref.read(neteaseMusicRepositoryProvider).credential == credential;
  try {
    if (!current()) throw const MusicPlatformException('播放请求已取消或账号已变化');
    if (limited || joinedRoom) {
      return await resolveNeteaseRoomPlayback(
        ref,
        track,
        quality,
        limited: limited,
        strict: requireQuality,
        preferredSource: roomSource,
        onlySource: refreshSource == null ? null : _roomSourceOf(refreshSource),
        excluded: excludedPlaybackAdapters,
        allowPreview: allowRoomPreview,
        freshAddress: refreshSource != null,
        current: current,
        abort: request.abort,
      );
    }
    final prefersOfficial = ref.read(neteasePrefersOfficialPlaybackProvider);
    final selected = ref
        .read(neteaseTrackSourcesProvider)
        .forPlayback(track.id, officialByDefault: prefersOfficial);
    final auto = selected == NeteaseTrackSource.automatic;
    if (officialPreparation && selected.adapter != null) {
      throw const MusicPlatformException('已指定其他音源');
    }
    if (prefersOfficial && selected == NeteaseTrackSource.official) {
      // The official response determines playback. The catalogue duration
      // lookup and public range probe exist to compare alternate recordings.
      final official = await music.resolve(
        track,
        quality,
        requireQuality: requireQuality,
        abortTrigger: request.abort,
      );
      if (!current()) throw const MusicPlatformException('播放请求已取消或账号已变化');
      return official;
    }

    final fallback = ref.read(neteaseFallbackResolverProvider);
    final allowFallback =
        !prefersOfficial &&
        !officialPreparation &&
        ref.read(neteaseFallbackEnabledProvider);
    final exclusions = {...excludedPlaybackAdapters};
    Future<Track> resolve() async {
      if (refreshSource != null) {
        final candidate = await refreshNeteasePlaybackAddress(
          music: music,
          fallback: fallback,
          track: track,
          failed: refreshSource,
          quality: quality,
          requireQuality: requireQuality,
          current: current,
          abortTrigger: request.abort,
        );
        if (candidate == null) {
          throw const MusicPlatformException(
            '该音源暂时未返回新的播放地址',
            code: 'source_address',
          );
        }
        return candidate;
      }
      return resolveNeteaseTrack(
        music: music,
        fallback: fallback,
        allowFallback: allowFallback,
        current: current,
        track: track,
        quality: quality,
        requireQuality: requireQuality,
        selectedSource: selected,
        fallbackOnSelectedFailure: auto,
        excludedPlaybackAdapters: exclusions,
        abortTrigger: request.abort,
      );
    }

    var resolved = await resolve();
    if (resolved.audioOrigin?.isKugou == true) {
      final retained = ref.read(retainedKugouMutationProvider);
      final owner = retained.known
          ? retained.session
          : await ref.read(savedKugouSessionProvider.future);
      if (!current()) throw const MusicPlatformException('账号已变化，请重新选择歌曲');
      if (owner == null) {
        if (auto && allowFallback && refreshSource == null) {
          // Keep the source-account policy, but let an automatic selection
          // continue to the other sources the current account can use.
          exclusions.addAll({
            AudioOrigin.kugou,
            NeteaseTrackSource.accountKugou.adapter!,
            NeteaseTrackSource.kugou.adapter!,
          });
          resolved = await resolve();
        } else {
          throw const MusicPlatformException(
            '请先登录酷狗账号，此资源可能需要会员权限',
            code: 'source_login_kugou',
          );
        }
      }
    }
    if (!current()) throw const MusicPlatformException('播放请求已取消或账号已变化');
    return resolved;
  } finally {
    requests.finish(request.epoch);
  }
}

/// Renew only the failed recording at the same source. Provider-specific
/// recording data is retained by the resolver, separately from expiring URLs.
Future<Track?> refreshNeteasePlaybackAddress({
  required NeteaseMusicRepository music,
  required NeteaseFallbackResolver fallback,
  required Track track,
  required Track failed,
  required PlatformAudioQuality quality,
  required bool requireQuality,
  required bool Function() current,
  Future<void>? abortTrigger,
}) async {
  final origin = failed.audioOrigin;
  if (origin == null || !current()) return null;
  if (origin.isNetease) {
    return resolveNeteaseTrack(
      music: music,
      fallback: fallback,
      allowFallback: false,
      current: current,
      track: track,
      quality: quality,
      requireQuality: requireQuality,
      abortTrigger: abortTrigger,
    );
  }
  final original = await music.playbackCatalog(
    track,
    abortTrigger: abortTrigger,
  );
  if (!current()) return null;
  return fallback.resolve(
    original.copyWith(playbackQuality: quality.code),
    current: current,
    requiredQuality: requireQuality ? quality.code : null,
    onlySource: origin.adapter,
    requiredRecordingId: origin.recordingId,
    playbackReuse: true,
    freshAddress: true,
    abortTrigger: abortTrigger,
  );
}

/// Playback and quality changes share the same source decision. Keeping the
/// decision independent of WidgetRef makes queue/autoplay failure cases testable.
Future<Track> resolveNeteaseTrack({
  required NeteaseMusicRepository music,
  required NeteaseFallbackResolver fallback,
  required bool allowFallback,
  required bool Function() current,
  required Track track,
  required PlatformAudioQuality quality,
  bool requireQuality = false,
  NeteaseTrackSource selectedSource = NeteaseTrackSource.automatic,
  bool fallbackOnSelectedFailure = true,
  Set<String> excludedPlaybackAdapters = const {},
  Future<void>? abortTrigger,
}) async {
  // This enrichment belongs to playback only. In particular a persisted 30s
  // preview must not become the matching duration for every alternate source.
  track = await music.playbackCatalog(track, abortTrigger: abortTrigger);
  if (!current()) throw const MusicPlatformException('播放请求已取消或账号已变化');
  if (quality.neteaseOnly &&
      requireQuality &&
      selectedSource.adapter != null &&
      !fallbackOnSelectedFailure) {
    throw const MusicPlatformException('此档位仅由网易云官方音源提供，请选择自动或网易云官方');
  }
  if (selectedSource.adapter != null &&
      !(quality.neteaseOnly && requireQuality)) {
    NeteaseFallbackMiss? miss;
    final selected = await fallback.resolve(
      track.copyWith(playbackQuality: quality.code),
      current: current,
      requiredQuality: requireQuality ? quality.code : null,
      onlySource: selectedSource.adapter,
      abortTrigger: abortTrigger,
      onMiss: (reason) => miss = reason,
    );
    if (!current()) throw const MusicPlatformException('播放请求已取消或账号已变化');
    if (selected == null && !fallbackOnSelectedFailure) {
      final message = '${selectedSource.label}暂未提供这首歌的完整版本，请重新检测或选择自动';
      if (miss == NeteaseFallbackMiss.noCompleteRecording) {
        throw NeteaseRecordingUnavailable(
          message,
          code: 'no_complete_recording',
        );
      }
      throw MusicPlatformException(message, code: 'source_address');
    }
    if (selected != null) return selected;
  }
  // Keep the original official-first policy. The prepared queue may reuse
  // a source it already resolved, but resolving anew still checks entitlement.
  final autoReuse =
      allowFallback &&
      fallbackOnSelectedFailure &&
      !requireQuality &&
      selectedSource == NeteaseTrackSource.automatic;
  final useOfficial = !excludedPlaybackAdapters.contains(AudioOrigin.netease);
  Track? original;
  Object? failure;
  if (useOfficial) {
    try {
      final official = await music.resolve(
        track,
        quality,
        requireQuality: requireQuality,
        abortTrigger: abortTrigger,
      );
      if (official.isPreview) {
        original = official;
      } else {
        // Some official URLs omit freeTrialInfo/time, or report the catalogue
        // duration for a short MP3. Inspect only a bounded public media prefix,
        // using no platform credential, before allowing it to skip fallback.
        // Downloads keep their separate official-first/manual-source policy.
        final watch = Stopwatch()..start();
        final probe = await inspectNeteaseAudio(
          fallback.client,
          official.audioAsset,
          headers: official.audioHeaders,
          expectedDuration: track.duration > Duration.zero
              ? track.duration
              : null,
          prefixBytes: 64 * 1024,
          abortTrigger: abortTrigger,
        );
        fallback.diagnostics?.record(
          '网易云官方',
          probe.reason,
          watch.elapsedMilliseconds,
          mediaBytes: probe.totalBytes,
          mediaDurationMs: probe.duration?.inMilliseconds,
        );
        if (probe.reason == 'media_duration_too_short') {
          original = official.copyWith(
            isPreview: true,
            availabilityMessage: '网易云试听片段',
          );
        } else if (probe.playable) {
          original = official;
        } else {
          throw const MusicPlatformException(
            '网易云音频暂不可用',
            code: 'source_address',
          );
        }
      }
    } catch (error) {
      failure = error;
    }
  }
  if (!current()) throw const MusicPlatformException('播放请求已取消或账号已变化');
  if (original != null && !original.isPreview) return original;
  if (quality.neteaseOnly && requireQuality) {
    throw failure ?? const MusicPlatformException('网易云未提供所选档位的完整音频，已保留原音源');
  }
  if (failure is MusicPlatformException &&
      {'301', '302', '415', '405', '460'}.contains(failure.code)) {
    throw failure;
  }
  if (selectedSource == NeteaseTrackSource.official &&
      !fallbackOnSelectedFailure) {
    if (original != null && !original.isPreview) return original;
    throw failure ?? const MusicPlatformException('网易云官方当前未提供完整音频');
  }
  NeteaseFallbackMiss? miss;
  if (allowFallback) {
    final resolved = await fallback.resolve(
      track.copyWith(playbackQuality: quality.code),
      current: current,
      requiredQuality: requireQuality ? quality.code : null,
      excludedSources: {
        ...excludedPlaybackAdapters,
        if (selectedSource.adapter != null) selectedSource.adapter!,
      },
      abortTrigger: abortTrigger,
      playbackReuse: autoReuse,
      onMiss: (reason) => miss = reason,
    );
    if (resolved != null) return resolved;
  }
  if (!current()) throw const MusicPlatformException('账号已变化，请重新播放');
  if (original != null) {
    return original.copyWith(
      availabilityMessage: allowFallback
          ? '网易云试听片段 · 备用音源暂未提供完整版本'
          : '网易云试听片段 · 备用音源已关闭',
    );
  }
  if (allowFallback) {
    // Keep service/session failures identifiable when an alternate did not
    // succeed. They must not be mistaken for a miss on each queued song.
    if (failure != null &&
        failure is! NeteaseRecordingUnavailable &&
        (failure is! MusicPlatformException ||
            failure.code != 'source_address')) {
      throw failure;
    }
    if (miss == NeteaseFallbackMiss.addressUnavailable) {
      throw const MusicPlatformException(
        '暂时无法取得同一录音的完整播放地址，请稍后重试',
        code: 'source_address',
      );
    }
    const message = '未找到可播放的同一录音完整版';
    if (failure is NeteaseRecordingUnavailable &&
        miss == NeteaseFallbackMiss.noCompleteRecording) {
      throw const NeteaseRecordingUnavailable(
        message,
        code: 'no_complete_recording',
      );
    }
    throw const MusicPlatformException(message, code: 'no_complete_recording');
  }
  throw failure ?? const MusicPlatformException('网易云当前未提供可播放音源');
}
