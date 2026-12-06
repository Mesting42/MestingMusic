part of 'kugou_listening_profile_pages.dart';

class _ReportPoint {
  const _ReportPoint(this.label, this.seconds);
  final String label;
  final int? seconds;
}

/// Keep the upstream clock/date keys when positioning points. Sparse results
/// retain missing values, while an actual returned zero draws at the baseline.
List<_ReportPoint> _reportPoints(KugouListeningStatistics statistics) {
  final rows = statistics.series;
  if (statistics.period == KugouListenPeriod.day) {
    final byHour = <int, Map<String, dynamic>>{};
    for (var index = 0; index < rows.length; index++) {
      final rawClock = rows[index]['clock'];
      final hour = rawClock == null
          ? index
          : int.tryParse('$rawClock'.split(':').first);
      if (hour != null && hour >= 0 && hour <= 24) byHour[hour] = rows[index];
    }
    return [
      for (var hour = 0; hour <= (byHour.containsKey(24) ? 24 : 23); hour++)
        _ReportPoint(
          '$hour点',
          kugouNonnegative(byHour[hour]?['listen_duration']),
        ),
    ];
  }
  if (statistics.period == KugouListenPeriod.week) {
    final byDate = {
      for (final row in rows)
        if (row['date'] != null) '${row['date']}': row,
    };
    return List.generate(7, (index) {
      final date = DateTime(
        statistics.date.year,
        statistics.date.month,
        statistics.date.day + index,
      );
      final key =
          '${date.year}${date.month.toString().padLeft(2, '0')}${date.day.toString().padLeft(2, '0')}';
      final row = byDate.isEmpty
          ? index < rows.length
                ? rows[index]
                : null
          : byDate[key];
      return _ReportPoint(
        '周${const ['一', '二', '三', '四', '五', '六', '日'][index]}',
        kugouNonnegative(row?['listen_duration']),
      );
    });
  }
  if (statistics.period == KugouListenPeriod.month) {
    final byMonth = {for (final row in rows) '${row['month']}': row};
    return List.generate(6, (index) {
      final date = DateTime(
        statistics.readAt.year,
        statistics.readAt.month - 5 + index,
      );
      final key = '${date.year}${date.month.toString().padLeft(2, '0')}01';
      return _ReportPoint(
        '${date.month}月',
        kugouNonnegative(byMonth[key]?['listen_duration']),
      );
    });
  }
  return const [];
}

/// The official day/month views use columns; week uses a smooth blue line.
/// Repainting this small canvas is isolated from the report's account reader.
class _ReportTimeline extends StatefulWidget {
  const _ReportTimeline({required this.statistics});
  final KugouListeningStatistics statistics;
  @override
  State<_ReportTimeline> createState() => _ReportTimelineState();
}

class _ReportTimelineState extends State<_ReportTimeline> {
  late List<_ReportPoint> _points;
  int _selected = 0;

  @override
  void initState() {
    super.initState();
    _reset();
  }

