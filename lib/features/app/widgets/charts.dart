import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';

/// State of a single day in the weekly activity strip.
class DayActivity {
  const DayActivity({
    required this.done,
    required this.scheduled,
    required this.isToday,
    required this.isFuture,
  });
  final bool done; // a workout was completed this day
  final bool scheduled; // a session is planned this day
  final bool isToday;
  final bool isFuture; // later this week
}

/// A calm Apple-Fitness-style Mon→Sun strip: filled dot = completed, ring =
/// today, faint ring = planned-not-done, tiny dot = rest. No fake heights.
class WeeklyActivity extends StatelessWidget {
  const WeeklyActivity({super.key, required this.days});

  final List<DayActivity> days; // length 7, Monday first
  static const _labels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < 7; i++)
          Expanded(child: _cell(days[i], _labels[i])),
      ],
    );
  }

  Widget _cell(DayActivity d, String label) {
    const size = 30.0;
    Widget dot;
    if (d.done) {
      dot = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: AppColors.accent,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: AppColors.accent.withValues(alpha: 0.28),
              blurRadius: 10,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: const Icon(Icons.check_rounded, size: 17, color: Colors.white),
      );
    } else if (d.isToday) {
      dot = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: AppColors.accent, width: 2),
        ),
        child: Center(
          child: Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
                color: AppColors.accent, shape: BoxShape.circle),
          ),
        ),
      );
    } else if (d.scheduled) {
      dot = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(
              color: AppColors.textTertiary.withValues(alpha: 0.45), width: 1.5),
        ),
      );
    } else {
      dot = SizedBox(
        width: size,
        height: size,
        child: Center(
          child: Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: AppColors.textTertiary.withValues(alpha: 0.35),
              shape: BoxShape.circle,
            ),
          ),
        ),
      );
    }
    return Column(
      children: [
        dot,
        const SizedBox(height: 8),
        Text(label,
            style: AppTextStyles.caption.copyWith(
                fontSize: 11,
                color: d.isToday ? AppColors.accent : AppColors.textTertiary,
                fontWeight: d.isToday ? FontWeight.w700 : FontWeight.w500)),
      ],
    );
  }
}

/// Circular progress ring with a centered child (score / percent).
class RingProgress extends StatelessWidget {
  const RingProgress({
    super.key,
    required this.value, // 0..1
    this.size = 96,
    this.stroke = 9,
    this.color,
    this.child,
  });

  final double value;
  final double size;
  final double stroke;
  final Color? color;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: value.clamp(0, 1)),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOut,
        builder: (context, v, _) => CustomPaint(
          painter: _RingPainter(v, stroke, color ?? AppColors.accent),
          child: Center(child: child),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.stroke, this.color);
  final double value;
  final double stroke;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.width - stroke) / 2;
    final track = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = AppColors.surfaceHighlight;
    canvas.drawCircle(center, radius, track);

    final arc = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: 3 * math.pi / 2,
        colors: [color.withValues(alpha: 0.6), color],
      ).createShader(Rect.fromCircle(center: center, radius: radius));
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2, 2 * math.pi * value, false, arc);
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) => old.value != value;
}

/// Radar / spider chart for the analysis metrics (each 0..100).
class RadarChart extends StatelessWidget {
  const RadarChart({
    super.key,
    required this.labels,
    required this.values, // 0..100 each, same length as labels
    this.size = 240,
    this.color,
  });

  final List<String> labels;
  final List<int> values;
  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOut,
        builder: (context, t, _) => CustomPaint(
          painter: _RadarPainter(labels, values, color ?? AppColors.accent, t),
        ),
      ),
    );
  }
}

class _RadarPainter extends CustomPainter {
  _RadarPainter(this.labels, this.values, this.color, this.t);
  final List<String> labels;
  final List<int> values;
  final Color color;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.width * 0.33;
    final n = values.length;
    // Higher-contrast web so the spider lines are clearly visible on dark + light.
    final web = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..color = AppColors.textTertiary.withValues(alpha: 0.30);
    final spoke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = AppColors.textTertiary.withValues(alpha: 0.22);
    final tp = TextPainter(textDirection: TextDirection.ltr);

