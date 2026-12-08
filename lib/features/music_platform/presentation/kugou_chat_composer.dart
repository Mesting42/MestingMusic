import 'dart:async';
import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../../../shared/widgets/music_notice.dart';
import '../domain/kugou_voice_message.dart';
import 'kugou_chat_emoji_panel.dart';
import 'kugou_room_emoji_panel.dart';
import '../../../shared/widgets/chat_message_input.dart';

typedef KugouVoiceSend =
    Future<bool> Function(File file, int seconds, Future<void> abort);

class KugouChatComposer extends StatefulWidget {
  const KugouChatComposer({
    required this.controller,
    required this.sending,
    this.onSend,
    this.onSendConfirmed,
    required this.hintText,
    required this.keyboardVisible,
    this.roomStyle = false,
    this.onVoice,
    this.onPrepareVoice,
    this.onImage,
    this.onSong,
    super.key,
  }) : assert(onSend != null || onSendConfirmed != null);

  final TextEditingController controller;
  final bool sending, keyboardVisible;
  final bool roomStyle;
  final VoidCallback? onSend;
  final Future<bool> Function()? onSendConfirmed;
  final String hintText;
  final KugouVoiceSend? onVoice;
  final VoidCallback? onImage, onSong;

  /// Check the current platform relationship before asking for the microphone.
  final Future<bool> Function()? onPrepareVoice;

  @override
  State<KugouChatComposer> createState() => _KugouChatComposerState();
}

