import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

import '../../../core/audio/music_rhythm.dart';
import '../../../core/platform/windows_desktop.dart';
import '../../../core/platform/windows_webview.dart';
import '../desktop_lyric_media.dart';
import 'lyric_fx_settings.dart';
import 'lyric_visual_preferences.dart';

/// A local WebGL surface receives display inputs only. Playback, account
/// credentials and transport handles stay with their existing Flutter owners.
class MineradioStage extends StatefulWidget {
  const MineradioStage({
    required this.visual,
    required this.artwork,
    required this.title,
    required this.artist,
    required this.duration,
    required this.position,
    this.positionUpdates,
    required this.fx,
    this.localBackdrop,
    required this.orbit,
    required this.rhythm,
    required this.animate,
    required this.economical,
    required this.fallback,
    this.startupBackdrop,
    this.smoothMediaChanges = false,
    this.prepareWhileHidden = false,
    this.preview = false,
    this.onPalette,
    this.onDisplayable,
    this.visible = true,
    this.artworkPending = false,
    super.key,
  });

  final LyricVisual visual;
  final ui.Image? artwork;
  final String title, artist;
  final Duration duration;
  final ValueGetter<Duration> position;
  final Stream<Duration>? positionUpdates;
  final LyricFxValues fx;
  final DesktopLyricBackdrop? localBackdrop;
  final ValueNotifier<Offset>? orbit;
  final MusicRhythmFrame rhythm;
  final bool animate, economical;
  final Widget fallback;
  final Widget? startupBackdrop;
  final bool smoothMediaChanges, prepareWhileHidden, preview;
  final ValueChanged<Color>? onPalette;
  final VoidCallback? onDisplayable;
  final bool visible, artworkPending;

  @override
  State<MineradioStage> createState() => _MineradioStageState();
}

