import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../data/services/emg_insights.dart';

/// Charts for EMG muscle monitoring, drawn to feel like Apple Health:
/// thin rounded lines, monotone smoothing (no overshoot, so a relaxed muscle
/// stays a flat line on 0), a soft fade-out fill and hairline gridlines.
///
/// The server sends an already smoothed envelope (20 to 25 points a second).
/// Long series are thinned to about one point per two pixels with LTTB, which
/// keeps every peak (averaging would flatten the reps). Axes are fixed by the
/// caller, with round-number gridlines, so nothing rescales between frames.

const double _lineWidth = 1.75;

/// Effort-zone colours, used the same way in every EMG chart and number:
/// light = green, moderate = orange, hard = red (like heart-rate zones).
Color effortZoneColor(EffortZone z) => switch (z) {
  EffortZone.rest => AppColors.textTertiary.withValues(alpha: 0.35),
  EffortZone.light => AppColors.success,
  EffortZone.moderate => AppColors.warning,
  EffortZone.hard => AppColors.danger,
};

/// The zone colour for TEXT (numbers, labels). The rest colour is a faint
/// 35% grey made for fills, which is unreadable as text, so text in the rest
/// zone uses the normal secondary text colour instead.
Color effortZoneTextColor(EffortZone z) =>
    z == EffortZone.rest ? AppColors.textSecondary : effortZoneColor(z);

Color fatigueColor(FatigueLevel l) => switch (l) {
  FatigueLevel.none => AppColors.success,
  FatigueLevel.mild => AppColors.warning,
  FatigueLevel.clear => AppColors.danger,
};

/// Scrolling for the EMG screens: content stops at its edges, with no
/// stretch, glow or bounce (the stretch also smeared the frosted cards).
class EmgScrollBehavior extends MaterialScrollBehavior {
  const EmgScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      const ClampingScrollPhysics();
}

/// Smooth line chart with a fixed or automatic y range.
///
/// [bands] shades x-ranges (fractions 0..1), e.g. each contraction.
/// [gaps] shades x-ranges (fractions 0..1) where the signal was rejected
/// (clipping, cable knocks, lost packets); the line is bridged across them.
/// [trend] overlays a dashed least-squares trend line (fatigue chart).
/// [liveDot] marks the newest point (live session trace).
/// [windowLength] is the number of points a full window holds: a shorter
/// series is right-aligned at a fixed spacing, so a live trace scrolls in from
/// the right instead of stretching across the chart as it fills.
class EmgLineChart extends StatelessWidget {
  const EmgLineChart({
    super.key,
    required this.values,
    this.minY,
    this.maxY,
    this.height = 160,
    this.color,
    this.bands = const [],
    this.gaps = const [],
    this.trend = false,
    this.liveDot = false,
    this.windowLength,
    this.yLabel,
    this.xStartLabel,
    this.xEndLabel,
  });

  final List<double> values;
  final double? minY; // null = fit the data (with a little padding)
  final double? maxY; // null = fit the data (with a little padding)
  final double height;
  final Color? color;
  final List<(double, double)> bands;
  final List<(double, double)> gaps;
  final bool trend;
  final bool liveDot;
  final int? windowLength;
  final String Function(double v)? yLabel; // right-hand grid labels
  final String? xStartLabel;
  final String? xEndLabel;

  @override
  Widget build(BuildContext context) {
    final hasX = xStartLabel != null || xEndLabel != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: height,
          child: CustomPaint(
            painter: _LinePainter(
              values: values,
              minY: minY,
              maxY: maxY,
              color: color ?? AppColors.accent,
              grid: AppColors.textTertiary,
              bands: bands,
              gaps: gaps,
              gapColor: AppColors.warning,
              trend: trend,
              liveDot: liveDot,
              windowLength: windowLength,
              yLabel: yLabel,
              labelStyle: AppTextStyles.caption.copyWith(
                fontSize: 10.5,
                color: AppColors.textTertiary,
              ),
            ),
          ),
        ),
        if (hasX) ...[
          const SizedBox(height: 6),
          Row(
            children: [
              Text(xStartLabel ?? '', style: _axisStyle),
              const Spacer(),
              Text(xEndLabel ?? '', style: _axisStyle),
            ],
          ),
        ],
      ],
    );
  }

  TextStyle get _axisStyle => AppTextStyles.caption.copyWith(
    fontSize: 11,
    color: AppColors.textTertiary,
  );
}

