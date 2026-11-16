import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

import '../../shared/models/track.dart';

/// The native player and its background reader share one bounded cache.
/// Keys contain no credentials and are retired whenever the account changes.
class AndroidPlaybackPrefix {
  static const _channel = MethodChannel('com.ryanheise.just_audio.methods');
  static const _header = 'X-Mesting-Playback-Prefix';
  static const _maximumBytes = 512 * 1024;
  static const _minimumBytes = 96 * 1024;
  final Random _random = Random.secure();
  String? _namespace;

  void retire() => _namespace = null;

  String _key(Track track) {
    _namespace ??= List.generate(16, (_) => _random.nextInt(256)).join('.');
    final headers = publicAudioHeaders(track.audioHeaders);
    final names = headers.keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              _namespace,
              track.id,
              track.audioOrigin?.identity,
              track.playbackQuality,
              track.audioAsset,
              for (final name in names) [name, headers[name]],
            ]),
          ),
        )
        .toString();
  }

  static bool supports(Track track) {
    if (!Platform.isAndroid || !track.isRemote || track.isPreview) return false;
    final uri = Uri.tryParse(track.audioAsset);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.host.isEmpty) {
      return false;
    }
    final path = '${uri.path.toLowerCase()}|${uri.fragment.toLowerCase()}';
    return !RegExp(r'\.(m3u8|mpd)(\||$)').hasMatch(path) &&
        !const {'127.0.0.1', '::1', 'localhost'}.contains(uri.host);
  }

  AudioSource source(Track track, Object tag) => AudioSource.uri(
    Uri.parse(track.audioAsset),
    headers: {...publicAudioHeaders(track.audioHeaders), _header: _key(track)},
    tag: tag,
  );

  Future<void> warm(Track track) {
    if (!supports(track)) return Future.value();
    // About four seconds at the reported bitrate, with hard byte limits.
    final bytes = (track.audioBitrate ~/ 2).clamp(_minimumBytes, _maximumBytes);
    return _channel.invokeMethod<void>('mestWarmAudioPrefix', {
      'key': _key(track),
      'uri': track.audioAsset,
      'headers': publicAudioHeaders(track.audioHeaders),
      'bytes': bytes,
    });
  }

  Future<void> cancel() => _channel.invokeMethod<void>('mestCancelAudioPrefix');
}
