import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/models/emg.dart';
import '../../../data/services/emg_insights.dart';
import '../providers/emg_provider.dart';
import '../widgets/emg_charts.dart';

/// "30 Oct, 4:21 PM" without pulling in intl.
String formatSessionDate(DateTime d) {
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final m = d.minute.toString().padLeft(2, '0');
  return '${d.day} ${months[d.month - 1]}, $h:$m ${d.hour < 12 ? 'AM' : 'PM'}';
}

/// A finished session: headline numbers, highlights, then the charts. Every
/// value is computed by the server from the real signal.
class EmgReportScreen extends StatelessWidget {
  const EmgReportScreen({super.key, required this.sessionId});
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    final r = context.watch<EmgProvider>().byId(sessionId);
    return Scaffold(
      backgroundColor: AppColors.background,
      body: AmbientBackground(
        child: SafeArea(
          bottom: false,
          child: r == null
              ? Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.arrow_back_ios_new_rounded,
                          size: 20,
                        ),
                      ),
                      const Expanded(
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    ],
                  ),
                )
              : ScrollConfiguration(
                  behavior: const EmgScrollBehavior(),
                  child: _Report(report: r),
                ),
        ),
      ),
    );
  }
}

class _Report extends StatelessWidget {
  const _Report({required this.report});
  final EmgSessionReport report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final ex = r.exercise;
    final hold = r.kind == EmgKind.hold;
    final bands = r.durationS <= 0
        ? const <(double, double)>[]
        : [
            for (final c in r.contractions)
              (c.start / r.durationS, c.end / r.durationS),
          ];
    final gaps = r.durationS <= 0
        ? const <(double, double)>[]
        : [
            for (final g in r.artifacts)
              (g.start / r.durationS, g.end / r.durationS),
          ];
    final insights = emgInsights(r);
    final earlyLate = r.earlyVsLate;
    // Next 25% step above the peak (at least 50%), so the line fills the card.
    final topY = math.max(50.0, (r.peak * 1.05 / 25).ceil() * 25.0);

    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          ),
        ),
        Text(ex?.label ?? r.exerciseSlug, style: AppTextStyles.display),
        const SizedBox(height: 4),
        Text(
          '${ex?.muscle ?? ''}  ·  ${r.durationS} s  ·  ${formatSessionDate(r.createdAt)}',
          style: AppTextStyles.body.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 18),
        _Summary(report: r),
        if (insights.isNotEmpty) _Highlights(insights: insights),
        _Section(
          title: 'Effort',
          trailing: '% of your max',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              EmgLineChart(
                values: r.timeline,
                minY: 0,
                maxY: topY,
                height: 160,
                bands: bands,
                gaps: gaps,
                yLabel: (v) => '${v.round()}%',
                xStartLabel: '0s',
                xEndLabel: '${r.durationS}s',
              ),
              if (gaps.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  'Shaded: ${r.artifactSeconds.toStringAsFixed(1)} s of signal '
                  'removed (cable movement, clipping or lost data). The line '
                  'is joined across it.',
                  style: AppTextStyles.caption.copyWith(
                    fontSize: 11.5,
                    color: AppColors.textTertiary,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!hold && r.contractions.length >= 2)
          _Section(
            title: 'Each rep',
            trailing: 'Dashed: average',
            child: RepBars(values: r.repPeaks, height: 112),
          ),
        if (r.fatiguePct != null || earlyLate != null)
          _Section(
            title: 'Fatigue',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (r.fatiguePct != null) FatigueGauge(pct: r.fatiguePct!),
                if (r.fatiguePct != null && earlyLate != null)
                  const SizedBox(height: 18),
                if (earlyLate != null)
                  EarlyLateBars(early: earlyLate.$1, late: earlyLate.$2),
              ],
            ),
          ),
        _Section(
          title: 'Effort zones',
          child: ZoneBar(zones: r.zones),
        ),
      ],
    );
  }
}