class _KugouChatComposerState extends State<KugouChatComposer>
    with WidgetsBindingObserver {
  AudioRecorder? _recorder;
  Directory? _scratch;
  File? _draft;
  final _length = Stopwatch();
  final _retired = Completer<void>();
  Timer? _limit;
  int _seconds = 0;
  bool _busy = false, _recording = false, _emojis = false, _attachments = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(covariant KugouChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.keyboardVisible && !oldWidget.keyboardVisible) {
      _emojis = false;
      _attachments = false;
    }
  }

  void _insert(String emoji) {
    final input = widget.controller;
    final selection = input.selection;
    final start = selection.isValid ? selection.start : input.text.length;
    final end = selection.isValid ? selection.end : start;
    input.value = TextEditingValue(
      text: input.text.replaceRange(start, end, emoji),
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
  }

  Future<void> _submit() async {
    final send = widget.onSendConfirmed;
    if (send == null) {
      widget.onSend?.call();
      return;
    }
    if (await send() && mounted && _emojis) {
      setState(() => _emojis = false);
    }
  }

  void _error(String message) {
    if (!mounted) return;
    showMusicNotice(
      context,
      title: '录音未完成',
      message: message,
      icon: CupertinoIcons.info_circle,
    );
  }

  Future<void> _start() async {
    if (_busy || _recording || _draft != null) return;
    setState(() => _busy = true);
    try {
      if (widget.onPrepareVoice != null && !await widget.onPrepareVoice!()) {
        return;
      }
      if (!mounted) return;
      final recorder = _recorder ??= AudioRecorder();
      if (!await recorder.hasPermission()) {
        _error('请允许使用麦克风后再录音');
        return;
      }
      if (!mounted ||
          WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        return;
      }
      final temp = await getTemporaryDirectory();
      _scratch ??= await temp.createTemp('mesting-voice-');
      if (!mounted) {
        await _removeScratch();
        return;
      }
      await recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.aacLc,
          numChannels: 1,
          sampleRate: 24000,
          bitRate: 48000,
        ),
        path: '${_scratch!.path}/message.m4a',
      );
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        await recorder.cancel();
        return;
      }
      setState(() {
        _length
          ..reset()
          ..start();
        _recording = true;
        _emojis = false;
        _attachments = false;
      });
      _limit = Timer(
        const Duration(seconds: KugouVoiceMessage.maxSeconds),
        () => unawaited(_finish()),
      );
    } on Object {
      _error('录音未能启动');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish({bool cancel = false}) async {
    if (!_recording || _busy) return;
    setState(() => _busy = true);
    _limit?.cancel();
    _length.stop();
    try {
      if (cancel) {
        await _recorder!.cancel();
        return;
      }
      final path = await _recorder!.stop();
      if (!mounted) return;
      if (path == null || _length.elapsedMilliseconds < 600) {
        await _removeScratch();
        _error('录音太短，请重新录制');
        return;
      }
      _seconds = (_length.elapsedMilliseconds / 1000).ceil().clamp(
        1,
        KugouVoiceMessage.maxSeconds,
      );
      _draft = File(path);
    } on Object {
      _error('录音未能保存');
    } finally {
      if (mounted) {
        setState(() {
          _recording = false;
          _busy = false;
        });
      }
    }
  }

  Future<void> _removeScratch() async {
    final dir = _scratch;
    _scratch = null;
    if (dir == null) return;
    try {
      await dir.delete(recursive: true);
    } on FileSystemException {
      // Android also reclaims files in the application's cache directory.
    }
  }

  Future<void> _sendDraft() async {
    final draft = _draft;
    final send = widget.onVoice;
    if (draft == null || send == null || _busy || widget.sending) return;
    setState(() => _busy = true);
    try {
      if (await send(draft, _seconds, _retired.future) && mounted) {
        _draft = null;
        await _removeScratch();
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_finish(cancel: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _retired.complete();
    _limit?.cancel();
    unawaited(() async {
      try {
        await _recorder?.dispose();
      } finally {
        await _removeScratch();
      }
    }());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disabled = _busy || widget.sending;
    if (_recording || _draft != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Expanded(child: Text(_recording ? '正在录音' : '语音 $_seconds 秒')),
            TextButton(
              onPressed: disabled
                  ? null
                  : () {
                      if (_recording) {
                        unawaited(_finish(cancel: true));
                      } else {
                        setState(() => _draft = null);
                        unawaited(_removeScratch());
                      }
                    },
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: disabled ? null : (_recording ? _finish : _sendDraft),
              child: Text(_recording ? '结束录音' : (disabled ? '发送中' : '发送语音')),
            ),
          ],
        ),
      );
    }
    final emojiButton = IconButton(
      tooltip: '表情',
      isSelected: _emojis,
      style: IconButton.styleFrom(
        backgroundColor: Colors.transparent,
        foregroundColor: _emojis ? Theme.of(context).colorScheme.primary : null,
      ),
      onPressed: disabled
          ? null
          : () {
              FocusManager.instance.primaryFocus?.unfocus();
              setState(() {
                _emojis = !_emojis;
                _attachments = false;
              });
            },
      icon: const Icon(CupertinoIcons.smiley, size: 22),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_emojis)
          if (widget.roomStyle)
            KugouRoomEmojiPanel(onSelected: disabled ? null : _insert)
          else
            KugouChatEmojiPanel(onSelected: disabled ? null : _insert),
        if (_attachments)
          ChatAttachmentPanel(
            actions: [
              if (widget.onVoice != null)
                ChatAttachmentAction(
                  '录制语音',
                  CupertinoIcons.mic,
                  disabled ? null : _start,
                ),
              if (widget.onImage != null)
                ChatAttachmentAction(
                  '图片',
                  CupertinoIcons.photo,
                  disabled
                      ? null
                      : () {
                          setState(() => _attachments = false);
                          widget.onImage!();
                        },
                ),
              if (widget.onSong != null)
                ChatAttachmentAction(
                  '分享歌曲',
                  CupertinoIcons.music_note_2,
                  disabled
                      ? null
                      : () {
                          setState(() => _attachments = false);
                          widget.onSong!();
                        },
                ),
            ],
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: Row(
            spacing: 10,
            children: [
              Expanded(
                child: ChatMessageInput(
                  key: const ValueKey('kugou-message-input'),
                  controller: widget.controller,
                  hintText: widget.hintText,
                  disabled: disabled,
                  sending: widget.sending,
                  emojiButton: emojiButton,
                  onSend: () => unawaited(_submit()),
                ),
              ),
              if (widget.onVoice != null ||
                  widget.onImage != null ||
                  widget.onSong != null)
                IconButton(
                  tooltip: _attachments ? '收起更多消息' : '更多消息',
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.transparent,
                  ),
                  onPressed: disabled
                      ? null
                      : () {
                          FocusManager.instance.primaryFocus?.unfocus();
                          setState(() {
                            _attachments = !_attachments;
                            _emojis = false;
                          });
                        },
                  icon: Icon(
                    _attachments
                        ? CupertinoIcons.xmark_circle
                        : CupertinoIcons.add_circled,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
