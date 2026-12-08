import '../glass_rendering_mode.dart';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../shared/widgets/beta_root_tab_viewport.dart';
import '../../../shared/widgets/beta_entrance_readiness.dart';
import 'theme_pack.dart';
import 'bikini_pose_mesh.dart';
import 'theme_pack_motion.dart';

enum BikiniScene { discover, profile, music, search, downloads, player }

/// Each composition shares the same atlases and motion lifecycle.
enum BikiniSceneLayout { preview, heading, water, shore, footer }

BikiniScene bikiniSceneForLocation(String location) {
  if (location.contains('download')) return BikiniScene.downloads;
  if (location.contains('search')) return BikiniScene.search;
  if (location.contains('profile') || location.contains('account')) {
    return BikiniScene.profile;
  }
  if (location.contains('player')) return BikiniScene.player;
  if (location.contains('playlist') || location.contains('library')) {
    return BikiniScene.music;
  }
  return BikiniScene.discover;
}

/// A decoration-only slot. It never paints over songs, replaces artwork or
/// intercepts gestures. Owners choose a sliver/header/background slot so lists
/// remain lazy and accessibility text can grow independently of the scenery.
class BikiniSceneHeader extends StatelessWidget {
  const BikiniSceneHeader({this.height = 156, this.scene, super.key});
  final double height;
  final BikiniScene? scene;
  @override
  Widget build(BuildContext context) {
    if (!hasBikiniTheme(context) ||
        MediaQuery.viewInsetsOf(context).bottom > 0) {
      return const SizedBox.shrink();
    }
    final location =
        GoRouter.maybeOf(context)?.routeInformationProvider.value.uri.path ??
        '';
    return SizedBox(
      height: math.min(height, MediaQuery.sizeOf(context).height * .23),
      child: BikiniSceneView(scene: scene ?? bikiniSceneForLocation(location)),
    );
  }
}

/// Maps atlas cells at paint time: the approved image is bundled unchanged.
/// Flutter's image cache shares decoded atlases between all mounted scenes.
class BikiniSceneView extends StatefulWidget {
  const BikiniSceneView({
    this.scene = BikiniScene.discover,
    this.animate = true,
    this.showCharacters = true,
    this.layout = BikiniSceneLayout.preview,
    this.playing = false,
    this.showBeam = true,
    super.key,
  });
  final BikiniScene scene;
  final bool animate;
  final bool showCharacters;
  final bool playing;
  final bool showBeam;
  final BikiniSceneLayout layout;
  @override
  State<BikiniSceneView> createState() => _BikiniSceneViewState();
}