class _MineradioStageState extends State<MineradioStage>
    with WidgetsBindingObserver {
  static const _system = MethodChannel('com.mesting.music/system_media');
  static const _startupTimeout = Duration(seconds: 7);
  static Future<void>? _platformStartup;

  _StageAssetHost? _host;
  WebViewController? _controller;
  Timer? _throttle;
  Timer? _startupDeadline;
  Timer? _missingArtwork;
  Timer? _firstFrameHold;
  StreamSubscription<Duration>? _positions;
  bool _bridgeReady = false, _frameReady = false, _failed = false;
  bool _viewReady = false;
  bool _needsOpeningCapture = true;
  bool _sending = false, _foreground = true, _coverEncoding = false;
  bool _startupBackdropRemoved = false;
  int _sceneRevision = 0;
  int? _confirmingRevision;
  int? _presentedRevision;
  MemoryImage? _firstFrame;
  bool get _awaitingFrame => _presentedRevision != _sceneRevision;
  bool _tickerEnabled = true, _pending = false, _suspended = false;
  bool _needsOptions = true, _needsCover = true;
  String _cover = '';
  Color? _tint;
  int _artworkGeneration = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _foreground = appWindowCanAnimate(WidgetsBinding.instance.lifecycleState);
    widget.orbit?.addListener(_queueFrame);
    _listenPosition();
    _prepareCover();
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      // Constructing the Pigeon WebView before the callback can synchronously
      // initialize Chromium on Android's UI thread. The Flutter fallback keeps
      // drawing while the platform does the background portion of startup.
      if (!isWindowsDesktop) await (_platformStartup ??= _preparePlatform());
      if (!mounted) return;
      final host = await _StageAssetHost.open();
      if (!mounted) {
        host.close();
        return;
      }
      _host = host;
      final controller = _controller = isWindowsDesktop
          ? WebViewController.fromPlatform(
              WindowsWebViewPlatform.createVisibleController(),
            )
          : WebViewController();
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setBackgroundColor(const Color(0xff07090d));
      await controller.addJavaScriptChannel(
        'MestingStage',
        onMessageReceived: (message) {
          if (!mounted || _failed) return;
          if (message.message.startsWith('error:')) {
            _fail();
          } else if (message.message == 'ready') {
            _bridgeReady = true;
            _queueFrame();
          } else if (message.message.startsWith('frame-ready:')) {
            final revision = int.tryParse(
              message.message.substring('frame-ready:'.length),
            );
            if (revision != null) {
              unawaited(_confirmFirstFrame(controller, revision));
            }
          }
        },
      );
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            return uri != null && host.owns(uri)
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) _fail();
          },
        ),
      );
      if (!mounted) return;
      setState(() => _viewReady = true);
      _startupDeadline = Timer(_startupTimeout, _fail);
      await controller.loadRequest(host.entry);
    } catch (_) {
      _fail();
    }
  }

  Future<void> _confirmFirstFrame(
    WebViewController controller,
    int revision,
  ) async {
    if (revision != _sceneRevision ||
        revision == _presentedRevision ||
        revision == _confirmingRevision ||
        widget.artworkPending ||
        _coverEncoding ||
        _needsCover) {
      return;
    }
    _confirmingRevision = revision;
    MemoryImage? firstFrame;
    try {
      if (isWindowsDesktop &&
          widget.prepareWhileHidden &&
          _needsOpeningCapture &&
          widget.visible) {
        final snapshot = await captureWindowsWebViewFrame(
          controller.platform,
        ).timeout(const Duration(milliseconds: 900));
        if (snapshot != null && mounted) {
          firstFrame = MemoryImage(snapshot);
          await precacheImage(firstFrame, context);
        }
      }
      // JavaScript has rendered with the requested preset and artwork. Wait
      // for Chromium to make that state drawable by the Android platform view.
      if (controller.platform case final AndroidWebViewController android) {
        await _system
            .invokeMethod<void>(
              'awaitLyricsWebViewFrame',
              android.webViewIdentifier,
            )
            .timeout(_startupTimeout);
      }
    } on MissingPluginException {
      // A test or an older embedder can use the JavaScript paint boundary.
    } catch (_) {
      if (!isWindowsDesktop) {
        if (revision == _sceneRevision) _fail();
        return;
      }
    }
    if (!mounted || _failed || revision != _sceneRevision) return;
    _startupDeadline?.cancel();
    _startupDeadline = null;
    _presentedRevision = revision;
    if (widget.visible) _needsOpeningCapture = false;
    setState(() {
      _firstFrame = firstFrame;
      _frameReady = true;
      if (widget.prepareWhileHidden && !_tickerEnabled) {
        _startupBackdropRemoved = true;
      }
    });
    if (firstFrame != null) {
      _firstFrameHold?.cancel();
      _firstFrameHold = Timer(const Duration(milliseconds: 135), () {
        if (mounted) setState(() => _firstFrame = null);
      });
    }
    if (widget.visible) widget.onDisplayable?.call();
    if (widget.prepareWhileHidden && !_tickerEnabled) _queueFrame();
  }

  static Future<void> _preparePlatform() async {
    try {
      await _system
          .invokeMethod<void>('prepareLyricsWebView')
          .timeout(_startupTimeout);
    } on MissingPluginException {
      // Older embedders still use the plugin's own startup.
    }
  }

  void _fail() {
    if (!mounted || _failed) return;
    _startupDeadline?.cancel();
    _host?.close();
    _host = null;
    if (isWindowsDesktop) {
      unawaited(disposeWindowsWebView(_controller?.platform));
    }
    setState(() => _failed = true);
    if (widget.visible) widget.onDisplayable?.call();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _queueFrame();
  }

  @override
  void didUpdateWidget(covariant MineradioStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.orbit != widget.orbit) {
      oldWidget.orbit?.removeListener(_queueFrame);
      widget.orbit?.addListener(_queueFrame);
    }
    if (oldWidget.positionUpdates != widget.positionUpdates) _listenPosition();
    if (!identical(oldWidget.artwork, widget.artwork) ||
        oldWidget.artworkPending != widget.artworkPending) {
      _prepareCover();
    }
    if (oldWidget.visual != widget.visual ||
        oldWidget.localBackdrop?.path != widget.localBackdrop?.path ||
        oldWidget.economical != widget.economical ||
        !mapEquals(oldWidget.fx.shared, widget.fx.shared) ||
        !mapEquals(oldWidget.fx.local, widget.fx.local)) {
      _needsOptions = true;
      _sceneRevision++;
    }
    if (widget.visible && !oldWidget.visible) {
      if (_failed) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && widget.visible) widget.onDisplayable?.call();
        });
      } else if (isWindowsDesktop && widget.prepareWhileHidden) {
        // A warm page can be hidden without updating Flutter's texture.
        // Confirm a newly composited frame for each entrance.
        _sceneRevision++;
        _needsOpeningCapture = true;
      }
    }
    _queueFrame();
  }

  void _listenPosition() {
    unawaited(_positions?.cancel());
    _positions = widget.positionUpdates?.listen(
      (_) => _queueFrame(),
      onError: (Object _) {},
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = appWindowCanAnimate(state);
    _queueFrame();
  }

  void _prepareCover() {
    _missingArtwork?.cancel();
    final generation = ++_artworkGeneration;
    final image = widget.artwork?.clone();
    _sceneRevision++;
    _coverEncoding = image != null;
    if (image == null) {
      void clearArtwork() {
        _cover = '';
        _tint = null;
        _needsCover = true;
        _queueFrame();
      }

      // Decoding the next cover briefly yields null. Keep the last texture
      // while it resolves, with a deadline for genuinely coverless tracks.
      if (widget.smoothMediaChanges && _frameReady && _cover.isNotEmpty) {
        _missingArtwork = Timer(
          const Duration(milliseconds: 700),
          clearArtwork,
        );
      } else {
        clearArtwork();
      }
      return;
    }
    unawaited(() async {
      try {
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final pixels = await image.toByteData();
        if (!mounted || generation != _artworkGeneration) return;
        _tint = pixels == null ? null : _coverTint(pixels);
        if (png == null) {
          _cover = '';
        } else {
          final encoded = base64Encode(
            png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes),
          );
          _cover = 'data:image/png;base64,$encoded';
        }
        if (_tint case final tint?) widget.onPalette?.call(tint);
      } catch (_) {
        // The scene has its own palette when the album has no viable image.
        if (mounted && generation == _artworkGeneration) {
          _cover = '';
          _tint = null;
        }
      } finally {
        image.dispose();
        if (mounted && generation == _artworkGeneration) {
          _coverEncoding = false;
          _needsCover = true;
          _queueFrame();
        }
      }
    }());
  }

  Color? _coverTint(ByteData data) {
    var count = 0.0, r = 0.0, g = 0.0, b = 0.0;
    for (var i = 0; i + 3 < data.lengthInBytes; i += 4 * 29) {
      final red = data.getUint8(i) / 255;
      final green = data.getUint8(i + 1) / 255;
      final blue = data.getUint8(i + 2) / 255;
      final shade = red * .213 + green * .715 + blue * .072;
      if (shade < .14 || shade > .88 || data.getUint8(i + 3) < 140) continue;
      final saturation =
          math.max(red, math.max(green, blue)) -
          math.min(red, math.min(green, blue));
      final weight = .12 + saturation * saturation;
      r += red * weight;
      g += green * weight;
      b += blue * weight;
      count += weight;
    }
    return count == 0
        ? null
        : Color.from(
            alpha: 1,
            red: r / count,
            green: g / count,
            blue: b / count,
          );
  }

  bool get _needsWarmFrame =>
      widget.prepareWhileHidden &&
      (_awaitingFrame || _needsCover || _needsOptions);

  void _queueFrame() {
    if (widget.prepareWhileHidden &&
        _suspended &&
        !_tickerEnabled &&
        !_needsWarmFrame) {
      return;
    }
    _pending = true;
    if (!_bridgeReady || _failed || _sending || _throttle != null) return;
    if ((widget.artworkPending || _coverEncoding) && !_frameReady) return;
    _throttle = Timer(const Duration(milliseconds: 32), () {
      _throttle = null;
      unawaited(_send());
    });
  }

  Future<void> _send() async {
    if (!mounted || _controller == null || _failed) return;
    _sending = true;
    _pending = false;
    try {
      // The dormant renderer may paint a changed preset or cover once.
      // A paused stage retains its texture across every close and reopen.
      if (!_foreground || (!_tickerEnabled && !_needsWarmFrame)) {
        if (!_suspended) {
          _suspended = true;
          await _controller!.runJavaScript('window.mestingStage.pause();');
        }
        return;
      }
      if (_suspended) {
        if (!widget.prepareWhileHidden) _needsOptions = _needsCover = true;
      }
      _suspended = !_tickerEnabled;
      if (_coverEncoding && !_frameReady) return;
      final sendCover = _needsCover && !_coverEncoding;
      final tint = _tint;
      final options = _needsOptions
          ? mineradioOptions(widget.visual, widget.fx, widget.economical)
          : null;
      if (options != null) {
        options['localBackdrop'] = _host?.backdropOptions(widget.localBackdrop);
      }
      final update = <String, Object?>{
        if (_awaitingFrame && !widget.artworkPending && !_coverEncoding)
          'sceneRevision': _sceneRevision,
        'options': ?options,
        if (options != null)
          'animatePreset':
              _frameReady &&
              _tickerEnabled &&
              !MediaQuery.disableAnimationsOf(context),
        if (widget.preview) 'preview': true,
        if (sendCover) ...{
          'artwork': _cover,
          'palette': tint == null
              ? null
              : {
                  'primary': _hex(tint),
                  'secondary': _hex(
                    Color.lerp(tint, const Color(0xff7ca4fe), .42)!,
                  ),
                  'highlight': _hex(Color.lerp(tint, Colors.white, .54)!),
                },
        },
        'orbit': [widget.orbit?.value.dx ?? 0, widget.orbit?.value.dy ?? 0],
        'smoothMediaChanges': widget.smoothMediaChanges,
        if (widget.prepareWhileHidden) 'retainWarmFrame': true,
        'audio': _frequencyFrame(widget.rhythm, widget.fx),
        'media': {
          'title': widget.title,
          'artist': widget.artist,
          'duration': widget.duration.inMilliseconds / 1000,
          'position': widget.position().inMilliseconds / 1000,
        },
        'active': widget.animate && _tickerEnabled && _foreground,
      };
      _needsOptions = false;
      if (sendCover) _needsCover = false;
      await _controller!.runJavaScript(
        'window.mestingStage.update(${jsonEncode(update)});',
      );
      // The spinner and thumbnail fallback remain bounded if the renderer
      // cannot paint a configured preset.
      if (_awaitingFrame && !_coverEncoding && !widget.artworkPending) {
        _startupDeadline ??= Timer(_startupTimeout, _fail);
      }
    } catch (_) {
      _fail();
    } finally {
      _sending = false;
      if (_pending) {
        _queueFrame();
      }
    }
  }

  @override
  void dispose() {
    _missingArtwork?.cancel();
    _firstFrameHold?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    widget.orbit?.removeListener(_queueFrame);
    _throttle?.cancel();
    _startupDeadline?.cancel();
    _host?.close();
    unawaited(_positions?.cancel());
    if (isWindowsDesktop) {
      unawaited(disposeWindowsWebView(_controller?.platform));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final backdrop = widget.prepareWhileHidden
        ? const SizedBox.expand()
        : widget.startupBackdrop;
    if (_failed && isWindowsDesktop) return widget.fallback;
    if (_failed) return backdrop ?? widget.fallback;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (!_viewReady || controller == null) return backdrop ?? widget.fallback;
    return Stack(
      fit: StackFit.expand,
      children: [
        WebViewWidget(controller: controller),
        if (_firstFrame case final frame?)
          Image(image: frame, fit: BoxFit.fill, excludeFromSemantics: true),
        if (backdrop != null &&
            !_startupBackdropRemoved &&
            (!reduceMotion || !_frameReady))
          AnimatedOpacity(
            opacity: _frameReady ? 0 : 1,
            duration: const Duration(milliseconds: 110),
            onEnd: () {
              if (_frameReady) setState(() => _startupBackdropRemoved = true);
            },
            child: backdrop,
          )
        else if (!_frameReady)
          widget.fallback,
      ],
    );
  }
}