class _LinePainter extends CustomPainter {
  _LinePainter({
    required this.values,
    required this.minY,
    required this.maxY,
    required this.color,
    required this.grid,
    required this.bands,
    required this.gaps,
    required this.gapColor,
    required this.trend,
    required this.liveDot,
    required this.windowLength,
    required this.yLabel,
    required this.labelStyle,
  });

  final List<double> values;
  final double? minY;
  final double? maxY;
  final Color color;
  final Color grid;
  final List<(double, double)> bands;
  final List<(double, double)> gaps;
  final Color gapColor;
  final bool trend;
  final bool liveDot;
  final int? windowLength;
  final String Function(double v)? yLabel;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    final labelW = yLabel == null ? 0.0 : 38.0;
    final plot = Rect.fromLTWH(0, 6, size.width - labelW, size.height - 12);

    final dataLo = values.isEmpty ? 0.0 : values.reduce(math.min);
    final dataHi = values.isEmpty ? 1.0 : values.reduce(math.max);
    var lo = minY ?? dataLo;
    var hi = maxY ?? dataHi;
    final pad = (hi - lo) * 0.15;
    if (maxY == null) hi += pad;
    if (minY == null) lo -= pad;
    if ((hi - lo).abs() < 1e-6) hi = lo + 1;
    double y(double v) =>
        plot.bottom - ((v.clamp(lo, hi) - lo) / (hi - lo)) * plot.height;