class _BikiniSceneViewState extends State<BikiniSceneView>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _clock;
  final _strumWatch = Stopwatch();
  final _streams = <ImageStream>[];
  final _listeners = <ImageStreamListener>[];
  final _images = <int, ImageInfo>{};
  ValueNotifier<bool>? _paused;
  Animation<double>? _primary, _secondary;
  @visibleForTesting
  bool get motionRunning => _clock.isAnimating;
  @visibleForTesting
  bool get strumming => _strumWatch.isRunning;
  @visibleForTesting
  Duration get strumElapsed => _strumWatch.elapsed;
  bool _enabled = false, _foreground = true, _active = true;

  @override
  void initState() {
    super.initState();
    _clock = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    WidgetsBinding.instance.addObserver(this);
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _foreground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_streams.isEmpty) {
      for (final (index, asset) in [
        bikiniScenesAsset,
        bikiniCharactersAsset,
        bikiniShorePosesAsset,
      ].indexed) {
        final stream = AssetImage(
          asset,
        ).resolve(createLocalImageConfiguration(context));
        final listener = ImageStreamListener(
          (info, _) {
            if (!mounted) return;
            final owned = info.clone();
            setState(() {
              _images.remove(index)?.dispose();
              _images[index] = owned;
            });
          },
          onError: (Object error, StackTrace? stack) {
            // Decorations fail independently; content and controls remain usable.
          },
        );
        _streams.add(stream);
        _listeners.add(listener);
        stream.addListener(listener);
      }
    }
    final paused = ThemePackMotionScope.maybeOf(context);
    if (_paused != paused) {
      _paused?.removeListener(_sync);
      _paused = paused;
      _paused?.addListener(_sync);
    }
    final route = ModalRoute.of(context);
    if (_primary != route?.animation ||
        _secondary != route?.secondaryAnimation) {
      _primary?.removeStatusListener(_status);
      _secondary?.removeStatusListener(_status);
      _primary = route?.animation;
      _secondary = route?.secondaryAnimation;
      _primary?.addStatusListener(_status);
      _secondary?.addStatusListener(_status);
    }
    _enabled =
        widget.animate &&
        !GlassMotionPreferences.decorationsDisabledOf(context) &&
        TickerMode.valuesOf(context).enabled &&
        BetaEntranceReadiness.of(context) &&
        BetaTabVisibility.settledOf(context) &&
        (ModalRoute.isCurrentOf(context) ?? true);
    _sync();
    // Newly mounted render boxes acquire their first visible geometry here.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void didUpdateWidget(BikiniSceneView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate ||
        oldWidget.playing != widget.playing) {
      _enabled =
          widget.animate &&
          !GlassMotionPreferences.decorationsDisabledOf(context) &&
          TickerMode.valuesOf(context).enabled &&
          BetaEntranceReadiness.of(context) &&
          BetaTabVisibility.settledOf(context) &&
          (ModalRoute.isCurrentOf(context) ?? true);
      _sync();
    }
  }

  void _status(AnimationStatus _) => _sync();
  bool _moving(Animation<double>? value) =>
      value?.status == AnimationStatus.forward ||
      value?.status == AnimationStatus.reverse;
  bool get _visible {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return false;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    return rect.overlaps(Offset.zero & MediaQuery.sizeOf(context));
  }

  void _sync() {
    if (!mounted || !_active) return;
    final run =
        _enabled &&
        _foreground &&
        !(_paused?.value ?? false) &&
        !_moving(_primary) &&
        !_moving(_secondary) &&
        _visible;
    if (run && widget.playing) {
      _strumWatch.start();
    } else {
      _strumWatch.stop();
    }
    if (run && !_clock.isAnimating) _clock.repeat();
    if (!run && _clock.isAnimating) _clock.stop();
  }

  @override
  void deactivate() {
    _active = false;
    _clock.stop();
    _strumWatch.stop();
    super.deactivate();
  }

  @override
  void activate() {
    super.activate();
    _active = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _sync();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _sync();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _paused?.removeListener(_sync);
    _primary?.removeStatusListener(_status);
    _secondary?.removeStatusListener(_status);
    for (var i = 0; i < _streams.length; i++) {
      _streams[i].removeListener(_listeners[i]);
    }
    for (final image in _images.values) {
      image.dispose();
    }
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: IgnorePointer(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            RepaintBoundary(
              child: CustomPaint(
                painter: _SceneBackdrop(
                  image: _images[0]?.image,
                  sand: Theme.of(context).colorScheme.surface,
                  scene: widget.scene,
                  layout: widget.layout,
                  dark: Theme.of(context).brightness == Brightness.dark,
                ),
              ),
            ),
            RepaintBoundary(
              child: CustomPaint(
                painter: _SceneLife(
                  atlas: _images[1]?.image,
                  poses: _images[2]?.image,
                  strumWatch: _strumWatch,
                  scene: widget.scene,
                  layout: widget.layout,
                  clock: _clock,
                  dark: Theme.of(context).brightness == Brightness.dark,
                  showCharacters: widget.showCharacters,
                  showBeam: widget.showBeam,
                ),
              ),
            ),
            if (widget.layout == BikiniSceneLayout.heading)
              RepaintBoundary(
                child: CustomPaint(
                  painter: _HeadingBank(
                    sand: Theme.of(context).colorScheme.surface,
                    dark: Theme.of(context).brightness == Brightness.dark,
                    atlas: widget.showCharacters ? _images[1]?.image : null,
                    scene: widget.scene,
                    clock: _clock,
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

Path _bikiniSandBank(Rect bounds, double depth) {
  final x = bounds.width;
  final y = bounds.bottom;
  return _sandBankStart(bounds, depth)
    ..cubicTo(
      x * .72,
      y - depth * 1.01,
      x * .83,
      y - depth * .96,
      x,
      y - depth * .37,
    )
    ..lineTo(x, y)
    ..lineTo(0, y)
    ..close();
}

Path _sandBankStart(Rect bounds, double depth) {
  final x = bounds.width;
  final y = bounds.bottom;
  return Path()
    ..moveTo(0, y - depth * .62)
    ..cubicTo(
      x * .20,
      y - depth * 1.5,
      x * .34,
      y - depth * .12,
      x * .52,
      y - depth * .56,
    );
}

/// Let the fixed sand ridge meet both palms at the original grip line. The
/// center of the ridge rises enough to keep clothing behind it.
Path _headingSandBank(Rect bounds, double depth, Rect sprite, bool patrick) {
  final left = sprite.left + sprite.width * .16;
  final right = sprite.left + sprite.width * .84;
  final center = sprite.center.dx;
  final grip = sprite.top + sprite.height * (patrick ? .817 : .835);
  final waist = sprite.top + sprite.height * (patrick ? .782 : .746);
  final join = bounds.width * .52;
  if (left <= join || sprite.width < 40) return _bikiniSandBank(bounds, depth);
  final bottom = bounds.bottom;
  return _sandBankStart(bounds, depth)
    ..cubicTo(
      join + (left - join) * .5,
      bottom - depth * .66,
      left - (left - join) * .4,
      grip,
      left,
      grip,
    )
    ..cubicTo(
      left + (center - left) * .4,
      grip,
      center - (center - left) * .42,
      waist,
      center,
      waist,
    )
    ..cubicTo(
      center + (right - center) * .42,
      waist,
      right - (right - center) * .4,
      grip,
      right,
      grip,
    )
    ..cubicTo(
      right + (bounds.width - right) * .4,
      grip,
      bounds.width - (bounds.width - right) * .28,
      bottom - depth * .50,
      bounds.width,
      bottom - depth * .37,
    )
    ..lineTo(bounds.width, bottom)
    ..lineTo(0, bottom)
    ..close();
}

void _paintBikiniSand(
  Canvas canvas,
  Rect bounds,
  double depth,
  Color sand,
  bool dark, {
  Path? bank,
}) {
  canvas.drawPath(
    bank ?? _bikiniSandBank(bounds, depth),
    Paint()
      ..shader =
          LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(sand, const Color(0xFFCB9954), dark ? .12 : .25)!,
              sand,
            ],
          ).createShader(
            Rect.fromLTWH(0, bounds.bottom - depth, bounds.width, depth),
          ),
  );
}

/// Paint the original atlas frame once. The sand hides the waist while a
/// curved mask reveals the forearms and hands at their original coordinates.
class _HeadingBank extends CustomPainter {
  _HeadingBank({
    required this.sand,
    required this.dark,
    required this.atlas,
    required this.scene,
    required this.clock,
  }) : super(repaint: clock);
  final Color sand;
  final bool dark;
  final ui.Image? atlas;
  final BikiniScene scene;
  final Animation<double> clock;

  @override
  void paint(Canvas canvas, Size size) {
    const depth = 38.0;
    final bounds = Offset.zero & size;
    if (size.isEmpty) return;
    final image = atlas;
    if (image == null) {
      _paintBikiniSand(canvas, bounds, depth, sand, dark);
      return;
    }
    final patrick = scene == BikiniScene.profile || scene == BikiniScene.music;
    final row = patrick ? 1 : 0;
    final edge = math.min(size.height * .53, math.min(118.0, size.width * .31));
    final sprite = Rect.fromLTWH(
      size.width - edge - 16,
      size.height - edge - 5,
      edge,
      edge,
    );
    final bank = _headingSandBank(bounds, depth, sprite, patrick);
    _paintBikiniSand(canvas, bounds, depth, sand, dark, bank: bank);
    final breath = .7 * math.sin(clock.value * math.pi * 6 + row);
    final dest = sprite.shift(Offset(0, breath));
    final aboveSand = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(bounds)
      ..addPath(bank, Offset.zero);
    final visible = Path.combine(
      PathOperation.union,
      aboveSand,
      _headingForearms(dest, patrick: patrick),
    );
    canvas.save();
    canvas.clipPath(visible);
    _paintCharacterFrame(canvas, image, row, clock.value, dest);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HeadingBank old) =>
      sand != old.sand ||
      dark != old.dark ||
      atlas != old.atlas ||
      scene != old.scene ||
      clock != old.clock;
}

/// Trace from the wrist to the inner side of each palm in atlas coordinates.
/// The sprite alpha supplies the outside edge. The inner curves follow the
/// hand/clothing boundary across all expression frames.
Path _headingForearms(Rect dest, {required bool patrick}) {
  final arms = Path();
  for (final mirror in [false, true]) {
    // Each atlas cell is 362px; the image rect skips a 2px gutter on each side.
    final scale = dest.width / 358;
    double x(double pixel) => mirror
        ? dest.right - (pixel - 2) * scale
        : dest.left + (pixel - 2) * scale;
    double y(double pixel) => dest.top + (pixel - 2) * scale;
    final (arm, wrist, palm) = patrick
        ? (mirror ? 94.0 : 91.0, mirror ? 96.0 : 95.0, mirror ? 102.0 : 101.0)
        : (mirror ? 54.0 : 53.0, 64.0, mirror ? 91.0 : 93.0);
    arms
      ..moveTo(x(2), y(186))
      ..lineTo(x(arm + 22), y(186))
      ..cubicTo(x(arm + 17), y(237), x(arm), y(260), x(arm), y(277))
      ..cubicTo(x(arm), y(290), x(wrist), y(289), x(wrist + 3), y(294))
      ..cubicTo(x(palm - 11), y(294), x(palm), y(305), x(palm), y(315))
      ..cubicTo(x(palm), y(328), x(palm - 12), y(340), x(palm - 20), y(347))
      ..lineTo(x(2), y(347))
      ..close();
  }
  return arms;
}

void _paintCharacterFrame(
  Canvas canvas,
  ui.Image image,
  int row,
  double clock,
  Rect dest,
) {
  final cell = Size(image.width / 4, image.height / 3);
  final frame = Rect.fromLTWH(
    bikiniBlinkFrame(clock * 12, row) * cell.width,
    row * cell.height,
    cell.width,
    cell.height,
  ).deflate(2);
  // Patrick's head starts above the uniform row boundary. Use the clear band
  // at atlas y=354 to divide the two sprites, and preserve the original scale
  // and wrist coordinates when extending or shortening their draw rects.
  final top = row == 1 ? cell.height - 8 : frame.top;
  final bottom = row == 0 ? cell.height - 8 : frame.bottom;
  final scaleY = dest.height / frame.height;
  canvas.drawImageRect(
    image,
    Rect.fromLTRB(frame.left, top, frame.right, bottom),
    Rect.fromLTRB(
      dest.left,
      dest.top + (top - frame.top) * scaleY,
      dest.right,
      dest.bottom + (bottom - frame.bottom) * scaleY,
    ),
    Paint()..filterQuality = FilterQuality.low,
  );
}

class _SceneBackdrop extends CustomPainter {
  _SceneBackdrop({
    required this.image,
    required this.sand,
    required this.scene,
    required this.layout,
    required this.dark,
  });
  final ui.Image? image;
  final Color sand;
  final BikiniScene scene;
  final BikiniSceneLayout layout;
  final bool dark;

  Rect _cell(ui.Image image, BikiniScene scene) {
    final w = image.width / 2;
    final h = image.height / 3;
    return Rect.fromLTWH(
      (scene.index % 2) * w,
      (scene.index ~/ 2) * h,
      w,
      h,
    ).deflate(1);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    switch (layout) {
      case BikiniSceneLayout.water:
        _paintWater(canvas, bounds);
      case BikiniSceneLayout.shore:
      case BikiniSceneLayout.footer:
        _paintTerrain(canvas, bounds);
        _paintBikiniSand(canvas, bounds, 14, sand, dark);
      case BikiniSceneLayout.heading:
      case BikiniSceneLayout.preview:
        canvas.drawRect(bounds, Paint()..color = const Color(0xFF30C9E1));
        final heading = layout == BikiniSceneLayout.heading;
        final atlas = image;
        if (atlas != null) {
          // The left-hand house leaves room for a character on the right.
          final src = _cell(atlas, heading ? BikiniScene.discover : scene);
          // The discover masthead reserves clear water behind its title.
          final clearTitle =
              heading &&
              (scene == BikiniScene.discover || scene == BikiniScene.profile);
          final water = clearTitle
              ? Rect.fromLTRB(0, size.height * .18, size.width, size.height)
              : bounds;
          final fit = clearTitle ? BoxFit.fill : BoxFit.cover;
          final fitted = applyBoxFit(fit, src.size, water.size);
          final align = heading ? Alignment.bottomCenter : Alignment.center;
          canvas.drawImageRect(
            atlas,
            align.inscribe(fitted.source, src),
            water,
            Paint()..filterQuality = FilterQuality.low,
          );
        }
        if (dark) {
          canvas.drawRect(bounds, Paint()..color = const Color(0x7A05232F));
        }
    }
  }

  void _paintWater(Canvas canvas, Rect bounds) {
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF0A394B), Color(0xFF245663), Color(0xFF294D59)]
              : const [Color(0xFF28C5EC), Color(0xFF65D4EC), Color(0xFFBCEEF2)],
          stops: const [0, .40, .80],
        ).createShader(bounds),
    );
    final atlas = image;
    if (atlas == null) return;
    final cell = _cell(atlas, BikiniScene.player);
    final src = Rect.fromLTWH(
      cell.left,
      cell.top,
      cell.width,
      cell.height * .50,
    );
    final height = math.min(bounds.width * .46, bounds.height * .46);
    _paintFadedAtlas(
      canvas,
      atlas,
      src,
      Rect.fromLTWH(0, 0, bounds.width, height),
      const [Colors.white, Colors.white, Colors.transparent],
      dark ? .30 : .83,
    );
  }

  void _paintTerrain(Canvas canvas, Rect bounds) {
    final atlas = image;
    if (atlas == null) return;
    final cell = _cell(atlas, BikiniScene.player);
    final footer = layout == BikiniSceneLayout.footer;
    final src = Rect.fromLTWH(
      cell.left,
      cell.top + cell.height * (footer ? .80 : .60),
      cell.width,
      cell.height * (footer ? .20 : .40),
    );
    final height = math.min(bounds.height, bounds.width * (footer ? .10 : .20));
    _paintFadedAtlas(
      canvas,
      atlas,
      src,
      Rect.fromLTWH(0, bounds.bottom - height, bounds.width, height),
      const [Colors.transparent, Colors.white, Colors.white],
      dark ? .43 : 1,
    );
  }

  /// The edge feather belongs to the cached backdrop, away from the
  /// characters' animated repaint boundary.
  void _paintFadedAtlas(
    Canvas canvas,
    ui.Image atlas,
    Rect src,
    Rect dest,
    List<Color> mask,
    double opacity,
  ) {
    canvas.saveLayer(
      dest,
      Paint()..color = Colors.white.withValues(alpha: opacity),
    );
    canvas.drawImageRect(
      atlas,
      src,
      dest,
      Paint()..filterQuality = FilterQuality.low,
    );
    canvas.drawRect(
      dest,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: mask,
          stops: const [0, .42, 1],
        ).createShader(dest),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SceneBackdrop old) =>
      image != old.image ||
      sand != old.sand ||
      scene != old.scene ||
      layout != old.layout ||
      dark != old.dark;
}