String _hex(Color color) =>
    '#${(color.toARGB32() & 0xffffff).toRadixString(16).padLeft(6, '0')}';

Map<String, Object?> _frequencyFrame(
  MusicRhythmFrame rhythm,
  LyricFxValues fx,
) {
  var pulse = rhythm.pulse;
  if (!fx.on(LyricFx.monitor)) {
    pulse = 0;
  } else if (!fx.on(LyricFx.autoTrack)) {
    final from = fx[LyricFx.bandStart] / 512;
    final to = math.max(from, fx[LyricFx.bandEnd] / 512);
    var peak = 0.0;
    for (var i = 0; i <= 8; i++) {
      peak = math.max(peak, rhythm.bandAt(from + (to - from) * i / 8));
    }
    pulse = math.max(pulse * .3, peak);
  }
  pulse =
      ((pulse - fx[LyricFx.threshold] / 100) *
              (fx[LyricFx.sensitivity] / 50) *
              (fx[LyricFx.pulse] / 50))
          .clamp(0.0, 1.0);
  return {
    'subBass': rhythm.bandAt(0),
    'bass': rhythm.bass,
    'lowMid': rhythm.bandAt(.26),
    'mid': rhythm.bandAt(.42),
    'highMid': rhythm.bandAt(.58),
    'presence': rhythm.bandAt(.72),
    'brilliance': rhythm.bandAt(.86),
    'air': rhythm.bandAt(1),
    'treble': rhythm.treble,
    'energy': rhythm.level,
    'beat': rhythm.pulse,
    'kickEnvelope': pulse,
  };
}