    // Concentric rings + ring % labels up the vertical axis.
    for (var ring = 1; ring <= 4; ring++) {
      final r = radius * ring / 4;
      final path = Path();
      for (var i = 0; i <= n; i++) {
        final a = -math.pi / 2 + 2 * math.pi * i / n;
        final p = center + Offset(r * math.cos(a), r * math.sin(a));
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(path, web);
      tp.text = TextSpan(
        text: '${ring * 25}',
        style: TextStyle(
            color: AppColors.textTertiary.withValues(alpha: 0.55), fontSize: 8),
      );
      tp.layout();
      tp.paint(canvas, center + Offset(3, -r - tp.height / 2));
    }
    // Spokes + axis labels.
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + 2 * math.pi * i / n;
      final edge = center + Offset(radius * math.cos(a), radius * math.sin(a));
      canvas.drawLine(center, edge, spoke);
      tp.text = TextSpan(
          text: labels[i],
          style: AppTextStyles.caption.copyWith(
              color: AppColors.textSecondary,
              fontSize: 10.5,
              fontWeight: FontWeight.w600));
      tp.layout(maxWidth: 78);
      final lp = center +
          Offset((radius + 18) * math.cos(a), (radius + 14) * math.sin(a));
      tp.paint(canvas, lp - Offset(tp.width / 2, tp.height / 2));
    }

