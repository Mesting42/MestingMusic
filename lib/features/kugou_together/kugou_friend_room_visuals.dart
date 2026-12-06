import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/playback_providers.dart';
import '../themes/glass_rendering_mode.dart';

import '../../shared/media/persistent_network_image_cache.dart';
import '../../shared/utils/media_uri.dart';
import '../../shared/widgets/artwork_image.dart';

/// Small, immutable visual input shared by the room and its chat overlay.
/// The 64px image is already decoded before this reaches the animation path.
@immutable
class KugouRoomArtwork {
  const KugouRoomArtwork({required this.color, this.background});

  static const fallback = KugouRoomArtwork(color: Color(0xff73839a));
  final Color color;
  final Uint8List? background;

  Color backgroundColor(Brightness brightness) {
    final hsl = HSLColor.fromColor(color);
    return hsl
        .withSaturation(hsl.saturation * .65)
        .withLightness(brightness == Brightness.dark ? .12 : .9)
        .toColor();
  }

  List<Color> get discColors {
    final hsl = HSLColor.fromColor(color);
    final tinted = hsl.withLightness(hsl.lightness.clamp(.44, .68)).toColor();
    return [
      Color.lerp(tinted, Colors.white, .42)!,
      tinted,
      Color.lerp(tinted, Colors.white, .2)!,
    ];
  }
}

typedef KugouRoomImageReader = Future<Uint8List?> Function(String uri);

/// Bounded room-only cache. It reuses the existing validated artwork download
/// cache, including the foreground cover's HD bucket; it never starts a second
/// networking stack or sends account data with public artwork requests.
class KugouRoomArtworkStore {
  KugouRoomArtworkStore({KugouRoomImageReader? readBytes, this.capacity = 8})
    : assert(capacity > 0),
      _readBytes = readBytes ?? _readArtwork;

  final KugouRoomImageReader _readBytes;
  final int capacity;
  final _entries = <String, FutureOr<KugouRoomArtwork>>{};

  Future<KugouRoomArtwork> resolve(String uri) {
    final source = canonicalArtworkUri(uri);
    if (source.isEmpty) return Future.value(KugouRoomArtwork.fallback);
    final identity = artworkContentIdentity(source);
    final cached = _entries.remove(identity);
    if (cached != null) {
      _entries[identity] = cached;
      if (cached is Future<KugouRoomArtwork>) return cached;
      return Future.value(cached);
    }
    late final Future<KugouRoomArtwork> pending;
    pending = _decode(source).then((artwork) {
      // Failed loads remain retryable without evicting a newer pending load.
      if (identical(_entries[identity], pending)) {
        if (artwork.background == null) {
          _entries.remove(identity);
        } else {
          _entries[identity] = artwork;
        }
      }
      return artwork;
    });
    _entries[identity] = pending;
    while (_entries.length > capacity) {
      _entries.remove(_entries.keys.first);
    }
    return pending;
  }

  Future<KugouRoomArtwork> _decode(String source) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      final bytes = await _readBytes(source);
      if (bytes == null || bytes.isEmpty) return KugouRoomArtwork.fallback;
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: 64,
        targetHeight: 64,
        allowUpscaling: false,
      );
      image = (await codec.getNextFrame()).image;
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (rgba == null || png == null) return KugouRoomArtwork.fallback;
      return KugouRoomArtwork(
        color: kugouRoomArtworkColor(rgba.buffer.asUint8List()),
        background: png.buffer.asUint8List(
          png.offsetInBytes,
          png.lengthInBytes,
        ),
      );
    } on Object {
      // A broken/missing image must not break room entry or chat dismissal.
      // Remove the failed identity so a later page entry can retry normally.
      return KugouRoomArtwork.fallback;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  static Future<Uint8List?> _readArtwork(String source) async {
    if (source.startsWith('http://') || source.startsWith('https://')) {
      final file = await persistentNetworkImageCache.resolve(
        cacheKey: 'public-artwork-v1',
        url: sizedArtworkUri(source, width: 768, height: 768),
        deferIndexWrite: true,
      );
      return file?.readAsBytes();
    }
    if (source.startsWith('assets/')) {
      final bytes = await rootBundle.load(source);
      return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
    }
    final uri = Uri.tryParse(source);
    final file = uri?.scheme == 'file' ? File.fromUri(uri!) : File(source);
    return file.readAsBytes();
  }
}