// Enum order is pinned to the original JS preset indices from 0 through 12.
Map<String, Object?> mineradioOptions(
  LyricVisual scene,
  LyricFxValues fx,
  bool economical,
) {
  final colors = {
    'sonicGroundBaseColor': LyricFx.groundBase,
    'sonicGroundCoolColor': LyricFx.groundCool,
    'sonicGroundWarmColor': LyricFx.groundWarm,
    'sonicGroundAccentColor': LyricFx.groundAccent,
    'sonicWorkshopBaseColor': LyricFx.workshopBase,
    'sonicWorkshopWarmColor': LyricFx.workshopWarm,
    'sonicWorkshopCoolColor': LyricFx.workshopCool,
    'sonicWorkshopRippleColor': LyricFx.workshopRipple,
    'sonicWorkshopPeakColor': LyricFx.workshopStreak,
  };
  final theme = const [
    '',
    'coral-mirage',
    'ocean-deep',
    'ocean-deep',
    'arctic-aurora',
    'cyber-forest',
    'cyber-forest',
    'minimal-monochrome',
    'neon-tokyo',
    'golden-hour',
    'ember-fire',
    'nocturnal',
  ][fx[LyricFx.workshopTheme].toInt()];
  return {
    'preset': scene.index,
    'performanceQuality': economical ? 'eco' : 'balanced',
    'intensity': fx[LyricFx.intensity],
    'cinemaShake': fx[LyricFx.cinemaShake],
    'depth': fx[LyricFx.depth],
    'coverResolution': fx.coverParticleScale,
    'point': fx[LyricFx.point],
    'speed': fx[LyricFx.speed],
    'twist': fx[LyricFx.twist],
    'color': fx[LyricFx.saturation],
    'scatter': fx[LyricFx.scatter],
    'edge': fx.on(LyricFx.edge),
    'bloom': fx.on(LyricFx.bloom),
    'bloomStrength': fx[LyricFx.bloomStrength],
    'cinema': fx.on(LyricFx.cinema),
    'bgFade': fx[LyricFx.backgroundFade] * (isWindowsDesktop ? 1 : .2),
    'backgroundStarRiver': fx.on(LyricFx.starRiver),
    if (fx.color(LyricFx.tint) case final tint?) ...{
      'visualTintMode': 'custom',
      'visualTintColor': _hex(tint),
    },
    'mestingAlbum': fx.on(LyricFx.albumBackground),
    'mestingAlbumX': fx[LyricFx.albumX],
    'mestingAlbumY': fx[LyricFx.albumY],
    'mestingAlbumZoom': fx[LyricFx.albumZoom],
    'mestingBackgroundOpacity': fx[LyricFx.backgroundOpacity],
    if (fx.color(LyricFx.background) case final background?)
      'mestingBackground': _hex(background),
    'mestingRelief': isWindowsDesktop
        ? fx.coverRelief > 0
        : fx.on(LyricFx.relief),
    'mestingBack': scene.usesArtwork && fx.on(LyricFx.backCover),
    'mestingFloating': fx.on(LyricFx.floating),
    'coverBackdropAdapt': fx.on(LyricFx.coverAdapt),
    'lyricBackgroundAdapt': isWindowsDesktop && !fx.on(LyricFx.backdropAdapt)
        ? 0
        : fx[LyricFx.textAdapt],
    'sonicGroundAmplitude': fx[LyricFx.groundAmplitude],
    'sonicGroundMotionSpeed': fx[LyricFx.groundSpeed],
    'sonicGroundDensity': fx[LyricFx.groundDensity],
    'sonicGroundRange': fx[LyricFx.groundRange],
    'sonicGroundLower': fx[LyricFx.groundLower],
    'sonicGroundDepth': fx[LyricFx.groundDepth],
    'sonicGroundAutoRotate': fx[LyricFx.groundRotate],
    'sonicGroundGlow': fx[LyricFx.groundGlow],
    'sonicGroundSubBass': fx[LyricFx.subBass],
    'sonicGroundBass': fx[LyricFx.bass],
    'sonicGroundLowMid': fx[LyricFx.lowMid],
    'sonicGroundMid': fx[LyricFx.mid],
    'sonicGroundHighMid': fx[LyricFx.highMid],
    'sonicGroundPresence': fx[LyricFx.presence],
    'sonicGroundBrilliance': fx[LyricFx.brilliance],
    'sonicGroundAir': fx[LyricFx.air],
    'sonicGroundFloatingEnabled': fx.on(LyricFx.groundFloat),
    'sonicGroundFloatingIntensity': fx[LyricFx.groundFloatIntensity],
    'sonicGroundFloatingMinSize': fx[LyricFx.groundFloatMin],
    'sonicGroundFloatingMaxSize': fx[LyricFx.groundFloatMax],
    'sonicGroundFloatingSpeed': fx[LyricFx.groundFloatSpeed],
    'sonicGroundFloatingCount': fx[LyricFx.groundFloatCount],
    'sonicGroundColorMode':
        (isWindowsDesktop
            ? fx.on(LyricFx.manualGroundColors)
            : colors.entries
                  .take(4)
                  .any((entry) => fx.color(entry.value) != null))
        ? 'custom'
        : 'cover',
    'sonicWorkshopInputGain': fx[LyricFx.workshopGain],
    'sonicWorkshopAudioIntensity': fx[LyricFx.workshopIntensity],
    'sonicWorkshopResponseRange': fx[LyricFx.workshopRange],
    'sonicWorkshopPeakIntensity': fx[LyricFx.workshopPeak],
    if (theme.isNotEmpty || fx.color(LyricFx.workshopMain) != null)
      'sonicWorkshopColorMode': 'custom',
    if (theme.isNotEmpty) 'sonicWorkshopTheme': theme,
    if (fx.color(LyricFx.workshopMain) case final color?)
      'sonicWorkshopCustomColor': _hex(color),
    for (final entry in colors.entries)
      if (fx.color(entry.value) case final color?) ...{
        entry.key: _hex(color),
        if (entry.key.startsWith('sonicWorkshop')) '${entry.key}Mode': 'custom',
      },
  };
}