    // Hairline grid on round numbers (0, 25, 50 ... or 0, 50, 100), as many
    // lines as fit the height; the same lines every frame.
    final gridPaint = Paint()
      ..color = grid.withValues(alpha: 0.16)
      ..strokeWidth = 0.6;
    final maxTicks = (plot.height / 34).floor().clamp(2, 5);
    for (final v in niceTicks(lo, hi, maxTicks)) {
      final gy = y(v);
      canvas.drawLine(Offset(plot.left, gy), Offset(plot.right, gy), gridPaint);
      if (yLabel != null) {
        final tp = TextPainter(
          text: TextSpan(text: yLabel!(v), style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(plot.right + 6, gy - tp.height / 2));
      }
    }

    // Rejected stretches of signal (drawn under everything else).
    final gapPaint = Paint()..color = gapColor.withValues(alpha: 0.14);
    for (final (a, b) in gaps) {
      final r = Rect.fromLTRB(
        plot.left + plot.width * a.clamp(0.0, 1.0),
        plot.top,
        math.max(
          plot.left + plot.width * b.clamp(0.0, 1.0),
          plot.left + plot.width * a.clamp(0.0, 1.0) + 2,
        ),
        plot.bottom,
      );
      canvas.drawRect(r, gapPaint);
    }

    // Shaded bands (contractions).
    final bandPaint = Paint()..color = color.withValues(alpha: 0.07);
    for (final (a, b) in bands) {
      final r = Rect.fromLTRB(
        plot.left + plot.width * a.clamp(0.0, 1.0),
        plot.top,
        plot.left + plot.width * b.clamp(0.0, 1.0),
        plot.bottom,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(r, const Radius.circular(4)),
        bandPaint,
      );
    }

    if (values.length < 2) return;
    final n = values.length;
    // Fixed spacing when a window length is given (live scrolling), else the
    // series spans the full width.
    final slots = math.max(windowLength ?? n, n);
    double x(int i) =>
        plot.right - plot.width * (n - 1 - i) / math.max(1, slots - 1);
    var pts = [for (var i = 0; i < n; i++) Offset(x(i), y(values[i]))];
    final target = math.max(24, (plot.width / 2).round());
    if (pts.length > target) pts = lttb(pts, target);
    final line = monotonePath(pts);

    final fill = Path.from(line)
      ..lineTo(pts.last.dx, plot.bottom)
      ..lineTo(pts.first.dx, plot.bottom)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [color.withValues(alpha: 0.20), color.withValues(alpha: 0.0)],
        ).createShader(plot),
    );
    canvas.drawPath(
      line,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = _lineWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true,
    );

    if (trend) _drawTrend(canvas, plot, y);

    if (liveDot) {
      final p = pts.last;
      canvas.drawCircle(p, 7, Paint()..color = color.withValues(alpha: 0.18));
      canvas.drawCircle(p, 3.5, Paint()..color = color);
    }
  }

  void _drawTrend(Canvas canvas, Rect plot, double Function(double) y) {
    final n = values.length;
    var sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0;
    for (var i = 0; i < n; i++) {
      sx += i;
      sy += values[i];
      sxx += i * i;
      sxy += i * values[i];
    }
    final den = n * sxx - sx * sx;
    if (den == 0) return;
    final slope = (n * sxy - sx * sy) / den;
    final icept = (sy - slope * sx) / n;
    final a = Offset(plot.left, y(icept));
    final b = Offset(plot.right, y(icept + slope * (n - 1)));
    final paint = Paint()
      ..color = AppColors.textSecondary.withValues(alpha: 0.7)
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    final len = (b - a).distance;
    final dir = (b - a) / len;
    for (var d = 0.0; d < len; d += 9) {
      canvas.drawLine(a + dir * d, a + dir * math.min(d + 4.5, len), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _LinePainter old) =>
      !identical(old.values, values) ||
      old.minY != minY ||
      old.maxY != maxY ||
      old.color != color ||
      old.grid != grid ||
      old.bands != bands ||
      old.gaps != gaps ||
      old.gapColor != gapColor ||
      old.windowLength != windowLength ||
      old.trend != trend ||
      old.liveDot != liveDot ||
      old.yLabel != yLabel ||
      old.labelStyle != labelStyle;
}

/// Largest-Triangle-Three-Buckets: thins [p] (x ascending) to [count] points
/// that keep the shape of the line, in particular every peak and valley, so a
/// long recording reads as one clean curve without losing the reps.
List<Offset> lttb(List<Offset> p, int count) {
  final n = p.length;
  if (count >= n || count < 3) return p;
  final out = <Offset>[p.first];
  final every = (n - 2) / (count - 2);
  var a = 0;
  for (var i = 0; i < count - 2; i++) {
    // Average of the next bucket is the third corner of the triangle.
    final nextStart = ((i + 1) * every).floor() + 1;
    final nextEnd = math.min(((i + 2) * every).floor() + 1, n);
    var ax = 0.0, ay = 0.0;
    for (var k = nextStart; k < nextEnd; k++) {
      ax += p[k].dx;
      ay += p[k].dy;
    }
    final len = math.max(1, nextEnd - nextStart);
    ax /= len;
    ay /= len;
    final start = (i * every).floor() + 1;
    final end = math.min(((i + 1) * every).floor() + 1, n - 1);
    var best = -1.0;
    var pick = start;
    for (var k = start; k < end; k++) {
      final area =
          ((p[a].dx - ax) * (p[k].dy - p[a].dy) -
                  (p[a].dx - p[k].dx) * (ay - p[a].dy))
              .abs();
      if (area > best) {
        best = area;
        pick = k;
      }
    }
    out.add(p[pick]);
    a = pick;
  }
  out.add(p.last);
  return out;
}

/// Round-number gridline values between [lo] and [hi] (1, 2, 2.5, 5 times a
/// power of ten), at most [maxTicks] of them, always including [lo] when it is
/// itself a round number.
List<double> niceTicks(double lo, double hi, int maxTicks) {
  if (!(hi > lo) || maxTicks < 2) return [lo, hi];
  final raw = (hi - lo) / (maxTicks - 1);
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  var step = mag * 10;
  for (final m in const [1, 2, 2.5, 5, 10]) {
    if (mag * m >= raw - 1e-9) {
      step = mag * m;
      break;
    }
  }
  final out = <double>[];
  for (var v = (lo / step).ceil() * step; v <= hi + step * 1e-6; v += step) {
    out.add(double.parse(v.toStringAsFixed(6)));
  }
  return out.length < 2 ? [lo, hi] : out;
}

/// Smallest "nice" axis top (1, 2, 2.5, 5 times a power of ten) at or above
/// [v], never below [floor]. Used to give live charts a stable y-axis.
double niceCeil(double v, {double floor = 1}) {
  final x = math.max(v, floor);
  final mag = math.pow(10, (math.log(x) / math.ln10).floor()).toDouble();
  for (final m in const [1, 2, 2.5, 5, 10]) {
    if (mag * m >= x - 1e-9) return mag * m;
  }
  return mag * 10;
}

/// Monotone cubic (Fritsch-Carlson) path through [p]: smooth like a spline
/// but never overshoots, so flat stretches stay flat and peaks aren't inflated.
Path monotonePath(List<Offset> p) {
  final path = Path()..moveTo(p.first.dx, p.first.dy);
  final n = p.length;
  if (n < 3) {
    for (final q in p.skip(1)) {
      path.lineTo(q.dx, q.dy);
    }
    return path;
  }
  final dx = [for (var i = 0; i < n - 1; i++) p[i + 1].dx - p[i].dx];
  final m = [
    for (var i = 0; i < n - 1; i++)
      dx[i] == 0 ? 0.0 : (p[i + 1].dy - p[i].dy) / dx[i],
  ];
  final t = List<double>.filled(n, 0);
  t[0] = m[0];
  t[n - 1] = m[n - 2];
  for (var i = 1; i < n - 1; i++) {
    t[i] = (m[i - 1] * m[i] <= 0) ? 0 : (m[i - 1] + m[i]) / 2;
  }
  for (var i = 0; i < n - 1; i++) {
    if (m[i] == 0) {
      t[i] = 0;
      t[i + 1] = 0;
      continue;
    }
    final a = t[i] / m[i], b = t[i + 1] / m[i];
    final s = a * a + b * b;
    if (s > 9) {
      final tau = 3 / math.sqrt(s);
      t[i] = tau * a * m[i];
      t[i + 1] = tau * b * m[i];
    }
  }
  for (var i = 0; i < n - 1; i++) {
    final h = dx[i] / 3;
    path.cubicTo(
      p[i].dx + h,
      p[i].dy + t[i] * h,
      p[i + 1].dx - h,
      p[i + 1].dy - t[i + 1] * h,
      p[i + 1].dx,
      p[i + 1].dy,
    );
  }
  return path;
}

/// Countdown / progress ring with content in the middle.
class EffortRing extends StatelessWidget {
  const EffortRing({
    super.key,
    required this.progress,
    required this.child,
    this.size = 260,
    this.color,
    this.stroke = 12,
  });

  final double progress; // 0..1
  final Widget child;
  final double size;
  final Color? color;
  final double stroke;

  @override
  Widget build(BuildContext context) {
    final c = color ?? AppColors.accent;
    return SizedBox(
      width: size,
      height: size,
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: progress.clamp(0.0, 1.0)),
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOut,
        builder: (context, v, child) => CustomPaint(
          painter: _RingPainter(v, c, AppColors.surfaceHighlight, stroke),
          child: child,
        ),
        child: Center(child: child),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.progress, this.color, this.track, this.stroke);
  final double progress;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final r = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: size.shortestSide / 2 - stroke,
    );
    canvas.drawArc(
      r,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = track.withValues(alpha: 0.7)
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      r,
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.track != track ||
      old.stroke != stroke;
}

/// Thin rounded bars, one per rep, on a fixed 0..100+ scale, coloured by
/// effort zone, with a dashed line at the average.
class RepBars extends StatelessWidget {
  const RepBars({super.key, required this.values, this.height = 120});

  final List<double> values;
  final double height;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _BarsPainter(
          values,
          AppColors.textTertiary,
          AppTextStyles.caption.copyWith(
            fontSize: 10.5,
            color: AppColors.textTertiary,
          ),
        ),
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.grid, this.labelStyle);
  final List<double> values;
  final Color grid;
  final TextStyle labelStyle;

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    const labelH = 16.0;
    // Fit the tallest rep (with headroom) so differences between reps are
    // easy to see; the floor keeps tiny reps from looking dramatic.
    final top = math.max(20.0, values.reduce(math.max) * 1.15);
    final plotH = size.height - labelH;
    final n = values.length;
    final slot = size.width / n;
    final w = math.min(14.0, slot * 0.5);
    final mean = values.reduce((a, b) => a + b) / n;

    canvas.drawLine(
      Offset(0, plotH),
      Offset(size.width, plotH),
      Paint()
        ..color = grid.withValues(alpha: 0.2)
        ..strokeWidth = 0.6,
    );

    for (var i = 0; i < n; i++) {
      final h = plotH * (values[i] / top).clamp(0.0, 1.0);
      final cx = slot * (i + 0.5);
      final r = RRect.fromRectAndRadius(
        Rect.fromLTWH(cx - w / 2, plotH - h, w, h),
        Radius.circular(w / 2),
      );
      canvas.drawRRect(
        r,
        Paint()..color = effortZoneColor(effortZone(values[i])),
      );
      if (n <= 20 || i % 2 == 0) {
        final tp = TextPainter(
          text: TextSpan(text: '${i + 1}', style: labelStyle),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(cx - tp.width / 2, plotH + 3));
      }
    }

    final my = plotH * (1 - (mean / top).clamp(0.0, 1.0));
    final dash = Paint()
      ..color = AppColors.textSecondary.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var x = 0.0; x < size.width; x += 8) {
      canvas.drawLine(
        Offset(x, my),
        Offset(math.min(x + 4, size.width), my),
        dash,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarsPainter old) =>
      !identical(old.values, values);
}

