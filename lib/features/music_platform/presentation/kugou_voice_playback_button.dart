import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/network/music_http_client.dart';
import '../../../core/network/music_network_diagnostics.dart';
import '../data/kugou_voice_repository.dart';
import '../domain/kugou_voice_message.dart';

class KugouVoicePlaybackButton extends StatefulWidget {
  const KugouVoicePlaybackButton({
    required this.voice,
    required this.id,
    required this.active,
    required this.color,
    super.key,
  });

  final KugouVoiceMessage voice;
  final String id;
  final ValueNotifier<String?> active;
  final Color color;

  @override
  State<KugouVoicePlaybackButton> createState() =>
      _KugouVoicePlaybackButtonState();
}

class _KugouVoicePlaybackButtonState extends State<KugouVoicePlaybackButton>
    with WidgetsBindingObserver {
  AudioPlayer? _player;
  Completer<void>? _abort;
  bool _active = false, _failed = false, _buffering = false;

  @override
  void initState() {
    super.initState();
    widget.active.addListener(_selectionChanged);
    WidgetsBinding.instance.addObserver(this);
  }

  void _selectionChanged() {
    if (widget.active.value != widget.id) _stop();
  }

  void _stop() {
    final abort = _abort;
    if (abort != null && !abort.isCompleted) abort.complete();
    final player = _player;
    if (player != null) unawaited(player.stop());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _stop();
  }

  Future<void> _play() async {
    if (_active) {
      _stop();
      return;
    }
    final abort = _abort = Completer<void>();
    widget.active.value = widget.id;
    setState(() {
      _active = _buffering = true;
      _failed = false;
    });
    final client = MusicHttpClient();
    Directory? directory;
    AudioPlayer? player;
    try {
      final response = await sendMusicRequest(
        client: client,
        platform: 'kugou',
        operation: MusicNetworkOperation.other,
        maximumResponseBytes: KugouVoiceRepository.maxBytes,
        abortTrigger: abort.future,
        build: (trigger) => http.AbortableRequest(
          'GET',
          widget.voice.uri,
          abortTrigger: trigger,
        )..followRedirects = false,
      );
      if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
        throw const FormatException('Voice file unavailable');
      }
      if (!mounted || abort.isCompleted) return;
      directory = await (await getTemporaryDirectory()).createTemp(
        'mesting-voice-',
      );
      final suffix =
          RegExp(
            r'\.(m4a|aac|mp3|amr|wav)$',
            caseSensitive: false,
          ).firstMatch(widget.voice.uri.path)?.group(0) ??
          '.audio';
      final file = File('${directory.path}/voice$suffix');
      await file.writeAsBytes(response.bodyBytes);
      if (!mounted || abort.isCompleted) return;
      player = _player = AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
        androidApplyAudioAttributes: false,
      );
      await player.setFilePath(file.path);
      if (!mounted || abort.isCompleted) return;
      setState(() => _buffering = false);
      // Play resolves when stopped or completed and disposes this short clip.
      await player.play();
    } on Object {
      if (mounted && !abort.isCompleted) setState(() => _failed = true);
    } finally {
      client.close();
      _player = null;
      await player?.dispose();
      try {
        await directory?.delete(recursive: true);
      } on FileSystemException {
        // The application's cache directory can also be reclaimed by Android.
      }
      if (mounted) setState(() => _active = _buffering = false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.active.removeListener(_selectionChanged);
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: _play,
    style: TextButton.styleFrom(foregroundColor: widget.color),
    icon: _buffering
        ? CupertinoActivityIndicator(color: widget.color)
        : Icon(_active ? CupertinoIcons.stop_fill : CupertinoIcons.speaker_2),
    label: Text(_failed ? '语音播放失败，重试' : '${widget.voice.seconds} 秒语音'),
  );
}