  @override
  void didUpdateWidget(_ReportTimeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.statistics, widget.statistics)) {
      _reset();
    }
  }

  void _reset() {
    _points = _reportPoints(widget.statistics);
    _selected = 0;
    if (widget.statistics.period == KugouListenPeriod.month) {
      final index = _points.indexWhere(
        (point) => point.label == '${widget.statistics.date.month}月',
      );
      if (index >= 0) _selected = index;
      return;
    }
    for (var index = 1; index < _points.length; index++) {
      if ((_points[index].seconds ?? -1) > (_points[_selected].seconds ?? -1)) {
        _selected = index;
      }
    }
  }

  void _select(int index) {
    if (index >= 0 && index < _points.length && index != _selected) {
      setState(() => _selected = index);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_points.isEmpty) return const SizedBox.shrink();
    final skin = KugouStatisticsAppearance.of(context);
    final selected = _points[_selected];
    final value = selected.seconds == null
        ? '官方暂未返回'
        : kugouDuration(selected.seconds);
    String spokenValue(int index) =>
        '${_points[index].label}，${_points[index].seconds == null ? '官方暂未返回' : kugouDuration(_points[index].seconds)}';
    final scale = MediaQuery.textScalerOf(context);
    final font = Theme.of(context).textTheme.bodySmall ?? const TextStyle();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          label: '听歌时长图表',
          value: '${selected.label}，$value',
          increasedValue: _selected < _points.length - 1
              ? spokenValue(_selected + 1)
              : null,
          decreasedValue: _selected > 0 ? spokenValue(_selected - 1) : null,
          onIncrease: _selected < _points.length - 1
              ? () => _select(_selected + 1)
              : null,
          onDecrease: _selected > 0 ? () => _select(_selected - 1) : null,
          child: LayoutBuilder(
            builder: (context, constraints) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) {
                final plot = _ReportChartPainter.plot(
                  Size(constraints.maxWidth, 150 + scale.scale(10)),
                );
                final fraction =
                    ((details.localPosition.dx - plot.left) / plot.width).clamp(
                      0.0,
                      1.0,
                    );
                final index = widget.statistics.period == KugouListenPeriod.week
                    ? (fraction * (_points.length - 1)).round()
                    : (fraction * _points.length).floor().clamp(
                        0,
                        _points.length - 1,
                      );
                _select(index);
              },
              child: RepaintBoundary(
                child: SizedBox(
                  key: const ValueKey('kugou-report-chart'),
                  height: 150 + scale.scale(10),
                  child: CustomPaint(
                    painter: _ReportChartPainter(
                      points: _points,
                      selected: _selected,
                      line: widget.statistics.period == KugouListenPeriod.week,
                      skin: skin,
                      font: font,
                      scaler: scale,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // This expandable text provides every clock value to assistive readers
        // and an exact-duration alternative to tapping a small plotted mark.
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          dense: true,
          title: const Text('查看时长明细', style: TextStyle(fontSize: 12)),
          children: [
            for (var index = 0; index < _points.length; index++)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                selected: index == _selected,
                onTap: () => _select(index),
                title: Text(_points[index].label),
                subtitle: Text(
                  _points[index].seconds == null
                      ? '官方暂未返回'
                      : kugouDuration(_points[index].seconds),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _ReportChartPainter extends CustomPainter {
  const _ReportChartPainter({
    required this.points,
    required this.selected,
    required this.line,
    required this.skin,
    required this.font,
    required this.scaler,
  });
  final List<_ReportPoint> points;
  final int selected;
  final bool line;
  final KugouStatisticsSkin skin;
  bool get dark => skin.isDarkSurface;
  final TextStyle font;
  final TextScaler scaler;

  static Rect plot(Size size) =>
      Rect.fromLTRB(12, 38, size.width - 12, size.height - 30);

  TextPainter _text(String text, {Color? color, double size = 10}) =>
      TextPainter(
        text: TextSpan(
          text: text,
          style: font.copyWith(fontSize: size, color: color ?? skin.mutedInk),
        ),
        textDirection: TextDirection.ltr,
        textScaler: scaler,
        maxLines: 1,
      )..layout();

  @override
  void paint(Canvas canvas, Size size) {
    if (points.isEmpty) return;
    final bounds = plot(size);
    final maximum = math.max(
      1,
      points.map((point) => point.seconds ?? 0).fold<int>(0, math.max),
    );
    final grid = Paint()
      ..color = dark
          ? Colors.white.withValues(alpha: .18)
          : const Color(0xFFCCCCCC)
      ..strokeWidth = .5;
    for (var index = 0; index <= 2; index++) {
      final y = bounds.top + bounds.height * index / 2;
      canvas.drawLine(Offset(bounds.left, y), Offset(bounds.right, y), grid);
    }
    final maxLabel = _text(
      maximum < 60 ? '$maximum秒' : '${(maximum / 60).ceil()}分钟',
      size: 9,
    );
    maxLabel.paint(
      canvas,
      Offset(bounds.left, bounds.top - maxLabel.height - 2),
    );

    Offset point(int index) => Offset(
      line
          ? bounds.left + bounds.width * index / math.max(1, points.length - 1)
          : bounds.left + bounds.width * (index + .5) / points.length,
      bounds.bottom - bounds.height * (points[index].seconds ?? 0) / maximum,
    );

    final gradient = LinearGradient(
      begin: Alignment.centerLeft,
      end: Alignment.centerRight,
      colors: switch (skin) {
        KugouStatisticsSkin.standard => [const Color(0xFF297CA4), skin.accent],
        KugouStatisticsSkin.dark => [const Color(0xFF33C9FF), skin.accent],
        KugouStatisticsSkin.magazine => const [Colors.white, Colors.white],
      },
    );
    if (line) {
      // A sparse week may contain just today's real value. A moveTo alone has
      // no painted length, so give each isolated sample a duration stem and a
      // softly filled footprint. Missing days remain gaps, never assumed zero.
      final stem = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            skin.accent.withValues(alpha: .32),
            skin.accent.withValues(alpha: .06),
          ],
        ).createShader(bounds);
      for (var index = 0; index < points.length; index++) {
        final seconds = points[index].seconds;
        if (seconds == null) continue;
        final current = point(index);
        final isolated =
            (index == 0 || points[index - 1].seconds == null) &&
            (index == points.length - 1 || points[index + 1].seconds == null);
        if (isolated && seconds > 0) {
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTRB(
                current.dx - 6,
                current.dy,
                current.dx + 6,
                bounds.bottom,
              ),
              const Radius.circular(3),
            ),
            stem,
          );
          canvas.drawLine(
            current,
            Offset(current.dx, bounds.bottom),
            Paint()
              ..color = skin.accent.withValues(alpha: .7)
              ..strokeWidth = 2,
          );
        }
        // Keep zero-duration and unselected real samples visible as well.
        canvas.drawCircle(
          current,
          isolated ? 4 : 2.5,
          Paint()..color = skin.accent,
        );
      }
      final path = Path();
      var connected = false;
      for (var index = 0; index < points.length; index++) {
        if (points[index].seconds == null) {
          connected = false;
          continue;
        }
        final current = point(index);
        if (!connected) {
          path.moveTo(current.dx, current.dy);
        } else {
          final previous = point(index - 1);
          final middle = (previous.dx + current.dx) / 2;
          path.cubicTo(
            middle,
            previous.dy,
            middle,
            current.dy,
            current.dx,
            current.dy,
          );
        }
        connected = true;
      }
      canvas.drawPath(
        path,
        Paint()
          ..shader = gradient.createShader(bounds)
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );
    } else {
      final width = math.max(1.0, bounds.width / points.length * .7);
      final bar = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF8EBAFF), Color(0xFF87DFFF)]
              : [skin.accent, const Color(0xFF3583AB)],
        ).createShader(bounds);
      for (var index = 0; index < points.length; index++) {
        if (points[index].seconds == null) continue;
        final location = point(index);
        canvas.drawRect(
          Rect.fromLTRB(
            location.dx - width / 2,
            math.min(bounds.bottom - 1, location.dy),
            location.dx + width / 2,
            bounds.bottom,
          ),
          bar,
        );
      }
    }

    // Axis labels stay inside the painter bounds even at 200% text scale.
    String axisLabel(_ReportPoint entry) => entry.label.replaceFirst('周', '');
    final labelWidth =
        points
            .map((entry) => _text(axisLabel(entry), size: 9).width)
            .fold<double>(0, math.max) +
        12;
    final visibleCount = math.max(2, (bounds.width / labelWidth).floor());
    final step = math.max(1, ((points.length - 1) / (visibleCount - 1)).ceil());
    for (var index = 0; index < points.length; index++) {
      if (index % step != 0 && index != points.length - 1) continue;
      if (index != points.length - 1 && index + step > points.length - 1) {
        continue;
      }
      final label = _text(axisLabel(points[index]), size: 9);
      final left = (point(index).dx - label.width / 2)
          .clamp(0.0, math.max(0.0, size.width - label.width))
          .toDouble();
      label.paint(canvas, Offset(left, bounds.bottom + 8));
    }

    if (selected < 0 || selected >= points.length) return;
    final entry = points[selected];
    final target = point(selected);
    final accent = skin.isMagazine ? Colors.white : skin.accent;
    if (entry.seconds != null) {
      canvas.drawCircle(
        target,
        4,
        Paint()..color = dark ? Colors.black : Colors.white,
      );
      canvas.drawCircle(
        target,
        4,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
    final tip = _text(
      '${entry.label} ${entry.seconds == null ? '暂未返回' : kugouDuration(entry.seconds)}',
      color: accent,
      size: 11,
    );
    final tipWidth = math.min(size.width, tip.width + 12);
    final left = (target.dx - tipWidth / 2)
        .clamp(0.0, math.max(0.0, size.width - tipWidth))
        .toDouble();
    final tipBounds = Rect.fromLTWH(left, 0, tipWidth, tip.height + 8);
    canvas.drawRRect(
      RRect.fromRectAndRadius(tipBounds, const Radius.circular(4)),
      Paint()..color = dark ? Colors.black : Colors.white,
    );
    tip.paint(canvas, Offset(left + 6, 4));
  }

  @override
  bool shouldRepaint(_ReportChartPainter oldDelegate) =>
      points != oldDelegate.points ||
      selected != oldDelegate.selected ||
      line != oldDelegate.line ||
      skin != oldDelegate.skin ||
      font != oldDelegate.font ||
      scaler != oldDelegate.scaler;
}
