import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';

import '../../shared/models/track.dart';
import 'playback_source_cache.dart';

/// Keeps bounded initial byte ranges for ordinary HTTP recordings. The
/// player's normal address is used when a CDN does not support byte ranges.
class WindowsPlaybackPrefix {
  static const _minimumBytes = 96 * 1024;
  static const _maximumBytes = 512 * 1024;
  static const _capacity =
      PlaybackSourceCache.upcomingLimit + PlaybackSourceCache.recentLimit + 1;
  static final _range = RegExp(r'^bytes (\d+)-(\d+)/(\d+)$');
  final _entries = <Object, _Prefix>{};
  Completer<void>? _active;

  static bool supports(Track track) {
    if (!track.isRemote || track.isPreview) return false;
    final uri = Uri.tryParse(track.audioAsset);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host)) {
      return false;
    }
    return !RegExp(r'\.(m3u8|mpd)$', caseSensitive: false).hasMatch(uri.path);
  }

  Future<void> warm(Object key, Track track) async {
    if (!supports(track) || _read(key, track) != null) return;
    cancel();
    final abort = _active = Completer<void>();
    final client = http.Client();
    try {
      final uri = Uri.parse(track.audioAsset);
      final size = (track.audioBitrate ~/ 2).clamp(
        _minimumBytes,
        _maximumBytes,
      );
      final response = await client
          .send(_request(uri, track, 0, size, abort.future))
          .timeout(const Duration(seconds: 6));
      final range = _parseRange(response);
      // Some hosts ignore Range. Close the request without buffering the file.
      if (range == null ||
          range.start != 0 ||
          range.end != math.min(size, range.total)) {
        return;
      }
      final output = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 6),
      )) {
        if (output.length + chunk.length > range.end) {
          throw StateError('Audio range exceeded its declared size');
        }
        output.add(chunk);
      }
      if (output.length != range.end) {
        throw StateError('Audio range ended early');
      }
      if (!identical(_active, abort)) return;
      final rawType = response.headers['content-type'];
      final etag = response.headers['etag'];
      _entries[key] = _Prefix(
        Uri.parse(track.audioAsset),
        publicAudioHeaders(track.audioHeaders),
        output.takeBytes(),
        range.total,
        rawType == null || rawType.isEmpty
            ? 'application/octet-stream'
            : rawType,
        etag != null && !etag.startsWith('W/') ? etag : null,
      );
      while (_entries.length > _capacity) {
        _entries.remove(_entries.keys.first);
      }
    } finally {
      client.close();
      if (identical(_active, abort)) _active = null;
    }
  }

  void cancel() {
    final active = _active;
    _active = null;
    active?.complete();
  }

  void clear() {
    cancel();
    _entries.clear();
  }

  _Prefix? _read(Object key, Track track) {
    final entry = _entries.remove(key);
    if (entry == null ||
        !entry.created
            .add(PlaybackSourceCache.lifetime)
            .isAfter(DateTime.now()) ||
        entry.uri.toString() != track.audioAsset ||
        !mapEquals(entry.headers, publicAudioHeaders(track.audioHeaders))) {
      return null;
    }
    _entries[key] = entry;
    return entry;
  }

  AudioSource? source(Object key, Track track, Object tag) {
    final prefix = _read(key, track);
    return prefix == null ? null : _WindowsPrefixSource(prefix, track, tag);
  }

  static http.AbortableRequest _request(
    Uri uri,
    Track track,
    int start,
    int end,
    Future<void> abort, {
    String? etag,
  }) => http.AbortableRequest('GET', uri, abortTrigger: abort)
    ..headers.addAll({
      ...publicAudioHeaders(track.audioHeaders),
      'Accept-Encoding': 'identity',
      'Range': 'bytes=$start-${end - 1}',
      'If-Range': ?etag,
    });

  static ({int start, int end, int total})? _parseRange(
    http.StreamedResponse response,
  ) {
    if (response.statusCode != 206) return null;
    final match = _range.firstMatch(response.headers['content-range'] ?? '');
    if (match == null) return null;
    final start = int.tryParse(match[1]!);
    final last = int.tryParse(match[2]!);
    final total = int.tryParse(match[3]!);
    if (start == null ||
        last == null ||
        total == null ||
        start > last ||
        last >= total) {
      return null;
    }
    return (start: start, end: last + 1, total: total);
  }
}

class _Prefix {
  _Prefix(this.uri, this.headers, this.bytes, this.total, this.type, this.etag);

  final DateTime created = DateTime.now();
  final Uri uri;
  final Map<String, String> headers;
  final Uint8List bytes;
  final int total;
  final String type;
  final String? etag;
}

// The existing just_audio loopback transport turns stream requests into
// normal seekable HTTP requests for the Windows engine.
// ignore: experimental_member_use
class _WindowsPrefixSource extends StreamAudioSource {
  _WindowsPrefixSource(this.prefix, this.track, Object tag) : super(tag: tag);

  final _Prefix prefix;
  final Track track;

  @override
  // ignore: experimental_member_use
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final from = start ?? 0;
    final to = math.min(end ?? prefix.total, prefix.total);
    if (from < 0 || to <= from) throw RangeError('Invalid audio range');
    // ignore: experimental_member_use
    return StreamAudioResponse(
      rangeRequestsSupported: true,
      sourceLength: start == null ? null : prefix.total,
      contentLength: to - from,
      offset: start,
      contentType: prefix.type,
      stream: _read(from, to),
    );
  }

  Stream<List<int>> _read(int from, int to) async* {
    if (from < prefix.bytes.length) {
      final available = math.min(to, prefix.bytes.length);
      yield Uint8List.sublistView(prefix.bytes, from, available);
      from = available;
    }
    if (from == to) return;
    final client = http.Client();
    final abort = Completer<void>();
    try {
      final response = await client
          .send(
            WindowsPlaybackPrefix._request(
              prefix.uri,
              track,
              from,
              to,
              abort.future,
              etag: prefix.etag,
            ),
          )
          .timeout(const Duration(seconds: 9));
      final range = WindowsPlaybackPrefix._parseRange(response);
      if (range == null ||
          range.start != from ||
          range.end != to ||
          range.total != prefix.total) {
        throw StateError('Audio source range changed');
      }
      var bytes = 0;
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 20),
      )) {
        bytes += chunk.length;
        if (bytes > to - from) throw StateError('Audio range overflow');
        yield chunk;
      }
      if (bytes != to - from) throw StateError('Incomplete audio range');
    } finally {
      abort.complete();
      client.close();
    }
  }
}
