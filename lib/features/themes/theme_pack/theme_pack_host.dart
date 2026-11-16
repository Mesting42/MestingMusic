import '../glass_rendering_mode.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'theme_pack.dart';
import 'theme_pack_motion.dart';

/// Lives above Navigator so every platform, popup and retained page sees one
/// selection. The navigator child retains its identity throughout the wave.
class ThemePackHost extends ConsumerStatefulWidget {
  const ThemePackHost({required this.child, super.key});
  final Widget child;
  static Future<void> select(BuildContext context, AppThemePack pack) {
    final host = context.findAncestorStateOfType<ThemePackHostState>();
    if (host == null) throw StateError('找不到主题切换入口');
    return host.select(pack);
  }

  @override
  ConsumerState<ThemePackHost> createState() => ThemePackHostState();
}

class ThemePackHostState extends ConsumerState<ThemePackHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave;
  bool _switching = false;

  @override
  void initState() {
    super.initState();
    // Initialize while the element is active, including sessions in which no
    // theme is selected. Lazy initialization in dispose would create a ticker
    // after ancestor lookup has become invalid.
    _wave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );
  }

  Future<void> select(AppThemePack pack) async {
    if (_switching || ref.read(appThemePackProvider) == pack) return;
    // Decode once before entry. Cached atlases are reused by page decorations;
    // changing a theme never waits for network, model loading or audio work.
    if (pack == AppThemePack.bikiniBottom) {
      Object? failure;
      for (final asset in [
        bikiniScenesAsset,
        bikiniCharactersAsset,
        bikiniShorePosesAsset,
      ]) {
        await precacheImage(
          AssetImage(asset),
          context,
          onError: (Object error, StackTrace? _) => failure = error,
        );
        if (!mounted) return;
      }
      if (failure != null) throw StateError('主题素材读取失败，请重试');
    }
    if (!mounted || _switching) return;
    final reduced = GlassMotionPreferences.decorationsDisabledOf(context);
    setState(() => _switching = true);
    try {
      if (!reduced) {
        await _wave
            .animateTo(.5, duration: const Duration(milliseconds: 460))
            .orCancel;
      }
      if (!mounted) return;
      // The new palette is published while the water completely covers the
      // old UI. Persistence failure is surfaced and the old pack stays active.
      await ref.read(appThemePackProvider.notifier).select(pack);
      if (!mounted) return;
      if (!reduced) {
        await _wave
            .animateTo(1, duration: const Duration(milliseconds: 460))
            .orCancel;
      }
    } finally {
      if (mounted) {
        setState(() => _switching = false);
        _wave.value = 0;
      }
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ThemePackInteractionBoundary(
    switching: _switching,
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (_switching)
          Positioned.fill(
            child: AbsorbPointer(
              child: ExcludeSemantics(
                child: RepaintBoundary(
                  child: CustomPaint(painter: ThemePackWavePainter(_wave)),
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class ThemePackWavePainter extends CustomPainter {
  ThemePackWavePainter(this.progress) : super(repaint: progress);
  final Animation<double> progress;
  @override
  void paint(Canvas canvas, Size size) {
    final t = progress.value;
    final opacity = t <= .5 ? 1.0 : ((1 - t) * 2).clamp(0.0, 1.0);
    final y = t <= .5 ? size.height * (1 - t * 2) - 18 * (t * 2) : -18.0;
    final path = Path()
      ..moveTo(0, size.height)
      ..lineTo(0, y);
    for (var x = 0.0; x <= size.width + 10; x += 10) {
      path.lineTo(x, y + 12 * math.sin(x / 65 + t * math.pi * 3));
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(
      path,
      Paint()..color = const Color(0xFF24C5DC).withValues(alpha: opacity),
    );
    for (var i = 0; i < 11; i++) {
      final point = Offset(
        size.width * ((i * .173 + .07) % 1),
        size.height * ((1 - t * 1.7 + i * .137) % 1),
      );
      if (point.dy < y + 16) continue;
      canvas.drawCircle(
        point,
        5 + (i % 4) * 3.0,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5
          ..color = Colors.white.withValues(alpha: .65 * opacity),
      );
    }
  }

  @override
  bool shouldRepaint(ThemePackWavePainter old) => progress != old.progress;
}
