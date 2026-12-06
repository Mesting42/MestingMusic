import '../../shared/widgets/beta_content_insets.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../core/audio/playback_providers.dart';
import '../../shared/models/track.dart';
import '../../shared/widgets/beta_glass_controls.dart';
import '../../shared/widgets/track_artwork.dart';
import '../experience/presentation/editorial_widgets.dart';
import '../library/presentation/favorite_toggle_button.dart';
import '../music_platform/music_platform_providers.dart';
import '../music_platform/platform_backend_providers.dart';
import '../music_platform/presentation/platform_design.dart';
import '../music_platform/netease/full/netease_content.dart';
import '../music_platform/netease/full/netease_full_repository.dart';
import '../music_platform/netease/full/netease_recognition.dart';
import 'recognition_repository.dart';
import '../themes/music_typography.dart';

class SongRecognitionPage extends ConsumerStatefulWidget {
  const SongRecognitionPage({super.key});
  @override
  ConsumerState<SongRecognitionPage> createState() =>
      _SongRecognitionPageState();
}

class _SongRecognitionPageState extends ConsumerState<SongRecognitionPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final _recorder = AudioRecorder();
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );
  Completer<void>? _cancel;
  NeteaseRecognitionFingerprint? _fingerprint;
  bool _active = false, _matching = false;
  int _attempt = 0;
  String? _error;
  List<Track> _results = const [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Android permission dialogs can make the window inactive while it is
    // still visible. Stop capture when the app actually leaves the screen.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _stop();
    }
  }

  void _stop() {
    // The recording task stops its own recorder before releasing the page for
    // another attempt. A late stop must never interrupt the next recording.
    if (_cancel?.isCompleted == false) {
      _cancel!.complete();
    }
    _pulse.stop();
  }

  Future<void> _start() async {
    if (_active) return;
    final netease = ref.read(usesNeteaseProvider);
    final identity = ref.read(platformAccountProvider).value;
    if (netease && identity == null) {
      setState(() => _error = '请先登录网易云账号');
      return;
    }
    final cancel = _cancel = Completer<void>();
    final abort = cancel.future;
    final animate = !MediaQuery.disableAnimationsOf(context);
    bool current() => mounted && !cancel.isCompleted;
    setState(() {
      _active = true;
      _error = null;
      _results = const [];
    });
    Directory? runDirectory;
    try {
      if (!await _recorder.hasPermission()) {
        throw const FormatException('请在系统设置中允许麦克风权限后重试');
      }
      if (!current()) return;
      final handler = ref.read(audioHandlerProvider);
      await handler.pause();
      if (!current()) return;
      final dir = await getTemporaryDirectory();
      runDirectory = await createRecognitionSessionDirectory(dir);
      if (!current()) return;
      final neteaseRepository = netease
          ? NeteaseFullRepository(ref.read(neteaseMusicRepositoryProvider))
          : null;
      final kugouRepository = netease
          ? null
          : RecognitionRepository(ref.read(musicPlatformApiProvider));
      for (var attempt = 1; attempt <= 7 && current(); attempt++) {
        final file = File('${runDirectory.path}/segment-$attempt.wav');
        try {
          setState(() {
            _attempt = attempt;
            _matching = false;
          });
          await _recorder.start(
            RecordConfig(
              encoder: AudioEncoder.wav,
              sampleRate: netease ? 8000 : 44100,
              numChannels: 1,
              autoGain: false,
              echoCancel: false,
              noiseSuppress: false,
            ),
            path: file.path,
          );
          if (current() && animate) {
            _pulse.repeat(reverse: true);
          }
          await Future.any([
            Future<void>.delayed(Duration(seconds: netease ? 5 : 8)),
            abort,
          ]);
          final path = await _recorder.stop();
          if (!current()) break;
          _pulse.stop();
          setState(() => _matching = true);
          if (path == null) continue;
          final wav = await File(path).readAsBytes();
          if (!current()) break;
          final List<Track> tracks;
          if (neteaseRepository != null) {
            if (_fingerprint == null) {
              setState(() => _fingerprint = NeteaseRecognitionFingerprint());
            }
            final result = await _fingerprint!.generate(wav, abort);
            if (result == null || !current()) break;
            final payload = await Future.any<Map<String, dynamic>?>([
              neteaseRepository.matchFingerprint(
                result.fingerprint,
                result.seconds,
                abort: abort,
              ),
              abort.then((_) => null),
            ]);
            if (payload == null || !current()) break;
            final seen = <String>{};
            tracks = NeteaseContent.parse(payload, '/audio/match').rows
                .map((row) => row.track)
                .whereType<Track>()
                .where((track) => seen.add(track.id))
                .toList();
          } else {
            final result = await Future.any<List<Track>?>([
              kugouRepository!.identify(wav, abort: abort, identity: identity),
              abort.then((_) => null),
            ]);
            if (result == null) break;
            tracks = result;
          }
          if (!current()) break;
          if (tracks.isNotEmpty) {
            setState(() => _results = tracks);
            break;
          }
        } finally {
          if (await file.exists()) await file.delete();
        }
      }
      if (current() && _results.isEmpty) {
        setState(() => _error = '暂未识别到歌曲，请靠近音源后重试');
      }
    } on Object catch (e) {
      if (current()) {
        setState(
          () => _error = e is FormatException ? e.message : '识曲暂时未能完成，请检查网络后重试',
        );
      }
    } finally {
      try {
        if (mounted && await _recorder.isRecording()) await _recorder.stop();
      } on Object {
        // The recorder can already be disposed when leaving the page.
      }
      try {
        if (runDirectory != null && await runDirectory.exists()) {
          await runDirectory.delete(recursive: true);
        }
      } on FileSystemException {
        // Cleanup failure does not replace the recognition result/error.
      }
      if (mounted) {
        _pulse.stop();
        setState(() {
          _cancel = null;
          _fingerprint = null;
          _active = false;
          _matching = false;
        });
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stop();
    _pulse.dispose();
    unawaited(_recorder.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(usesNeteaseProvider, (before, after) {
      if (_active && before != after) _stop();
    });
    ref.listen(platformAccountProvider, (before, after) {
      if (_active &&
          (before?.value?.ownerId != after.value?.ownerId ||
              before?.value?.token != after.value?.token)) {
        _stop();
      }
    });
    final scheme = Theme.of(context).colorScheme;
    return PlatformPageFrame(
      title: '听歌识曲',
      child: Stack(
        fit: StackFit.expand,
        children: [
          ListView(
            padding: BetaContentInsets.musicPaddingOf(
              context,
              EdgeInsets.fromLTRB(24, 30, 24, 210),
            ),
            children: [
              const Text(
                '让音乐告诉你答案',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: MusicTypography.titleSize,
                  fontWeight: MusicTypography.titleWeight,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                _active
                    ? (_matching ? '正在识别第 $_attempt 段录音…' : '正在聆听周围的音乐…')
                    : '轻点开始，识别正在播放的歌曲',
                textAlign: TextAlign.center,
                style: TextStyle(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 52),
              Center(
                child: ScaleTransition(
                  scale: Tween<double>(begin: 1, end: 1.07).animate(_pulse),
                  child: Container(
                    width: 142,
                    height: 142,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: scheme.primary.withValues(alpha: .10),
                    ),
                    child: Icon(
                      CupertinoIcons.mic,
                      size: 60,
                      color: scheme.primary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 46),
              Center(
                child: BetaGlassButton(
                  blue: !_active,
                  onPressed: _active ? _stop : () => unawaited(_start()),
                  child: Text(_active ? '停止识别' : '开始识别'),
                ),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: Text(_error!, textAlign: TextAlign.center),
                ),
              if (_results.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.only(top: 38, bottom: 12),
                  child: Text(
                    '识别结果',
                    style: TextStyle(
                      fontSize: MusicTypography.sectionTitleSize,
                      fontWeight: MusicTypography.titleWeight,
                    ),
                  ),
                ),
                for (final track in _results)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: TrackArtwork(track: track, width: 52, height: 52),
                    title: Text(track.title),
                    subtitle: Text(track.artist),
                    trailing: FavoriteToggleButton(track: track, compact: true),
                    onTap: () =>
                        playEditorialTrack(context, ref, track, _results),
                  ),
              ],
            ],
          ),
          if (_fingerprint case final fingerprint?)
            Positioned(
              left: 0,
              top: 0,
              width: 1,
              height: 1,
              child: ExcludeSemantics(
                child: IgnorePointer(
                  child: WebViewWidget(controller: fingerprint.controller),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
