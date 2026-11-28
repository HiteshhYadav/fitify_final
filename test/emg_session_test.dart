import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitify/data/models/emg.dart';
import 'package:fitify/data/services/emg_insights.dart';
import 'package:fitify/features/app/widgets/emg_charts.dart';

/// Shape of a finished session as scripts/emg_receiver.py returns it.
Map<String, dynamic> serverReport({
  double? fatigue = 14.9,
  String kind = 'rep',
  double peak = 75.4,
  List<double> repPeaks = const [64.0, 66.8, 75.4, 63.0, 52.0, 50.0],
}) =>
    {
      'id': 'abc123',
      'exercise': kind == 'hold' ? 'plank' : 'hammer curl',
      'kind': kind,
      'duration_s': 30,
      'created': 1793367000.5,
      'timeline_hz': 20,
      'timeline': [0.0, 0.0, 12.5, 64.0, 30.0, 0.0],
      'peak': peak,
      'avg_working': 54.4,
      'contractions': [
        for (var i = 0; i < repPeaks.length; i++)
          {'start_s': i * 3.5, 'end_s': i * 3.5 + 1.2, 'peak': repPeaks[i]},
      ],
      'time_under_tension': 7.2,
      'fatigue_pct': fatigue,
      'mdf_times': [1.0, 2.0],
      'mdf_hz': [150.0, 140.0],
      'zones': {'rest': 17.6, 'light': 0.5, 'moderate': 8.3, 'hard': 3.6},
      'artifacts': [
        {'start_s': 4.95, 'end_s': 5.05},
        {'start_s': 12.0, 'end_s': 12.25},
      ],
      'artifact_s': 0.35,
    };

