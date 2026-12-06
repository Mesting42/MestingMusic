import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../shared/models/track.dart';
import '../network/system_music_io_client.dart';

class VividPlaybackException implements Exception {
  const VividPlaybackException(this.message);
  final String message;
}

/// Prepares the exact official AV3A recording for the same media-session
/// player as every other track. PCM channels are preserved in lossless FLAC
/// so Android can spatialize them or send them to a direct multichannel route.
class AndroidVividPlayback {
  static const _channel = MethodChannel('com.mesting.music/netease_vivid');
  static const _lease = Duration(seconds: 90);
  static const _maxDownloadBytes = 256 * 1024 * 1024;
  static const layouts = {4: 'quad', 6: '5.1', 8: '7.1'};
  static const unavailable = '当前设备或音频输出不支持臻音全景声的空间播放';

  final _prepared = <(String, int), File>{};
  var _revision = 0;

  static Future<Map<String, Object?>?> _output() async {
    if (!Platform.isAndroid) return null;
    try {
      return await _channel.invokeMapMethod<String, Object?>('output');
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  static Future<bool> get supported async =>
      (await _output())?['channels'] is List;

  static Future<String> unavailableMessage() async {
    final reason = (await _output())?['reason'];
    return _outputFailure(reason);
  }

  /// Resolve once per explicit selection so a changing route cannot produce
  /// a second, contradictory reason while the picker is closing.
  static Future<String?> currentOutputFailure() async {
    final output = await _output();
    return output?['channels'] is List
        ? null
        : _outputFailure(output?['reason']);
  }

  static String _outputFailure(Object? reason) {
    final (outcome, message) = switch (reason) {
      'spatialDisabled' => ('spatial_disabled', '当前输出的系统空间音频已关闭，请开启后重试'),
      'decoderUnavailable' => ('decoder_unavailable', '臻音全景声解码组件不可用，请重新安装应用'),
      _ => ('route_unsupported', unavailable),
    };
    record('output', outcome);
    return message;
  }

  /// Release diagnostics contain fixed stage and outcome labels only.
  /// Never log a decoder error, file path, playback URL or account identifier.
  static void record(String stage, String outcome) {
    if (Platform.isAndroid) debugPrint('[MESTING_VIVID] $stage $outcome');
  }

  /// Select a supported speaker layout that fits the decoded channel count.
  /// An encoded stereo recording cannot count as verified spatial audio.
  static int? outputChannels(int decoded, Set<int> supported) => [
    8,
    6,
    4,
  ].where((count) => count <= decoded && supported.contains(count)).firstOrNull;

  Future<Uri> prepare(Track song, bool Function() current) async {
    final revision = _revision;
    bool valid() => current() && revision == _revision;
    final output = await _output();
    final decoder = output?['decoder'];
    final probe = output?['probe'];
    final supported = (output?['channels'] as List?)
        ?.whereType<int>()
        .where(layouts.containsKey)
        .toSet();
    if (decoder is! String ||
        probe is! String ||
        supported?.isNotEmpty != true) {
      throw VividPlaybackException(_outputFailure(output?['reason']));
    }
    if (!valid()) throw const HttpException('播放请求已变化');
    record('output', 'ready');
    final url = Uri.parse(song.audioAsset);
    // Official CDN signatures rotate even for the same authorized recording.
    // This cache is confined to the current audio owner and cleared on switch.
    final recording =
        '${song.id}:${song.audioOrigin?.recordingId}:${song.duration.inMilliseconds}';
    for (final count in [8, 6, 4]) {
      final key = (recording, count);
      final cached = _prepared[key];
      if (cached != null &&
          supported!.contains(count) &&
          await cached.exists() &&
          valid()) {
        _prepared.remove(key);
        _prepared[key] = cached;
        record('prepare', 'cache_hit');
        return cached.uri;
      }
    }

    final path = await getTemporaryDirectory();
    final directory = await path.createTemp('netease-vivid-');
    final input = File('${directory.path}/source.av3a');
    final rendered = File('${directory.path}/spatial.flac');
    final abort = Completer<void>();
    void cancel() {
      if (!abort.isCompleted) abort.complete();
    }

    final timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (!valid()) cancel();
    });
    final deadline = Timer(_lease, cancel);
    var keep = false;
    var stage = 'download';
    try {
      await _download(song, url, input, abort.future);
      record(stage, 'ready');
      stage = 'probe';
      final report = await _run(probe, [
        '-v',
        'error',
        '-protocol_whitelist',
        'file',
        '-select_streams',
        'a:0',
        '-show_entries',
        'stream=codec_name,channels,channel_layout',
        '-of',
        'json',
        input.path,
      ], abort.future);
      final parsed = jsonDecode(report) as Map<String, dynamic>;
      final channels = (parsed['streams'] as List?)?.firstOrNull;
      if (channels is! Map ||
          channels['codec_name'] != 'avs3a' ||
          channels['channels'] is! int) {
        throw const VividPlaybackException('网易云返回的音源不是可解码的 AV3A 录音');
      }
      // A channel bed can use Android's renderer. Object and ambisonic
      // layouts require their own scene renderer and must retain the old tier.
      final layout = channels['channel_layout'];
      if (!const {
        'quad',
        '5.1',
        '5.1(side)',
        '5.1.2',
        '5.1.4',
        '7.1',
        '7.1.2',
        '7.1.4',
      }.contains(layout)) {
        throw const VividPlaybackException('这首歌需要 Audio Vivid 专用渲染器');
      }
      final count = outputChannels(channels['channels'] as int, supported!);
      if (count == null) throw const VividPlaybackException(unavailable);
      record(stage, 'ready');

      stage = 'decode';
      await _run(decoder, [
        '-nostdin',
        '-hide_banner',
        '-loglevel',
        'error',
        '-xerror',
        '-protocol_whitelist',
        'file',
        '-i',
        input.path,
        '-map',
        '0:a:0',
        '-vn',
        '-map_metadata',
        '-1',
        '-af',
        'aformat=sample_fmts=s16:channel_layouts=${layouts[count]}',
        // AudioManager checked this PCM rate with the selected channel mask.
        '-ar',
        '48000',
        '-c:a',
        'flac',
        '-compression_level',
        '0',
        rendered.path,
      ], abort.future);
      if (!valid() || abort.isCompleted) {
        throw const HttpException('播放请求已变化或准备超时');
      }
      await _verifyRendered(rendered, count, song.duration);
      if (!valid() || abort.isCompleted) {
        throw const HttpException('播放请求已变化或准备超时');
      }
      final previous = _prepared[(recording, count)];
      _prepared[(recording, count)] = rendered;
      keep = true;
      if (previous != null && previous.path != rendered.path) {
        await _discard(previous.parent);
      }
      // Retain only recent tracks in this playback owner's temporary storage.
      while (_prepared.length > 3) {
        final evicted = _prepared.remove(_prepared.keys.first)!;
        await _discard(evicted.parent);
      }
      record(stage, 'ready');
      return rendered.uri;
    } on Exception catch (error) {
      if (!valid()) {
        record(stage, 'cancelled');
        rethrow;
      }
      if (abort.isCompleted) {
        record(stage, 'timed_out');
        throw const VividPlaybackException('准备臻音全景声超时，请重试');
      }
      record(stage, 'failed');
      if (error is VividPlaybackException) rethrow;
      throw VividPlaybackException(switch (stage) {
        'download' => '网易云臻音全景声音源无法打开，请重试',
        'probe' => '无法识别网易云返回的臻音全景声音源',
        _ => '臻音全景声解码失败，已保留原音源',
      });
    } finally {
      timer.cancel();
      deadline.cancel();
      cancel();
      if (keep) {
        try {
          await input.delete();
        } on FileSystemException {
          // System cache cleanup can retire the downloaded source first.
        }
      } else {
        await _discard(directory);
      }
    }
  }