    // Value polygon.
    final poly = Path();
    for (var i = 0; i <= n; i++) {
      final idx = i % n;
      final a = -math.pi / 2 + 2 * math.pi * idx / n;
      final r = radius * (values[idx] / 100) * t;
      final p = center + Offset(r * math.cos(a), r * math.sin(a));
      i == 0 ? poly.moveTo(p.dx, p.dy) : poly.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(poly, Paint()..color = color.withValues(alpha: 0.22));
    canvas.drawPath(
        poly,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..strokeJoin = StrokeJoin.round
          ..color = color);
    // Vertex dots + per-axis value %.
    for (var i = 0; i < n; i++) {
      final a = -math.pi / 2 + 2 * math.pi * i / n;
      final r = radius * (values[i] / 100) * t;
      final p = center + Offset(r * math.cos(a), r * math.sin(a));
      canvas.drawCircle(p, 3.5, Paint()..color = AppColors.surface);
      canvas.drawCircle(p, 3.5, Paint()..color = color);
      if (t > 0.85) {
        tp.text = TextSpan(
          text: '${values[i]}',
          style: TextStyle(
              color: color, fontSize: 9.5, fontWeight: FontWeight.w700),
        );
        tp.layout();
        // nudge the label outward from centre so it doesn't overlap the line
        final out = center +
            Offset((r + 11) * math.cos(a), (r + 9) * math.sin(a));
        tp.paint(canvas, out - Offset(tp.width / 2, tp.height / 2));
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RadarPainter old) => old.t != t;
}

/// Horizontal gradient bars – one per metric. Great for side-by-side comparison.
class HorizontalBarChart extends StatelessWidget {
  const HorizontalBarChart({
    super.key,
    required this.labels,
    required this.values, // 0..100
    this.height = 220,
  });

  final List<String> labels;
  final List<int> values;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          for (var i = 0; i < labels.length; i++)
            TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: values[i] / 100),
              duration: Duration(milliseconds: 600 + i * 100),
              curve: Curves.easeOut,
              builder: (context, v, _) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  children: [
                    SizedBox(
                      width: 52,
                      child: Text(
                        labels[i].split(' ').first,
                        style: AppTextStyles.caption.copyWith(
                          color: AppColors.textTertiary,
                          fontSize: 10,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Stack(
                        children: [
                          Container(
                            height: 18,
                            decoration: BoxDecoration(
                              color: AppColors.surfaceHighlight,
                              borderRadius: BorderRadius.circular(9),
                            ),
                          ),
                          FractionallySizedBox(
                            widthFactor: v,
                            child: Container(
                              height: 18,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    _barColor(values[i]).withValues(alpha: 0.7),
                                    _barColor(values[i]),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(9),
                                boxShadow: [
                                  BoxShadow(
                                    color: _barColor(values[i])
                                        .withValues(alpha: 0.3),
                                    blurRadius: 6,
                                    offset: const Offset(0, 2),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 28,
                      child: Text(
                        '${values[i]}',
                        style: AppTextStyles.label.copyWith(
                          color: _barColor(values[i]),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  static Color _barColor(int s) {
    if (s >= 85) return AppColors.success;
    if (s >= 70) return AppColors.warning;
    return AppColors.danger;
  }
}

/// Smooth line chart for a 1-D signal over time (e.g. the joint angle that
/// drives each rep). Auto-scales to the data; optional dashed reference line.
class SignalLineChart extends StatelessWidget {
  const SignalLineChart({
    super.key,
    required this.values,
    this.color,
    this.reference,
    this.height = 150,
    this.minValue,
  });

  final List<double> values;
  final Color? color;
  final double? reference; // e.g. the target angle
  final double height;
  final double? minValue; // keep this value in view (e.g. 0 for a live signal)

  @override
  Widget build(BuildContext context) {
    final clean = [for (final v in values) if (v.isFinite) v];
    if (clean.length < 2) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text('Not enough motion data',
              style: AppTextStyles.caption
                  .copyWith(color: AppColors.textTertiary)),
        ),
      );
    }
    final ref = (reference != null && reference!.isFinite) ? reference : null;
    return SizedBox(
      height: height,
      width: double.infinity,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeOutCubic,
        builder: (context, t, _) => CustomPaint(
          painter: _SignalPainter(
              clean, color ?? AppColors.accent, ref, t, minValue),
        ),
      ),
    );
  }
}

class _SignalPainter extends CustomPainter {
  _SignalPainter(this.values, this.color, this.reference, this.t, this.minValue);
  final List<double> values;
  final Color color;
  final double? reference;
  final double t;
  final double? minValue;

  @override
  void paint(Canvas canvas, Size size) {
    var lo = values.reduce(math.min);
    var hi = values.reduce(math.max);
    if (minValue != null) lo = math.min(lo, minValue!);
    if (reference != null) {
      lo = math.min(lo, reference!);
      hi = math.max(hi, reference!);
    }
    final pad = (hi - lo) * 0.12 + 1;
    lo -= pad;
    hi += pad;
    final span = (hi - lo).abs() < 1e-6 ? 1.0 : hi - lo;
    const leftPad = 4.0;
    final w = size.width - leftPad;

    double x(int i) => leftPad + w * i / (values.length - 1);
    double y(double v) => size.height * (1 - (v - lo) / span);

    // horizontal grid
    final grid = Paint()
      ..color = AppColors.textTertiary.withValues(alpha: 0.14)
      ..strokeWidth = 0.8;
    for (var i = 0; i <= 3; i++) {
      final gy = size.height * i / 3;
      canvas.drawLine(Offset(0, gy), Offset(size.width, gy), grid);
    }

    // reference (target) line — dashed
    if (reference != null) {
      final ry = y(reference!);
      final dash = Paint()
        ..color = AppColors.success.withValues(alpha: 0.8)
        ..strokeWidth = 1.4;
      for (var dx = 0.0; dx < size.width; dx += 10) {
        canvas.drawLine(Offset(dx, ry), Offset(dx + 5, ry), dash);
      }
    }

    // animated reveal
    final count = (values.length * t).clamp(2, values.length).toInt();
    final line = Path()..moveTo(x(0), y(values[0]));
    final fill = Path()
      ..moveTo(x(0), size.height)
      ..lineTo(x(0), y(values[0]));
    for (var i = 1; i < count; i++) {
      line.lineTo(x(i), y(values[i]));
      fill.lineTo(x(i), y(values[i]));
    }
    fill.lineTo(x(count - 1), size.height);
    fill.close();

    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            color.withValues(alpha: 0.28),
            color.withValues(alpha: 0.0),
          ],
        ).createShader(Offset.zero & size),
    );
    canvas.drawPath(
      line,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant _SignalPainter old) =>
      old.t != t ||
      !identical(old.values, values) || // new data (the live EMG chart)
      old.reference != reference ||
      old.minValue != minValue ||
      old.color != color;
}

/// One bar per rep (e.g. range-of-motion % or tempo). Shows the value on top
/// and an optional reference line (e.g. 100% full ROM).
class RepBarChart extends StatelessWidget {
  const RepBarChart({
    super.key,
    required this.values,
    this.color,
    this.reference,
    this.suffix = '',
    this.height = 150,
    this.thresholdColored = false,
  });

  final List<double> values;
  final Color? color;
  final double? reference;
  final String suffix; // '%' or 's'
  final double height;

  /// When true (used for Range of Motion %), bars are colored by value:
  /// a smooth orange→green ramp below 60, and consistently green at 60+.
  final bool thresholdColored;

  static Color _thresholdColor(double v) {
    if (v >= 60) return AppColors.success;
    return Color.lerp(AppColors.warning, AppColors.success,
        (v / 60).clamp(0.0, 1.0))!;
  }

  @override
  Widget build(BuildContext context) {
    final clean = [for (final v in values) if (v.isFinite) v];
    if (clean.isEmpty) {
      return SizedBox(
        height: height,
        child: Center(
          child: Text('No per-rep data',
              style: AppTextStyles.caption
                  .copyWith(color: AppColors.textTertiary)),
        ),
      );
    }
    final ref = (reference != null && reference!.isFinite) ? reference! : 0.0;
    final maxV = math.max(clean.reduce(math.max), ref);
    final scale = maxV <= 0 ? 1.0 : maxV * 1.15;
    final c = color ?? AppColors.accent;

    return SizedBox(
      height: height + 26,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < clean.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Text(
                      suffix == '%'
                          ? clean[i].round().toString()
                          : clean[i].toStringAsFixed(1),
                      style: AppTextStyles.caption.copyWith(
                          color: AppColors.textSecondary,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 3),
                    Builder(builder: (_) {
                      final bc = thresholdColored
                          ? _thresholdColor(clean[i])
                          : c;
                      return TweenAnimationBuilder<double>(
                        tween: Tween(
                            begin: 0,
                            end: (clean[i] / scale).clamp(0.03, 1.0)),
                        duration: Duration(milliseconds: 500 + i * 70),
                        curve: Curves.easeOut,
                        builder: (_, v, _) => Container(
                          height: height * v,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [bc, bc.withValues(alpha: 0.55)],
                            ),
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(6)),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(height: 6),
                    Text('${i + 1}',
                        style: AppTextStyles.caption.copyWith(
                            color: AppColors.textTertiary, fontSize: 9)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Concentric rings – each metric is a ring arc at increasing radii.
class ConcentricRingsChart extends StatelessWidget {
  const ConcentricRingsChart({
    super.key,
    required this.labels,
    required this.values, // 0..100
    this.size = 180,
  });

  final List<String> labels;
  final List<int> values;
  final double size;

  static const ringColors = [
    Color(0xFF3B82FF),
    Color(0xFF1FB271),
    Color(0xFFF5872A),
    Color(0xFFE5484D),
    Color(0xFFA855F7),
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 800),
        curve: Curves.easeOut,
        builder: (context, t, _) => CustomPaint(
          painter: _ConcentricRingsPainter(labels, values, ringColors, t),
        ),
      ),
    );
  }
}

class _ConcentricRingsPainter extends CustomPainter {
  _ConcentricRingsPainter(this.labels, this.values, this.colors, this.t);
  final List<String> labels;
  final List<int> values;
  final List<Color> colors;
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final n = values.length;
    final maxRadius = size.width * 0.42;
    final ringWidth = maxRadius / (n + 1) * 0.75;
    final gap = (maxRadius - ringWidth * n) / (n + 1);

    for (var i = 0; i < n; i++) {
      final radius = gap * (i + 1) + ringWidth * i + ringWidth / 2;
      final color = colors[i % colors.length];

      // Track ring.
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ringWidth
          ..color = color.withValues(alpha: 0.1),
      );

      // Value arc.
      final sweep = 2 * math.pi * (values[i] / 100) * t;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ringWidth
          ..strokeCap = StrokeCap.round
          ..color = color,
      );
    }

    // Center label.
    final avg = values.isEmpty
        ? 0
        : (values.reduce((a, b) => a + b) / values.length).round();
    final tp = TextPainter(
      text: TextSpan(
        text: '${(avg * t).round()}',
        style: AppTextStyles.display.copyWith(
          fontSize: 22,
          color: AppColors.textPrimary,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2 + 6));

    final tp2 = TextPainter(
      text: TextSpan(
        text: 'AVG',
        style: AppTextStyles.caption.copyWith(
          fontSize: 9,
          color: AppColors.textTertiary,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp2.paint(canvas, center - Offset(tp2.width / 2, -tp.height / 2 + 2));
  }

  @override
  bool shouldRepaint(covariant _ConcentricRingsPainter old) => old.t != t;
}

/// Vertical gradient bars – one per metric with labels along the bottom.
class VerticalBarChart extends StatelessWidget {
  const VerticalBarChart({
    super.key,
    required this.labels,
    required this.values,
    this.height = 170,
  });

  final List<String> labels;
  final List<int> values; // 0..100
  final double height;

  static const _barColors = [
    [Color(0xFF3B82FF), Color(0xFF60A5FA)],
    [Color(0xFF1FB271), Color(0xFF34D399)],
    [Color(0xFFF5872A), Color(0xFFFBBF24)],
    [Color(0xFFE5484D), Color(0xFFF87171)],
    [Color(0xFFA855F7), Color(0xFFC084FC)],
  ];

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height + 32,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(
                          begin: 0, end: (values[i] / 100).clamp(0.08, 1.0)),
                      duration: Duration(milliseconds: 500 + i * 80),
                      curve: Curves.easeOut,
                      builder: (_, v, _) => Container(
                        width: 28,
                        height: height * v,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: _barColors[i % _barColors.length],
                          ),
                          borderRadius: BorderRadius.circular(8),
                          boxShadow: [
                            BoxShadow(
                              color: _barColors[i % _barColors.length][0]
                                  .withValues(alpha: 0.25),
                              blurRadius: 8,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Text(
                              '${values[i]}',
                              style: AppTextStyles.caption.copyWith(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      labels[i].split(' ').first,
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 9,
                        color: AppColors.textTertiary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