/// Quantized dominant color preserves a cover's hue without letting white
/// lettering or an almost-black border wash the disc back to permanent gray.
/// Work is bounded by the 64px decode and runs only when artwork changes.
Color kugouRoomArtworkColor(Uint8List rgba) {
  final buckets = <int, List<int>>{};
  for (var offset = 0; offset + 3 < rgba.length; offset += 4) {
    if (rgba[offset + 3] < 128) continue;
    final r = rgba[offset], g = rgba[offset + 1], b = rgba[offset + 2];
    final key = ((r >> 4) << 8) | ((g >> 4) << 4) | (b >> 4);
    final bucket = buckets.putIfAbsent(key, () => [0, 0, 0, 0]);
    bucket[0]++;
    bucket[1] += r;
    bucket[2] += g;
    bucket[3] += b;
  }
  var result = KugouRoomArtwork.fallback.color;
  var best = -1.0;
  for (final bucket in buckets.values) {
    final count = bucket[0];
    final color = Color.fromARGB(
      255,
      bucket[1] ~/ count,
      bucket[2] ~/ count,
      bucket[3] ~/ count,
    );
    final hsl = HSLColor.fromColor(color);
    final readable = hsl.lightness > .06 && hsl.lightness < .94;
    final score = count * (.1 + hsl.saturation) * (readable ? 1 : .05);
    if (score > best) {
      best = score;
      result = color;
    }
  }
  return result;
}

final kugouRoomArtworkStore = KugouRoomArtworkStore();

/// Resolving state belongs to the displayed song. A slow result for an earlier
/// cover cannot replace the background after rapid queue changes or disposal.
class KugouRoomVisuals extends StatefulWidget {
  const KugouRoomVisuals({
    required this.uri,
    required this.builder,
    this.store,
    super.key,
  });
  final String uri;
  final KugouRoomArtworkStore? store;
  final Widget Function(BuildContext context, KugouRoomArtwork artwork) builder;

  @override
  State<KugouRoomVisuals> createState() => _KugouRoomVisualsState();
}

class _KugouRoomVisualsState extends State<KugouRoomVisuals> {
  KugouRoomArtwork _artwork = KugouRoomArtwork.fallback;
  int _revision = 0;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(KugouRoomVisuals oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri || oldWidget.store != widget.store) {
      _artwork = KugouRoomArtwork.fallback;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final revision = ++_revision;
    final artwork = await (widget.store ?? kugouRoomArtworkStore).resolve(
      widget.uri,
    );
    if (!mounted || revision != _revision) return;
    setState(() => _artwork = artwork);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _artwork);
}

/// This static raster layer is isolated from lyric ticks and chat transforms.
/// The same backdrop remains behind both modes, with a brightness-aware mask
/// retaining the application's own foreground and glass contrast.
class KugouRoomBackground extends StatelessWidget {
  const KugouRoomBackground({
    required this.artwork,
    this.waiting = false,
    super.key,
  });
  final KugouRoomArtwork artwork;
  final bool waiting;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: artwork.backgroundColor(Brightness.dark)),
          if (artwork.background case final bytes?)
            ClipRect(
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                child: Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  gaplessPlayback: true,
                  excludeFromSemantics: true,
                ),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: waiting
                    ? const [
                        Color(0xD320152D),
                        Color(0xAD211831),
                        Color(0xDF150F20),
                      ]
                    : const [
                        Color(0xA3000000),
                        Color(0x80000000),
                        Color(0xAD000000),
                      ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// On both platforms, only the disc rotates. Keep its last angle on pause.
class KugouSpinningDisc extends ConsumerStatefulWidget {
  const KugouSpinningDisc({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<KugouSpinningDisc> createState() => _KugouSpinningDiscState();
}

class _KugouSpinningDiscState extends ConsumerState<KugouSpinningDisc>
    with SingleTickerProviderStateMixin {
  late final _turns = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 26),
  );

  @override
  Widget build(BuildContext context) {
    final playing = ref.watch(
      playbackStateProvider.select((state) => state.value?.playing ?? false),
    );
    final spin =
        playing &&
        TickerMode.valuesOf(context).enabled &&
        !PlayerMotionPolicy.disabledOf(context);
    if (spin && !_turns.isAnimating) _turns.repeat();
    if (!spin && _turns.isAnimating) _turns.stop();
    return RotationTransition(turns: _turns, child: widget.child);
  }

  @override
  void dispose() {
    _turns.dispose();
    super.dispose();
  }
}
