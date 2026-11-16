import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme_pack.dart';

/// Paint once behind the conversation. Scrolling and keyboard input do not
/// drive an animation or put a filter over the message list.
class BikiniChatBackdrop extends StatelessWidget {
  const BikiniChatBackdrop({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!hasBikiniTheme(context)) return child;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _SeafloorPainter(Theme.of(context).brightness),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class BikiniChatBubble extends StatelessWidget {
  const BikiniChatBubble({required this.mine, required this.child, super.key});

  final bool mine;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final (fill, outline, ink) = switch ((mine, dark)) {
      (true, false) => (
        const Color(0xFFFFDF72),
        const Color(0xFFAC6F16),
        const Color(0xFF382500),
      ),
      (true, true) => (
        const Color(0xFF634616),
        const Color(0xFFF3BB5E),
        const Color(0xFFFFF2C5),
      ),
      (false, false) => (
        const Color(0xFFFFCCC1),
        const Color(0xFFAF5A58),
        const Color(0xFF542B30),
      ),
      (false, true) => (
        const Color(0xFF6B3B48),
        const Color(0xFFFA9F9C),
        const Color(0xFFFFE3DF),
      ),
    };
    return CustomPaint(
      painter: _BubblePainter(mine: mine, fill: fill, outline: outline),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 76),
        child: Padding(
          // The protrusions and pores stay in the margin. The safe rectangle
          // accommodates wrapping text, rich cards and unmasked images.
          padding: EdgeInsets.fromLTRB(20, mine ? 12 : 20, 20, mine ? 12 : 15),
          child: DefaultTextStyle.merge(
            style: TextStyle(color: ink),
            child: IconTheme.merge(
              data: IconThemeData(color: ink),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

class BikiniChatTimestamp extends StatelessWidget {
  const BikiniChatTimestamp(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!hasBikiniTheme(context)) {
      return Text(label, style: theme.textTheme.labelSmall);
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        child: Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _BubblePainter extends CustomPainter {
  const _BubblePainter({
    required this.mine,
    required this.fill,
    required this.outline,
  });

  final bool mine;
  final Color fill, outline;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width;
    final height = size.height;
    if (width < 32 || height < 26) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(8)),
        Paint()..color = fill,
      );
      return;
    }
    final shape = mine ? _sponge(width, height) : _starfish(width, height);
    canvas.drawPath(shape, Paint()..color = fill);
    canvas.drawPath(
      shape,
      Paint()
        ..color = outline
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.25,
    );
    final spots = Paint()..color = outline.withValues(alpha: .37);
    if (mine) {
      canvas.drawOval(
        Rect.fromCenter(center: Offset(width - 10, 14), width: 6, height: 8),
        spots,
      );
      canvas.drawCircle(Offset(width - 9, height - 13), 2, spots);
      canvas.drawCircle(Offset(10, height - 14), 3.5, spots);
    } else {
      canvas.drawCircle(const Offset(12, 17), 2, spots);
      canvas.drawCircle(Offset(width - 12, height - 15), 2.7, spots);
    }
  }

  Path _sponge(double w, double h) => Path()
    ..moveTo(12, 3)
    ..quadraticBezierTo(w * .19, 0, w * .25, 3)
    ..quadraticBezierTo(w * .36, 6, w * .45, 3)
    ..quadraticBezierTo(w * .56, 0, w * .66, 3)
    ..quadraticBezierTo(w * .80, 6, w * .88, 3)
    ..quadraticBezierTo(w - 2, 0, w - 3, 12)
    ..cubicTo(w - 6, h * .38, w, h * .53, w - 3, h - 14)
    ..quadraticBezierTo(w - 3, h - 8, w - 1, h - 5)
    ..quadraticBezierTo(w - 6, h - 4, w - 11, h - 6)
    ..quadraticBezierTo(w * .80, h - 1, w * .68, h - 3)
    ..quadraticBezierTo(w * .56, h - 6, w * .43, h - 3)
    ..quadraticBezierTo(w * .27, h, w * .14, h - 3)
    ..quadraticBezierTo(1, h - 2, 3, h - 13)
    ..cubicTo(6, h * .55, 1, h * .46, 3, 13)
    ..quadraticBezierTo(1, 3, 12, 3)
    ..close();

  Path _starfish(double w, double h) {
    final center = w * .48;
    return Path()
      ..moveTo(center - 12, 12)
      ..cubicTo(center - 8, 10, center - 7, 2, center, 2)
      ..cubicTo(center + 7, 2, center + 8, 10, center + 12, 12)
      ..cubicTo(center + 21, 16, w - 9, 9, w - 3, 15)
      ..quadraticBezierTo(w + 2, 22, w - 8, 28)
      ..cubicTo(w - 10, h * .55, w - 9, h - 19, w - 7, h - 14)
      ..quadraticBezierTo(w + 1, h + 1, w - 15, h - 2)
      ..cubicTo(w - 24, h - 5, center + 16, h - 7, center, h - 6)
      ..cubicTo(center - 14, h - 7, 25, h - 5, 16, h - 2)
      ..quadraticBezierTo(0, h + 1, 6, h - 14)
      ..cubicTo(9, h - 21, 9, h * .56, 7, 28)
      ..quadraticBezierTo(-2, 23, 2, 16)
      ..cubicTo(6, 8, center - 23, 13, center - 11, 9)
      ..close();
  }

  @override
  bool shouldRepaint(_BubblePainter old) =>
      mine != old.mine || fill != old.fill || outline != old.outline;
}

class _SeafloorPainter extends CustomPainter {
  const _SeafloorPainter(this.brightness);

  final Brightness brightness;

  @override
  void paint(Canvas canvas, Size size) {
    final dark = brightness == Brightness.dark;
    final bounds = Offset.zero & size;
    final palette = dark
        ? const [Color(0xFF0E3548), Color(0xFF164C55), Color(0xFF204D50)]
        : const [Color(0xFFB6E8F4), Color(0xFFD9F4EE), Color(0xFFC1EDE6)];
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: palette,
        ).createShader(bounds),
    );

    final w = size.width;
    final h = size.height;
    final waterInk = Paint()
      ..color = dark ? const Color(0x4972CBD9) : const Color(0x5E54ABC3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    for (final (x, y, radius) in const [
      (.15, .16, 18.0),
      (.84, .26, 28.0),
      (.19, .57, 26.0),
      (.81, .72, 20.0),
    ]) {
      canvas.save();
      canvas.translate(w * x, h * y);
      for (var petal = 0; petal < 5; petal++) {
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(0, -radius * .67),
            width: radius * .66,
            height: radius * .91,
          ),
          waterInk,
        );
        canvas.rotate(math.pi * .4);
      }
      canvas.restore();
    }
    for (final (x, y, radius) in const [
      (.06, .40, 6.0),
      (.10, .44, 3.0),
      (.93, .49, 5.0),
      (.96, .54, 3.0),
      (.36, .73, 4.0),
    ]) {
      canvas.drawCircle(Offset(w * x, h * y), radius, waterInk);
    }

    final sand = Path()
      ..moveTo(0, h * .92)
      ..cubicTo(w * .29, h * .83, w * .62, h * .98, w, h * .89)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(
      sand,
      Paint()..color = dark ? const Color(0xFF394C49) : const Color(0xFFF5E9C7),
    );
    final kelp = Paint()
      ..color = dark ? const Color(0xFF438478) : const Color(0xFF85BDB2)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    for (final (x, direction) in const [(.07, 1.0), (.93, -1.0)]) {
      final base = w * x;
      canvas.drawPath(
        Path()
          ..moveTo(base, h * .96)
          ..quadraticBezierTo(base + 14 * direction, h * .88, base, h * .82)
          ..moveTo(base, h * .96)
          ..quadraticBezierTo(
            base - 12 * direction,
            h * .92,
            base - 9 * direction,
            h * .87,
          )
          ..moveTo(base, h * .96)
          ..quadraticBezierTo(
            base + 22 * direction,
            h * .93,
            base + 19 * direction,
            h * .88,
          ),
        kelp,
      );
    }
  }

  @override
  bool shouldRepaint(_SeafloorPainter old) => brightness != old.brightness;
}