/// The four headline numbers in one card, values coloured by meaning.
class _Summary extends StatelessWidget {
  const _Summary({required this.report});
  final EmgSessionReport report;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final f = r.fatiguePct;
    final cells = [
      _Cell(
        'Peak effort',
        '${r.peak.round()}',
        '%',
        effortZoneTextColor(effortZone(r.peak)),
      ),
      _Cell(
        'Avg effort',
        '${r.avgWorking.round()}',
        '%',
        effortZoneTextColor(effortZone(r.avgWorking)),
      ),
      r.kind == EmgKind.hold
          ? _Cell(
              'Time held',
              '${r.timeUnderTension.round()}',
              's',
              AppColors.accent,
            )
          : _Cell('Reps', '${r.contractions.length}', '', AppColors.accent),
      f == null
          ? _Cell(
              'Under tension',
              '${r.timeUnderTension.round()}',
              's',
              AppColors.accent,
            )
          : _Cell(
              'Fatigue',
              '${f.clamp(0, 100).round()}',
              '%',
              fatigueColor(fatigueLevel(f)),
            ),
    ];
    final line = AppColors.border;
    Widget row(_Cell a, _Cell b) => IntrinsicHeight(
      child: Row(
        children: [
          Expanded(child: a),
          Container(width: 0.8, color: line),
          Expanded(child: b),
        ],
      ),
    );
    return GlassSurface(
      radius: 24,
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          row(cells[0], cells[1]),
          Container(height: 0.8, color: line),
          row(cells[2], cells[3]),
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell(this.label, this.value, this.unit, this.color);
  final String label;
  final String value;
  final String unit;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 13, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: AppTextStyles.caption.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                value,
                style: AppTextStyles.statValue.copyWith(
                  fontSize: 38,
                  height: 1.05,
                  color: color,
                ),
              ),
              if (unit.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 2, bottom: 4),
                  child: Text(
                    unit,
                    style: AppTextStyles.statValue.copyWith(
                      fontSize: 18,
                      color: color.withValues(alpha: 0.7),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Up to three plain takeaways, each with a tinted icon.
class _Highlights extends StatelessWidget {
  const _Highlights({required this.insights});
  final List<EmgInsight> insights;

  IconData _icon(EmgInsight i) => switch (i.kind) {
    EmgInsightKind.calibration => Icons.tune_rounded,
    EmgInsightKind.fatigue =>
      i.tone == EmgInsightTone.good
          ? Icons.battery_full_rounded
          : Icons.battery_3_bar_rounded,
    EmgInsightKind.consistency => Icons.equalizer_rounded,
    EmgInsightKind.intensity => Icons.local_fire_department_rounded,
    EmgInsightKind.hold => Icons.timer_rounded,
  };

  Color _tone(EmgInsightTone t) => switch (t) {
    EmgInsightTone.good => AppColors.success,
    EmgInsightTone.neutral => AppColors.accent,
    EmgInsightTone.warn => AppColors.warning,
  };

  @override
  Widget build(BuildContext context) {
    return _Section(
      title: 'Highlights',
      child: Column(
        children: [
          for (var n = 0; n < insights.length; n++) ...[
            if (n > 0) const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: _tone(insights[n].tone).withValues(alpha: 0.13),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    _icon(insights[n]),
                    size: 18,
                    color: _tone(insights[n].tone),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        insights[n].title,
                        style: AppTextStyles.label.copyWith(
                          color: AppColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        insights[n].detail,
                        style: AppTextStyles.caption.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child, this.trailing});
  final String title;
  final String? trailing; // small right-aligned hint, e.g. units
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: GlassSurface(
        radius: 24,
        padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(title, style: AppTextStyles.title.copyWith(fontSize: 17)),
                const Spacer(),
                if (trailing != null)
                  Text(
                    trailing!,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 11.5,
                      color: AppColors.textTertiary,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}