/// The original Workshop uses modules and a same-origin frame, and Requiem
/// fetches a point cloud. A per-instance loopback origin serves bundled files
/// with normal WebView origin rules and keeps network access outside the stage.
class _StageAssetHost {
  _StageAssetHost(this._server, this._nonce, this._assets);
  static const _root = 'assets/lyric_stage/sonic_topography/';
  final HttpServer _server;
  final String _nonce;
  final Set<String> _assets;
  DesktopLyricBackdrop? _backdrop;
  int _backdropRevision = 0;

  Map<String, Object>? backdropOptions(DesktopLyricBackdrop? current) {
    if (_backdrop?.path != current?.path) _backdropRevision++;
    _backdrop = current;
    if (current == null) return null;
    return {
      'url': 'local-stage-backdrop/$_backdropRevision',
      'video': current.isVideo,
    };
  }

  Uri get entry => Uri(
    scheme: 'http',
    host: '127.0.0.1',
    port: _server.port,
    path: '/$_nonce/index.html',
  );

  bool owns(Uri uri) =>
      uri.scheme == entry.scheme &&
      uri.host == entry.host &&
      uri.port == entry.port &&
      uri.pathSegments.firstOrNull == _nonce;

  static Future<_StageAssetHost> open() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final nonce = math.Random.secure();
    final secret = base64Url.encode(
      List.generate(18, (_) => nonce.nextInt(256)),
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final host = _StageAssetHost(
      server,
      secret,
      manifest.listAssets().where((path) => path.startsWith(_root)).toSet(),
    );
    server.listen(host._serve);
    return host;
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    try {
      if (request.method != 'GET' ||
          request.uri.pathSegments.firstOrNull != _nonce ||
          request.requestedUri.host != '127.0.0.1') {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final name = request.uri.pathSegments.skip(1).join('/');
      if (_backdrop case final media?
          when name == 'local-stage-backdrop/$_backdropRevision') {
        await _serveBackdrop(request, media);
        return;
      }
      final asset = name == 'assets/skull-decimation-points.bin'
          ? 'assets/lyric_stage/skull-decimation-points.bin'
          : _root + name;
      if (!_assets.contains(asset) &&
          name != 'assets/skull-decimation-points.bin') {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      response.headers.set('X-Content-Type-Options', 'nosniff');
      response.headers.set(
        'Content-Security-Policy',
        "default-src 'self'; script-src 'self' 'unsafe-inline' blob:; "
            "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "
            "media-src 'self' data: blob:; worker-src 'self' blob:; "
            "object-src 'none'; base-uri 'none'; form-action 'none'; frame-src 'self'",
      );
      response.headers.contentType = switch (name.split('.').last) {
        'html' => ContentType.html,
        'js' => ContentType('application', 'javascript', charset: 'utf-8'),
        'css' => ContentType('text', 'css', charset: 'utf-8'),
        'json' => ContentType.json,
        _ => ContentType.binary,
      };
      final bytes = await rootBundle.load(asset);
      response.add(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
      );
    } catch (_) {
      response.statusCode = HttpStatus.notFound;
    } finally {
      try {
        await response.close();
      } on HttpException {
        // The route can close the loopback host while a view is navigating.
      } on SocketException {
        // Closing the local origin also cancels any outstanding asset read.
      }
    }
  }

  Future<void> _serveBackdrop(
    HttpRequest request,
    DesktopLyricBackdrop media,
  ) async {
    final response = request.response;
    final file = File(media.path);
    final length = await file.length();
    var start = 0;
    var end = length;
    final range = request.headers.value(HttpHeaders.rangeHeader);
    if (range != null) {
      final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
      final first = int.tryParse(match?[1] ?? '');
      final last = int.tryParse(match?[2] ?? '');
      start = first ?? (last == null ? length : math.max(length - last, 0));
      if (first != null && last != null) end = math.min(length, last + 1);
      if (start >= end || match == null) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$length');
        return;
      }
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${end - 1}/$length',
      );
    }
    response.headers
      ..set('X-Content-Type-Options', 'nosniff')
      ..set(HttpHeaders.acceptRangesHeader, 'bytes')
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..contentType = ContentType.parse(media.contentType);
    response.contentLength = end - start;
    try {
      await response.addStream(file.openRead(start, end));
    } on IOException {
      // Closing the view or choosing different media can cancel this request.
    }
  }

  void close() {
    unawaited(_server.close(force: true));
  }
}
