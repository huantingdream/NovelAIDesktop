import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../../core/models/account_models.dart';
import '../../core/services/usage_analytics.dart';
import '../../core/theme/app_theme.dart';
import 'responsive_pair.dart';

/// Interactive Area + Bar Dual-Mode Trend Chart with smooth spline gradient,
/// dashed horizontal gridlines, and live hover crosshair + frosted tooltip.
class UsageTrendChart extends StatefulWidget {
  const UsageTrendChart({
    super.key,
    required this.series,
    required this.showCost,
    required this.zh,
  });

  final List<DailyUsagePoint> series;
  final bool showCost;
  final bool zh;

  @override
  State<UsageTrendChart> createState() => _UsageTrendChartState();
}

class _UsageTrendChartState extends State<UsageTrendChart> {
  int? _hoveredIndex;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final cs = Theme.of(context).colorScheme;
    final accent = widget.showCost ? cs.secondary : cs.primary;
    final series = widget.series;
    if (series.isEmpty) return const SizedBox(height: 190);

    final values = series
        .map((p) => widget.showCost ? p.cost.toDouble() : p.images.toDouble())
        .toList();
    final maxVal = max(1.0, values.fold<double>(0.0, max));

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        const h = 204.0;
        const leftPad = 36.0;
        const rightPad = 12.0;
        const topPad = 18.0;
        const bottomPad = 26.0;
        final plotW = max(10.0, w - leftPad - rightPad);

        void updateHover(Offset localPos) {
          final relX = (localPos.dx - leftPad).clamp(0.0, plotW);
          final idx = series.length == 1
              ? 0
              : ((relX / plotW) * (series.length - 1)).round().clamp(
                  0,
                  series.length - 1,
                );
          if (idx != _hoveredIndex) {
            setState(() => _hoveredIndex = idx);
          }
        }

        final hoveredPt =
            _hoveredIndex != null &&
                _hoveredIndex! >= 0 &&
                _hoveredIndex! < series.length
            ? series[_hoveredIndex!]
            : null;
        final hoveredX = _hoveredIndex != null && series.length > 1
            ? leftPad + (_hoveredIndex! / (series.length - 1)) * plotW
            : leftPad + plotW / 2;