void main() {
  test('server report parses and survives the Firestore round-trip', () {
    final r = EmgSessionReport.fromServer(serverReport());
    expect(r.exercise, EmgExercise.hammerCurl);
    expect(r.contractions.length, 6);
    expect(r.zones['moderate'], 8.3);

    final back = EmgSessionReport.fromJson(r.toJson());
    expect(back.id, 'abc123');
    expect(back.timeline, r.timeline);
    expect(back.fatiguePct, 14.9);
    expect(back.repPeaks, r.repPeaks);
    expect(back.createdAt, r.createdAt);
  });

  test('live poll states parse, including the calibration signal level', () {
    final squeeze = EmgLiveState.fromJson({
      'id': 'x',
      'phase': 'squeeze',
      'level': 165.7,
      'phase_left_s': 2.5,
      'phase_total_s': 5.0,
    });
    expect(squeeze.phase, EmgPhase.squeeze);
    expect(squeeze.level, 165.7);
    expect(squeeze.phaseProgress, closeTo(0.5, 1e-9));

    final failed = EmgLiveState.fromJson(
        {'id': 'x', 'phase': 'failed', 'reason': 'weak_squeeze'});
    expect(failed.failure, 'weak_squeeze');

    final done = EmgLiveState.fromJson(
        {'id': 'x', 'phase': 'done', 'report': serverReport()});
    expect(done.report?.peak, 75.4);
  });

  test('rep spread and early-vs-late come from the rep peaks', () {
    final r = EmgSessionReport.fromServer(serverReport());
    expect(r.repSpread, greaterThan(12)); // 50..75: uneven
    final (early, late) = r.earlyVsLate!;
    expect(early, closeTo((64.0 + 66.8) / 2, 1e-9));
    expect(late, closeTo((52.0 + 50.0) / 2, 1e-9));

    final few = EmgSessionReport.fromServer(serverReport(repPeaks: [60, 62]));
    expect(few.repSpread, isNull);
  });

  test('highlights: at most 3, real numbers only, no long dashes', () {
    final r = EmgSessionReport.fromServer(serverReport());
    final h = emgInsights(r);
    expect(h.length, 3);
    expect(h.first.kind, EmgInsightKind.fatigue);
    expect(h.first.title, 'Mild fatigue'); // 14.9% is under 15
    final uneven = h.firstWhere((i) => i.kind == EmgInsightKind.consistency);
    expect(uneven.detail, contains('Rep 6 dropped to 50%'));
    for (final i in h) {
      expect('${i.title} ${i.detail}'.contains(String.fromCharCode(0x2014)),
          isFalse);
    }
  });

  test('highlights flag a weak calibration first', () {
    final h = emgInsights(
        EmgSessionReport.fromServer(serverReport(peak: 150, fatigue: null)));
    expect(h.first.kind, EmgInsightKind.calibration);
    expect(h.first.tone, EmgInsightTone.warn);
  });

  test('hold sessions report time held, not reps', () {
    final h = emgInsights(EmgSessionReport.fromServer(
        serverReport(kind: 'hold', fatigue: 2, repPeaks: const [])));
    expect(h.map((i) => i.kind), contains(EmgInsightKind.hold));
    expect(h.first.title, 'Stayed fresh');
  });

  test('thresholds match the server zones and the fatigue gauge', () {
    expect(effortZone(5), EffortZone.rest);
    expect(effortZone(29.9), EffortZone.light);
    expect(effortZone(45), EffortZone.moderate);
    expect(effortZone(60), EffortZone.hard);
    expect(fatigueLevel(4.9), FatigueLevel.none);
    expect(fatigueLevel(5), FatigueLevel.mild);
    expect(fatigueLevel(15), FatigueLevel.clear);
  });

  test('the 8 supported exercises each have calibration cues', () {
    expect(EmgExercise.values.length, 8);
    for (final e in EmgExercise.values) {
      expect(e.relaxCue, isNotEmpty);
      expect(e.squeezeCue, isNotEmpty);
    }
    expect(EmgExercise.fromSlug('russian twist'), isNull);
    expect(EmgExercise.plank.kind, EmgKind.hold);
  });

  test('rejected stretches survive parsing and the Firestore round-trip', () {
    final r = EmgSessionReport.fromServer(serverReport());
    expect(r.artifacts.length, 2);
    expect(r.artifactSeconds, closeTo(0.35, 1e-9));
    final back = EmgSessionReport.fromJson(r.toJson());
    expect(back.artifacts.length, 2);
    expect(back.artifacts.last.start, 12.0);
    // Older saved sessions have no artifacts field.
    final old = Map<String, dynamic>.from(r.toJson())..remove('artifacts');
    expect(EmgSessionReport.fromJson(old).artifacts, isEmpty);
  });

  test('live trace carries its fixed window length', () {
    final s = EmgLiveState.fromJson({
      'id': 'x',
      'phase': 'recording',
      'trace': [1.0, 2.0],
      'trace_hz': 20,
      'trace_window_s': 8,
    });
    expect(s.traceWindowPoints, 160);
    // Servers that predate the field still give a sensible window.
    final legacy = EmgLiveState.fromJson(
        {'id': 'x', 'phase': 'recording', 'trace': [1.0]});
    expect(legacy.traceWindowPoints, 160);
  });

  test('chart helpers: round gridlines, stable axis top, peak-keeping thinning',
      () {
    expect(niceTicks(0, 100, 5), [0, 25, 50, 75, 100]);
    expect(niceTicks(0, 100, 3), [0, 50, 100]);
    expect(niceTicks(0, 75, 4), [0, 25, 50, 75]);
    expect(niceCeil(83, floor: 80), 100);
    expect(niceCeil(10, floor: 80), 100);
    expect(niceCeil(230, floor: 80), 250);

    // 1000 points with a single narrow peak: thinning keeps the peak.
    final pts = [
      for (var i = 0; i < 1000; i++)
        Offset(i.toDouble(), i == 503 ? 0 : 100 + math.sin(i / 7)),
    ];
    final thin = lttb(pts, 100);
    expect(thin.length, 100);
    expect(thin.first, pts.first);
    expect(thin.last, pts.last);
    expect(thin.map((p) => p.dy).reduce(math.min), 0);
    for (var i = 1; i < thin.length; i++) {
      expect(thin[i].dx, greaterThan(thin[i - 1].dx));
    }
  });

  testWidgets('line chart paints a long series, gaps and a short live window',
      (tester) async {
    final long = [for (var i = 0; i < 1800; i++) 40 + 40 * math.sin(i / 11)];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              EmgLineChart(
                values: long,
                minY: 0,
                maxY: 100,
                gaps: const [(0.2, 0.25)],
                bands: const [(0.5, 0.6)],
                yLabel: (v) => '${v.round()}%',
                xStartLabel: '0s',
                xEndLabel: '90s',
              ),
              EmgLineChart(
                values: const [0, 0, 3, 40, 80, 60],
                minY: 0,
                maxY: 100,
                windowLength: 160,
                liveDot: true,
              ),
              const EmgLineChart(values: []),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
