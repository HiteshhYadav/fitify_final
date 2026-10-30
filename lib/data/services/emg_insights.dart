import '../models/emg.dart';

/// Short, rule-based takeaways for an EMG session report. Deterministic and
/// built only from the session's numbers (no LLM), so they read like a
/// coach's notes, not generated text. The report shows the top three.

enum EmgInsightKind { calibration, fatigue, consistency, intensity, hold }

enum EmgInsightTone { good, neutral, warn }

class EmgInsight {
  const EmgInsight(this.kind, this.tone, this.title, this.detail);
  final EmgInsightKind kind;
  final EmgInsightTone tone;
  final String title;
  final String detail;
}

enum FatigueLevel { none, mild, clear }

/// Thresholds on the drop in median frequency (%).
FatigueLevel fatigueLevel(double pct) => pct >= 15
    ? FatigueLevel.clear
    : (pct >= 5 ? FatigueLevel.mild : FatigueLevel.none);

/// Effort zones, the same cut-offs the server uses for the zone seconds.
enum EffortZone { rest, light, moderate, hard }

EffortZone effortZone(double pct) => pct < 10
    ? EffortZone.rest
    : (pct < 30
          ? EffortZone.light
          : (pct < 60 ? EffortZone.moderate : EffortZone.hard));

List<EmgInsight> emgInsights(EmgSessionReport r, {int max = 3}) {
  final out = <EmgInsight>[];
  final muscle = (r.exercise?.muscle ?? 'muscle').toLowerCase();

  if (r.peak < 15) {
    out.add(
      EmgInsight(
        EmgInsightKind.calibration,
        EmgInsightTone.warn,
        'Weak signal',
        'Your $muscle barely switched on. Re-check the sensor spot.',
      ),
    );
  } else if (r.peak > 105) {
    out.add(
      const EmgInsight(
        EmgInsightKind.calibration,
        EmgInsightTone.warn,
        'Squeeze harder when calibrating',
        'Some reps beat your calibration max, so % may read high.',
      ),
    );
  }

  final f = r.fatiguePct;
  if (f != null) {
    switch (fatigueLevel(f)) {
      case FatigueLevel.clear:
        out.add(
          EmgInsight(
            EmgInsightKind.fatigue,
            EmgInsightTone.warn,
            'Muscle tiring',
            'Signal frequency fell ${f.round()}%. Rest before the next set.',
          ),
        );
      case FatigueLevel.mild:
        out.add(
          EmgInsight(
            EmgInsightKind.fatigue,
            EmgInsightTone.neutral,
            'Mild fatigue',
            'Signal frequency fell ${f.round()}% by the end.',
          ),
        );
      case FatigueLevel.none:
        out.add(
          const EmgInsight(
            EmgInsightKind.fatigue,
            EmgInsightTone.good,
            'Stayed fresh',
            'No sign of fatigue. There is room to push harder.',
          ),
        );
    }
  }

  if (r.kind == EmgKind.hold) {
    out.add(
      EmgInsight(
        EmgInsightKind.hold,
        EmgInsightTone.neutral,
        'Held ${r.timeUnderTension.round()} s',
        'Averaging ${r.avgWorking.round()}% of your max while holding.',
      ),
    );
  } else {
    final spread = r.repSpread;
    if (spread != null) {
      if (spread <= 12) {
        out.add(
          EmgInsight(
            EmgInsightKind.consistency,
            EmgInsightTone.good,
            'Steady reps',
            'Every rep within ${spread.round()}% of the others.',
          ),
        );
      } else {
        final peaks = r.repPeaks;
        var low = 0;
        for (var i = 1; i < peaks.length; i++) {
          if (peaks[i] < peaks[low]) low = i;
        }
        out.add(
          EmgInsight(
            EmgInsightKind.consistency,
            spread > 25 ? EmgInsightTone.warn : EmgInsightTone.neutral,
            'Uneven reps',
            'Rep ${low + 1} dropped to ${peaks[low].round()}%. Aim for the same squeeze each rep.',
          ),
        );
      }
    }
  }

  if (r.peak >= 15) {
    final zone = effortZone(r.avgWorking);
    final (title, detail) = switch (zone) {
      EffortZone.hard => (
        'Hard effort',
        'You worked at ${r.avgWorking.round()}% of your max on average.',
      ),
      EffortZone.moderate => (
        'Moderate effort',
        'You worked at ${r.avgWorking.round()}% of your max on average.',
      ),
      _ => (
        'Light effort',
        'Only ${r.avgWorking.round()}% of your max. Try a heavier load.',
      ),
    };
    out.add(
      EmgInsight(
        EmgInsightKind.intensity,
        zone == EffortZone.light || zone == EffortZone.rest
            ? EmgInsightTone.neutral
            : EmgInsightTone.good,
        title,
        detail,
      ),
    );
  }

  return out.take(max).toList();
}