/// One capsule split by time spent in each effort zone, with a legend.
class ZoneBar extends StatelessWidget {
  const ZoneBar({super.key, required this.zones});

  final Map<String, double> zones; // rest / light / moderate / hard (seconds)

  static const _order = [
    ('rest', 'Rest'),
    ('light', 'Light'),
    ('moderate', 'Moderate'),
    ('hard', 'Hard'),
  ];

  Color _color(String k) => effortZoneColor(switch (k) {
    'rest' => EffortZone.rest,
    'light' => EffortZone.light,
    'moderate' => EffortZone.moderate,
    _ => EffortZone.hard,
  });

  @override
  Widget build(BuildContext context) {
    final total = zones.values.fold(0.0, (a, b) => a + b);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            height: 12,
            child: Row(
              children: [
                for (final (k, _) in _order)
                  if ((zones[k] ?? 0) > 0)
                    Expanded(
                      flex: ((zones[k]! / (total == 0 ? 1 : total)) * 1000)
                          .round()
                          .clamp(1, 1000),
                      child: Container(color: _color(k)),
                    ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 18,
          runSpacing: 10,
          children: [
            for (final (k, label) in _order)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _color(k),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${(zones[k] ?? 0).round()}s',
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

/// None / Mild / Clear fatigue scale with a marker at the session's value.
class FatigueGauge extends StatelessWidget {
  const FatigueGauge({super.key, required this.pct});
  final double pct; // drop in signal frequency, %

  static const _max = 30.0; // the scale's right end

  @override
  Widget build(BuildContext context) {
    final level = fatigueLevel(pct);
    final pos = (pct.clamp(0, _max) / _max).toDouble();
    final label = AppTextStyles.caption.copyWith(
      fontSize: 11.5,
      color: AppColors.textTertiary,
    );
    Widget segment(int flex, FatigueLevel l) => Expanded(
      flex: flex,
      child: Container(color: fatigueColor(l).withValues(alpha: 0.75)),
    );
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 22,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.centerLeft,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(5),
                    child: SizedBox(
                      height: 8,
                      // Segment widths match the thresholds: 0-5, 5-15, 15-30 %.
                      child: Row(
                        children: [
                          segment(5, FatigueLevel.none),
                          const SizedBox(width: 2),
                          segment(10, FatigueLevel.mild),
                          const SizedBox(width: 2),
                          segment(15, FatigueLevel.clear),
                        ],
                      ),
                    ),
                  ),
                  Positioned(
                    left: (w * pos - 9).clamp(0.0, w - 18),
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: fatigueColor(level),
                          width: 4,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.15),
                            blurRadius: 4,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(flex: 5, child: Text('None', style: label)),
                Expanded(flex: 10, child: Text('Mild', style: label)),
                Expanded(flex: 15, child: Text('Clear', style: label)),
              ],
            ),
          ],
        );
      },
    );
  }
}