        return MouseRegion(
          onHover: (e) => updateHover(e.localPosition),
          onExit: (_) => setState(() => _hoveredIndex = null),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => updateHover(d.localPosition),
            onHorizontalDragUpdate: (d) => updateHover(d.localPosition),
            child: SizedBox(
              height: h,
              width: w,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  CustomPaint(
                    size: Size(w, h),
                    painter: _TrendChartPainter(
                      series: series,
                      values: values,
                      maxVal: maxVal,
                      accent: accent,
                      hairline: palette.hairline,
                      mutedText: palette.mutedText,
                      panelBg: palette.panelBg,
                      hoveredIndex: _hoveredIndex,
                      leftPad: leftPad,
                      rightPad: rightPad,
                      topPad: topPad,
                      bottomPad: bottomPad,
                    ),
                  ),
                  if (hoveredPt != null)
                    Positioned(
                      top: 2,
                      left: (hoveredX - 78).clamp(
                        leftPad,
                        max(leftPad, w - 166),
                      ),
                      child: IgnorePointer(
                        child: Container(
                          width: 158,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: palette.elevatedBg.withValues(alpha: 0.96),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.45),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.22),
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                hoveredPt.dateKey,
                                style: StudioFonts.monoStyle(
                                  size: 10,
                                  weight: FontWeight.w600,
                                  color: accent,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.zh
                                    ? '出图：${hoveredPt.images} 张（${hoveredPt.batches} 批）'
                                    : 'Images: ${hoveredPt.images} (${hoveredPt.batches} batches)',
                                style: const TextStyle(fontSize: 10.5),
                              ),
                              Text(
                                widget.zh
                                    ? '消耗：${hoveredPt.cost} Anlas'
                                    : 'Anlas: ${hoveredPt.cost}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: palette.mutedText,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TrendChartPainter extends CustomPainter {
  const _TrendChartPainter({
    required this.series,
    required this.values,
    required this.maxVal,
    required this.accent,
    required this.hairline,
    required this.mutedText,
    required this.panelBg,
    required this.hoveredIndex,
    required this.leftPad,
    required this.rightPad,
    required this.topPad,
    required this.bottomPad,
  });

  final List<DailyUsagePoint> series;
  final List<double> values;
  final double maxVal;
  final Color accent;
  final Color hairline;
  final Color mutedText;
  final Color panelBg;
  final int? hoveredIndex;
  final double leftPad;
  final double rightPad;
  final double topPad;
  final double bottomPad;

  @override
  void paint(Canvas canvas, Size size) {
    final plotW = max(1.0, size.width - leftPad - rightPad);
    final plotH = max(1.0, size.height - topPad - bottomPad);
    final baseY = topPad + plotH;

    // 1. Horizontal gridlines + Y labels (0, 50%, 100%)
    final gridPaint = Paint()
      ..color = hairline.withValues(alpha: 0.7)
      ..strokeWidth = 1;
    for (var step = 0; step <= 2; step++) {
      final ratio = step / 2.0;
      final y = baseY - plotH * ratio;
      canvas.drawLine(
        Offset(leftPad, y),
        Offset(leftPad + plotW, y),
        gridPaint,
      );
      if (maxVal <= 1.0 && step == 1) continue;
      final labelVal = (maxVal * ratio).round();
      final tp = TextPainter(
        text: TextSpan(
          text: '$labelVal',
          style: StudioFonts.monoStyle(size: 9.5, color: mutedText),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(leftPad - tp.width - 6, y - tp.height / 2));
    }

    // 2. Compute coordinates
    final points = <Offset>[];
    for (var i = 0; i < series.length; i++) {
      final x = series.length == 1
          ? leftPad + plotW / 2
          : leftPad + (i / (series.length - 1)) * plotW;
      final y = baseY - (values[i] / maxVal) * plotH;
      points.add(Offset(x, y));
    }

    // 3. Subtle translucent bars behind spline for quick daily comparison
    final barW = max(3.0, min(14.0, (plotW / series.length) * 0.42));
    for (var i = 0; i < points.length; i++) {
      if (values[i] <= 0) continue;
      final isHover = hoveredIndex == i;
      final rect = RRect.fromRectAndCorners(
        Rect.fromLTRB(
          points[i].dx - barW / 2,
          points[i].dy,
          points[i].dx + barW / 2,
          baseY,
        ),
        topLeft: const Radius.circular(3),
        topRight: const Radius.circular(3),
      );
      canvas.drawRRect(
        rect,
        Paint()..color = accent.withValues(alpha: isHover ? 0.34 : 0.14),
      );
    }

    // 4. Smooth area & line path
    if (points.length >= 2) {
      final linePath = Path()..moveTo(points.first.dx, points.first.dy);
      for (var i = 0; i < points.length - 1; i++) {
        final p0 = points[i];
        final p1 = points[i + 1];
        final cx = (p0.dx + p1.dx) / 2;
        linePath.cubicTo(cx, p0.dy, cx, p1.dy, p1.dx, p1.dy);
      }
      final fillPath = Path.from(linePath)
        ..lineTo(points.last.dx, baseY)
        ..lineTo(points.first.dx, baseY)
        ..close();

      canvas.drawPath(
        fillPath,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              accent.withValues(alpha: 0.24),
              accent.withValues(alpha: 0.01),
            ],
          ).createShader(Rect.fromLTWH(leftPad, topPad, plotW, plotH)),
      );

      canvas.drawPath(
        linePath,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 5. Hover vertical crosshair + active node
    if (hoveredIndex != null &&
        hoveredIndex! >= 0 &&
        hoveredIndex! < points.length) {
      final p = points[hoveredIndex!];
      canvas.drawLine(
        Offset(p.dx, topPad),
        Offset(p.dx, baseY),
        Paint()
          ..color = accent.withValues(alpha: 0.45)
          ..strokeWidth = 1,
      );
      canvas.drawCircle(
        p,
        5.5,
        Paint()..color = accent.withValues(alpha: 0.25),
      );
      canvas.drawCircle(p, 3.6, Paint()..color = accent);
      canvas.drawCircle(p, 1.8, Paint()..color = panelBg);
    } else {
      for (var i = 0; i < points.length; i++) {
        if (values[i] <= 0) continue;
        canvas.drawCircle(points[i], 2.5, Paint()..color = accent);
      }
    }

    // 6. X-axis date labels (auto-skip for 30/60 days so labels never collide)
    final labelStep = series.length <= 10
        ? 1
        : (series.length <= 18 ? 2 : (series.length <= 35 ? 5 : 10));
    for (var i = 0; i < series.length; i++) {
      if (i % labelStep != 0 && i != series.length - 1) continue;
      final tp = TextPainter(
        text: TextSpan(
          text: series[i].label,
          style: StudioFonts.monoStyle(
            size: 9.5,
            color: hoveredIndex == i ? accent : mutedText,
            weight: hoveredIndex == i ? FontWeight.w700 : FontWeight.w400,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final x = (points[i].dx - tp.width / 2).clamp(
        leftPad,
        size.width - rightPad - tp.width,
      );
      tp.paint(canvas, Offset(x, baseY + 7));
    }
  }

  @override
  bool shouldRepaint(covariant _TrendChartPainter old) =>
      old.series != series ||
      old.maxVal != maxVal ||
      old.accent != accent ||
      old.hoveredIndex != hoveredIndex;
}

/// Sleek Donut Ring Chart showing Model Distribution or Free vs Paid breakdown.
class UsageDonutChart extends StatelessWidget {
  const UsageDonutChart({
    super.key,
    required this.slices,
    required this.centerValue,
    required this.centerLabel,
  });

  final List<({String label, int value, double ratio, Color color})> slices;
  final String centerValue;
  final String centerLabel;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);

    return ResponsivePair(
      minRowWidth: slices.isEmpty ? 0 : 310,
      spacing: 16,
      firstFlex: 0,
      secondFlex: 1,
      first: Center(
        widthFactor: 1,
        child: SizedBox(
          width: 122,
          height: 122,
          child: Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: const Size(122, 122),
                painter: _DonutPainter(
                  slices: slices,
                  emptyColor: palette.hairline,
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerValue,
                    style: StudioFonts.monoStyle(
                      size: 16,
                      weight: FontWeight.w700,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                  Text(
                    centerLabel,
                    style: TextStyle(fontSize: 10, color: palette.mutedText),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      second: slices.isEmpty
          ? Text('-', style: Theme.of(context).textTheme.bodySmall)
          : Builder(
              builder: (context) {
                final zh = Localizations.localeOf(context).languageCode == 'zh';
                final visible = slices.length <= 6
                    ? slices
                    : [
                        ...slices.take(5),
                        (
                          label: zh ? '其他' : 'Other',
                          value: slices
                              .skip(5)
                              .fold<int>(0, (sum, s) => sum + s.value),
                          ratio: slices
                              .skip(5)
                              .fold<double>(0.0, (sum, s) => sum + s.ratio),
                          color: palette.mutedText,
                        ),
                      ];
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final s in visible) ...[
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: s.color,
                              borderRadius: BorderRadius.circular(2.5),
                            ),
                          ),
                          const SizedBox(width: 7),
                          Expanded(
                            child: Text(
                              s.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                          Text(
                            '${s.value}',
                            style: StudioFonts.monoStyle(
                              size: 11,
                              weight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(width: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(minWidth: 36),
                            child: Text(
                              '${(s.ratio * 100).round()}%',
                              textAlign: TextAlign.right,
                              style: StudioFonts.monoStyle(
                                size: 10.5,
                                color: palette.mutedText,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: s.ratio.clamp(0.0, 1.0),
                          minHeight: 4,
                          backgroundColor: palette.hairline.withValues(
                            alpha: 0.6,
                          ),
                          valueColor: AlwaysStoppedAnimation<Color>(s.color),
                        ),
                      ),
                      const SizedBox(height: 7),
                    ],
                  ],
                );
              },
            ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  const _DonutPainter({required this.slices, required this.emptyColor});

  final List<({String label, int value, double ratio, Color color})> slices;
  final Color emptyColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = min(size.width, size.height) / 2 - 9;
    const strokeW = 14.0;

    if (slices.isEmpty || slices.every((s) => s.value == 0)) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = emptyColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW,
      );
      return;
    }

    var startAngle = -pi / 2;
    const gap = 0.04;
    final totalSlices = slices.where((s) => s.ratio > 0).length;
    for (final s in slices) {
      if (s.ratio <= 0) continue;
      final sweep = max(0.04, s.ratio * 2 * pi - (totalSlices > 1 ? gap : 0.0));
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweep,
        false,
        Paint()
          ..color = s.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..strokeCap = StrokeCap.butt,
      );
      startAngle += s.ratio * 2 * pi;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) =>
      old.slices != slices || old.emptyColor != emptyColor;
}

/// 24-Hour Creation Rhythm bar chart highlighting peak creative hours.
class HourlyRhythmChart extends StatelessWidget {
  const HourlyRhythmChart({
    super.key,
    required this.hourlyCounts,
    required this.zh,
  });

  final List<int> hourlyCounts;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;
    final secondary = Theme.of(context).colorScheme.secondary;
    final maxH = max(1, hourlyCounts.fold<int>(0, max));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 108,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (var h = 0; h < 24; h++)
                Expanded(
                  child: Tooltip(
                    message: zh
                        ? '${h.toString().padLeft(2, '0')}:00–${h.toString().padLeft(2, '0')}:59 · 出图 ${hourlyCounts[h]} 张'
                        : '${h.toString().padLeft(2, '0')}:00 · ${hourlyCounts[h]} images',
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          height: hourlyCounts[h] == 0
                              ? 4
                              : max(8.0, 96.0 * (hourlyCounts[h] / maxH)),
                          decoration: BoxDecoration(
                            color: hourlyCounts[h] == 0
                                ? palette.hairline.withValues(alpha: 0.65)
                                : (hourlyCounts[h] == maxH
                                      ? secondary
                                      : primary.withValues(
                                          alpha:
                                              0.45 +
                                              0.55 * (hourlyCounts[h] / maxH),
                                        )),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            for (final label in const [
              '00:00',
              '06:00',
              '12:00',
              '18:00',
              '23:00',
            ])
              Text(
                label,
                style: StudioFonts.monoStyle(
                  size: 9.5,
                  color: palette.mutedText,
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// 91-Day (13-Week) GitHub-style creation activity heatmap.
class ActivityHeatmap90Days extends StatelessWidget {
  const ActivityHeatmap90Days({
    super.key,
    required this.days,
    required this.zh,
  });

  final List<HeatmapDay> days;
  final bool zh;

  @override
  Widget build(BuildContext context) {
    final palette = StudioPalette.of(context);
    final primary = Theme.of(context).colorScheme.primary;

    Color colorForLevel(int level) {
      return switch (level) {
        1 => primary.withValues(alpha: 0.26),
        2 => primary.withValues(alpha: 0.50),
        3 => primary.withValues(alpha: 0.76),
        4 => primary,
        _ => palette.inputBg,
      };
    }

    // Group into 13 columns of 7 days each
    final weeks = <List<HeatmapDay>>[];
    for (var i = 0; i < days.length; i += 7) {
      weeks.add(days.sublist(i, min(days.length, i + 7)));
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final week in weeks)
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Column(
                    children: [
                      for (final day in week)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Tooltip(
                            message: zh
                                ? '${day.dateKey} · 出图 ${day.images} 张 · ${day.cost} Anlas'
                                : '${day.dateKey} · ${day.images} imgs · ${day.cost} Anlas',
                            child: Container(
                              width: 14,
                              height: 14,
                              decoration: BoxDecoration(
                                color: colorForLevel(day.level),
                                borderRadius: BorderRadius.circular(3.5),
                                border: Border.all(
                                  color: day.level == 0
                                      ? palette.hairline
                                      : primary.withValues(alpha: 0.15),
                                  width: 0.8,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              zh ? '近 90 天每日创作热力分布' : 'Last 90 days creation activity',
              style: TextStyle(fontSize: 10.5, color: palette.mutedText),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  zh ? '少' : 'Less',
                  style: TextStyle(fontSize: 10, color: palette.mutedText),
                ),
                const SizedBox(width: 5),
                for (var lvl = 0; lvl <= 4; lvl++)
                  Container(
                    width: 11,
                    height: 11,
                    margin: const EdgeInsets.only(right: 3),
                    decoration: BoxDecoration(
                      color: colorForLevel(lvl),
                      borderRadius: BorderRadius.circular(2.5),
                      border: Border.all(color: palette.hairline, width: 0.6),
                    ),
                  ),
                const SizedBox(width: 2),
                Text(
                  zh ? '多' : 'More',
                  style: TextStyle(fontSize: 10, color: palette.mutedText),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