@visibleForTesting
int bikiniBlinkFrame(double seconds, int character) {
  final period = character == 0 ? 4.0 : 6.0;
  final phase = (seconds + character * 1.7) % period;
  if (phase < period - .3) return 0;
  if (phase < period - .2) return 1;
  if (phase < period - .1) return 2;
  return 3;
}

class _SceneLife extends CustomPainter {
  _SceneLife({
    required this.atlas,
    required this.poses,
    required this.strumWatch,
    required this.scene,
    required this.clock,
    required this.layout,
    required this.dark,
    required this.showCharacters,
    required this.showBeam,
  }) : super(repaint: clock);
  final ui.Image? atlas;
  final ui.Image? poses;
  final Stopwatch strumWatch;
  final BikiniScene scene;
  final Animation<double> clock;
  final BikiniSceneLayout layout;
  final bool dark;
  final bool showCharacters;
  final bool showBeam;
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (layout == BikiniSceneLayout.shore ||
        layout == BikiniSceneLayout.footer) {
      _characters(canvas, size);
      return;
    }
    final t = clock.value;
    final ink = Paint()
      ..color = Colors.white.withValues(alpha: dark ? .12 : .23)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (var i = 0; i < 5; i++) {
      final p = (t + i * .19) % 1;
      canvas.drawCircle(
        Offset(size.width * (.12 + i * .18), size.height * (1 - p)),
        2.5 + i % 3 * 1.5,
        ink,
      );
    }
    // Light is vector paint: no blur, runtime fragment shader or video decoder.
    if (showBeam) {
      final beamX = size.width * (.25 + .025 * math.sin(t * math.pi * 2));
      canvas.drawPath(
        Path()
          ..moveTo(beamX, 0)
          ..lineTo(beamX + 16, 0)
          ..lineTo(beamX + 80, size.height)
          ..lineTo(beamX + 35, size.height)
          ..close(),
        Paint()..color = Colors.white.withValues(alpha: .055),
      );
    }
    if (layout != BikiniSceneLayout.water) {
      _jellyfish(
        canvas,
        Offset(
          size.width * .63 + 5 * math.sin(t * math.pi * 2),
          22 + 4 * math.cos(t * math.pi * 2),
        ),
      );
    }
    _characters(canvas, size);
  }

  void _characters(Canvas canvas, Size size) {
    final image = atlas;
    if (image == null ||
        !showCharacters ||
        layout == BikiniSceneLayout.heading) {
      return;
    }
    final t = clock.value;
    final shorePoses = poses;
    if (shorePoses != null) {
      if (layout == BikiniSceneLayout.shore) {
        final edge = math.min(size.height, size.width * .24);
        _drawPose(canvas, shorePoses, 1, 9, size.height - edge, edge);
        _drawPose(
          canvas,
          shorePoses,
          2,
          size.width - edge - 9,
          size.height - edge,
          edge,
        );
        return;
      }
      if (layout == BikiniSceneLayout.footer && scene == BikiniScene.discover) {
        final edge = math.min(size.height * 1.10, size.width * .35);
        _drawPose(canvas, shorePoses, 0, 9, size.height - edge + 5, edge);
        return;
      }
    }
    final character = switch (scene) {
      BikiniScene.profile || BikiniScene.music => 1,
      BikiniScene.search => 2,
      _ => 0,
    };
    final edge = switch (layout) {
      BikiniSceneLayout.shore => math.min(
        size.height - 3,
        math.min(100.0, size.width * .25),
      ),
      BikiniSceneLayout.footer => math.min(
        size.height - 3,
        math.min(76.0, size.width * .21),
      ),
      _ => math.min(size.height * .72, math.min(126.0, size.width * .29)),
    };
    if (edge <= 0) return;
    void drawCharacter(int row, double left, double scale) {
      final breath = 1.1 * math.sin(t * math.pi * 6 + row);
      final dst = Rect.fromLTWH(
        left,
        size.height - edge * scale - 3 + breath,
        edge * scale,
        edge * scale,
      );
      _paintCharacterFrame(canvas, image, row, t, dst);
    }

    switch (layout) {
      case BikiniSceneLayout.shore:
        drawCharacter(0, 14, .94);
        drawCharacter(1, size.width - edge - 14, 1);
      case BikiniSceneLayout.footer:
        if (scene == BikiniScene.profile) {
          drawCharacter(2, size.width - edge - 12, 1);
        } else if (scene == BikiniScene.discover) {
          drawCharacter(1, 12, 1);
        }
      default:
        drawCharacter(character, size.width - edge - 16, 1);
        if (scene == BikiniScene.player && size.width > 280) {
          drawCharacter(1, 14, .82);
        }
    }
  }

  void _drawPose(
    Canvas canvas,
    ui.Image image,
    int cell,
    double x,
    double y,
    double edge,
  ) {
    paintBikiniPose(
      canvas,
      image,
      cell,
      Rect.fromLTWH(x, y, edge, edge),
      strum: cell == 1
          ? math.sin(strumWatch.elapsedMicroseconds / 1000000 * math.pi * 4)
          : 0,
    );
  }

  void _jellyfish(Canvas canvas, Offset center) {
    final paint = Paint()..color = const Color(0xCDE9A2D2);
    canvas.drawArc(
      Rect.fromCenter(center: center, width: 21, height: 16),
      math.pi,
      math.pi,
      true,
      paint,
    );
    final line = Paint()
      ..color = const Color(0xAAA968A6)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < 3; i++) {
      final x = center.dx - 6 + i * 6;
      canvas.drawPath(
        Path()
          ..moveTo(x, center.dy)
          ..quadraticBezierTo(x + 4, center.dy + 8, x, center.dy + 13),
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_SceneLife old) =>
      atlas != old.atlas ||
      poses != old.poses ||
      scene != old.scene ||
      clock != old.clock ||
      layout != old.layout ||
      dark != old.dark ||
      showCharacters != old.showCharacters;
}