/// Two bars: average effort early vs late in the set, with the change.
class EarlyLateBars extends StatelessWidget {
  const EarlyLateBars({super.key, required this.early, required this.late});
  final double early;
  final double late;

  @override
  Widget build(BuildContext context) {
    final top = math.max(100.0, math.max(early, late));
    final change = early <= 0 ? 0.0 : (late - early) / early * 100;
    final steady = change.abs() < 5;
    final chipColor = steady
        ? AppColors.success
        : (change < 0 ? AppColors.warning : AppColors.accent);
    Widget row(String label, double v, double alpha) => Row(
      children: [
        SizedBox(
          width: 44,
          child: Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(
              children: [
                Container(
                  height: 10,
                  color: AppColors.surfaceHighlight.withValues(alpha: 0.6),
                ),
                FractionallySizedBox(
                  widthFactor: (v / top).clamp(0.0, 1.0),
                  child: Container(
                    height: 10,
                    color: AppColors.accent.withValues(alpha: alpha),
                  ),
                ),
              ],
            ),
          ),
        ),
        SizedBox(
          width: 46,
          child: Text(
            '${v.round()}%',
            textAlign: TextAlign.right,
            style: AppTextStyles.label.copyWith(color: AppColors.textPrimary),
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Effort, first vs last third',
          style: AppTextStyles.caption.copyWith(
            fontSize: 11.5,
            color: AppColors.textTertiary,
          ),
        ),
        const SizedBox(height: 8),
        row('Early', early, 1.0),
        const SizedBox(height: 10),
        row('Late', late, 0.55),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: chipColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            steady
                ? 'Effort held steady'
                : '${change > 0 ? '+' : ''}${change.round()}% effort from early to late',
            style: AppTextStyles.caption.copyWith(
              color: chipColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}