  /// STREAMINFO gives the actual output channels and frame count without
  /// reading the audio file into memory or relying on server duration claims.
  Future<void> _verifyRendered(
    File file,
    int expectedChannels,
    Duration expectedDuration,
  ) async {
    final header = await file.open();
    try {
      final bytes = await header.read(42);
      if (bytes.length != 42 ||
          ascii.decode(bytes.take(4).toList(), allowInvalid: true) != 'fLaC' ||
          (bytes[4] & 0x7f) != 0) {
        throw const FormatException('臻音全景声未生成有效的多声道音频');
      }
      final rate = (bytes[18] << 12) | (bytes[19] << 4) | (bytes[20] >> 4);
      final channels = ((bytes[20] >> 1) & 7) + 1;
      final samples =
          ((bytes[21] & 15) << 32) |
          (bytes[22] << 24) |
          (bytes[23] << 16) |
          (bytes[24] << 8) |
          bytes[25];
      if (rate != 48000 || channels != expectedChannels || samples == 0) {
        throw const FormatException('臻音全景声未生成有效的多声道音频');
      }
      final duration = Duration(microseconds: samples * 1000000 ~/ rate);
      if (expectedDuration > const Duration(seconds: 30) &&
          duration < expectedDuration - const Duration(seconds: 5) &&
          duration.inMilliseconds < expectedDuration.inMilliseconds * .92) {
        throw const FormatException('臻音全景声未返回完整音频');
      }
    } finally {
      await header.close();
    }
  }

  Future<void> _download(
    Track song,
    Uri url,
    File target,
    Future<void> abort,
  ) async {
    if (!{'http', 'https'}.contains(url.scheme) || url.userInfo.isNotEmpty) {
      throw const FormatException('臻音全景声地址无效');
    }
    final client = SystemMusicIoClient();
    final request = http.AbortableRequest('GET', url, abortTrigger: abort)
      ..headers.addAll(publicAudioHeaders(song.audioHeaders))
      ..headers['Accept-Encoding'] = 'identity';
    try {
      final response = await client.send(request).timeout(_lease);
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > _maxDownloadBytes) {
        throw const HttpException('臻音全景声完整音源暂不可读');
      }
      final sink = target.openWrite();
      var size = 0;
      try {
        await for (final part in response.stream) {
          size += part.length;
          if (size > _maxDownloadBytes) {
            throw const HttpException('臻音全景声音源过大');
          }
          sink.add(part);
        }
      } finally {
        await sink.close();
      }
      if (size == 0 ||
          (response.contentLength != null && size != response.contentLength)) {
        throw const HttpException('臻音全景声音源未完整收到');
      }
    } finally {
      client.close();
    }
  }

  Future<String> _run(
    String executable,
    List<String> args,
    Future<void> abort,
  ) async {
    final process = await Process.start(executable, args);
    var exited = false;
    unawaited(
      abort.then((_) {
        if (!exited) process.kill(ProcessSignal.sigkill);
      }),
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.drain<void>();
    try {
      final result = await process.exitCode;
      final output = await stdout;
      await stderr;
      if (result != 0) {
        throw const FormatException('臻音全景声解码失败');
      }
      return output;
    } finally {
      exited = true;
    }
  }

  Future<void> clear() async {
    _revision++;
    final files = _prepared.values.toList();
    _prepared.clear();
    for (final file in files) {
      await _discard(file.parent);
    }
  }

  Future<void> _discard(Directory directory) async {
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // The system may already have reclaimed private temporary files.
    }
  }
}
