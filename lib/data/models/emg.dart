// EMG (muscle signal) models for timed monitoring sessions.
//
// Flow: the app starts a session on the analysis server, which runs a fixed
// timeline on the ESP32's own sample clock (relax 5 s, squeeze 5 s to
// calibrate, get ready 3 s, record 30/60/90 s). While it runs the app polls
// [EmgLiveState]; at the end the server returns an [EmgSessionReport], which
// is saved per user in Firestore (users/{uid}/emgSessions).
//
// Every effort value is "% of your max": the squeeze in calibration is 100.

import 'dart:math' as math;

import 'analysis.dart';

/// Rep-based exercises are scored per contraction; holds (plank) are scored
/// on how long and how steadily the muscle stays on.
enum EmgKind { rep, hold }

/// The exercises supported for muscle monitoring with ONE sensor: large
/// surface muscles you can place the sensor on yourself, with a clean signal.
enum EmgExercise {
  hammerCurl(
    AnalyzableExercise.hammerCurl,
    'Biceps',
    'Front of the upper arm, along the muscle',
    'Elbow bone',
    relaxCue: 'Let your arm hang loose',
    squeezeCue: 'Bend your elbow and flex your biceps hard',
  ),
  pullUp(
    AnalyzableExercise.pullUp,
    'Biceps',
    'Front of the upper arm, along the muscle',
    'Elbow bone',
    relaxCue: 'Let your arm hang loose',
    squeezeCue: 'Bend your elbow and flex your biceps hard',
  ),
  pushUp(
    AnalyzableExercise.pushUp,
    'Triceps',
    'Back of the upper arm, along the muscle',
    'Elbow bone',
    relaxCue: 'Let your arm hang loose',
    squeezeCue: 'Straighten your arm and tense the back of it',
  ),
  shoulderPress(
    AnalyzableExercise.shoulderPress,
    'Front deltoid',
    'Front of the shoulder',
    'Collarbone',
    relaxCue: 'Let your arm rest by your side',
    squeezeCue: 'Push your palm hard into a wall in front of you',
  ),
  lateralRaise(
    AnalyzableExercise.lateralRaise,
    'Side deltoid',
    'Outside of the shoulder',
    'Collarbone',
    relaxCue: 'Let your arm rest by your side',
    squeezeCue: 'Press your arm out sideways into a wall',
  ),
  squat(
    AnalyzableExercise.squat,
    'Outer quad',
    'Outer thigh, a hand above the knee',
    'Bony outer knee',
    relaxCue: 'Sit down and let your leg go loose',
    squeezeCue: 'Straighten your knee and tighten your thigh',
  ),
  romanianDeadlift(
    AnalyzableExercise.romanianDeadlift,
    'Hamstrings',
    'Back of the thigh, mid-way',
    'Bony outer knee',
    relaxCue: 'Sit down and let your leg go loose',
    squeezeCue: 'Dig your heel into the floor and pull back',
  ),
  plank(
    AnalyzableExercise.plank,
    'Abs',
    'Beside the navel, vertical',
    'Hip bone',
    relaxCue: 'Sit tall and breathe normally',
    squeezeCue: 'Brace your abs hard, like bracing for a punch',
    kind: EmgKind.hold,
  );

  const EmgExercise(
    this.exercise,
    this.muscle,
    this.placement,
    this.reference, {
    required this.relaxCue,
    required this.squeezeCue,
    this.kind = EmgKind.rep,
  });

  final AnalyzableExercise exercise;
  final String muscle;
  final String placement;
  final String reference;
  final String relaxCue; // what to do during calibration, step 1
  final String squeezeCue; // step 2: a hard, safe contraction
  final EmgKind kind;

  String get label => exercise.label;

  /// Fits the 2-column exercise grid.
  String get shortLabel =>
      this == EmgExercise.romanianDeadlift ? 'Romanian DL' : label;
  String get slug => exercise.slug;
  String get imagePath => exercise.imagePath;

  static EmgExercise? fromSlug(String? slug) {
    for (final e in values) {
      if (e.slug == slug) return e;
    }
    return null;
  }
}

/// Session lengths offered in the app (the server accepts exactly these).
const kEmgDurations = [30, 60, 90];

/// Calibration phases on the server (relax, squeeze), in seconds.
const kEmgCalibrationSeconds = 5;

/// `GET /emg/status`: is a sensor streaming right now?
class EmgSensorStatus {
  const EmgSensorStatus({required this.connected, this.device});

  static const offline = EmgSensorStatus(connected: false);

  final bool connected;
  final String? device;

  factory EmgSensorStatus.fromJson(Map<String, dynamic> j) => EmgSensorStatus(
    connected: j['connected'] == true,
    device: j['device'] as String?,
  );
}

enum EmgPhase { relax, squeeze, ready, recording, done, failed }

/// One poll of `GET /emg/session/<id>`.
class EmgLiveState {
  const EmgLiveState({
    required this.phase,
    this.phaseLeft = 0,
    this.phaseTotal = 0,
    this.elapsed = 0,
    this.effortNow = 0,
    this.level = 0,
    this.trace = const [],
    this.traceWindowS = 8,
    this.traceHz = 20,
    this.contractions = 0,
    this.failure,
    this.report,
  });

  final EmgPhase phase;
  final double phaseLeft; // seconds left in this phase
  final double phaseTotal;
  final double elapsed; // seconds recorded so far
  final double effortNow; // % of max
  final double level; // raw signal level during calibration (ADC counts)
  final List<double> trace; // last ~8 s of effort %, oldest first
  final double traceWindowS; // seconds a full trace covers (fixed x scale)
  final int contractions;
  final String? failure; // "weak_squeeze" | "sensor_lost"
  final EmgSessionReport? report;

  /// Points in a full trace window; a shorter trace is right-aligned to it.
  int get traceWindowPoints => math.max(2, (traceWindowS * traceHz).round());

  final int traceHz;

  double get phaseProgress =>
      phaseTotal <= 0 ? 0 : (1 - phaseLeft / phaseTotal).clamp(0.0, 1.0);

  factory EmgLiveState.fromJson(Map<String, dynamic> j) {
    final phase = EmgPhase.values.firstWhere(
      (p) => p.name == j['phase'],
      orElse: () => EmgPhase.failed,
    );
    final rep = j['report'];
    return EmgLiveState(
      phase: phase,
      phaseLeft: _d(j['phase_left_s']),
      phaseTotal: _d(j['phase_total_s']),
      elapsed: _d(j['elapsed_s']),
      effortNow: _d(j['effort_now']),
      level: _d(j['level']),
      trace: _doubles(j['trace']),
      traceWindowS: j['trace_window_s'] is num && (j['trace_window_s'] as num) > 0
          ? (j['trace_window_s'] as num).toDouble()
          : 8,
      traceHz: (j['trace_hz'] as num?)?.toInt() ?? 20,
      contractions: (j['contractions'] as num?)?.toInt() ?? 0,
      failure: j['reason'] as String?,
      report: rep is Map
          ? EmgSessionReport.fromServer(Map<String, dynamic>.from(rep))
          : null,
    );
  }
}

/// A contraction (rep) found in the recording, in seconds from its start.
class EmgContraction {
  const EmgContraction(this.start, this.end, this.peak);
  final double start;
  final double end;
  final double peak; // % of max

  Map<String, dynamic> toJson() => {
    'start_s': start,
    'end_s': end,
    'peak': peak,
  };
  factory EmgContraction.fromJson(Map<String, dynamic> j) =>
      EmgContraction(_d(j['start_s']), _d(j['end_s']), _d(j['peak']));
}

/// A stretch of the recording the server rejected (clipping, a cable knock,
/// lost packets), in seconds from its start. The chart shades it.
class EmgSpan {
  const EmgSpan(this.start, this.end);
  final double start;
  final double end;

  Map<String, dynamic> toJson() => {'start_s': start, 'end_s': end};
  factory EmgSpan.fromJson(Map<String, dynamic> j) =>
      EmgSpan(_d(j['start_s']), _d(j['end_s']));
}

List<EmgSpan> _spans(Object? v) => [
  for (final e in (v as List? ?? const []))
    if (e is Map) EmgSpan.fromJson(Map<String, dynamic>.from(e)),
];

/// The finished session: everything the report screen draws, all computed by
/// the server from the real signal.
class EmgSessionReport {
  const EmgSessionReport({
    required this.id,
    required this.exerciseSlug,
    required this.createdAt,
    required this.durationS,
    required this.kind,
    required this.timelineHz,
    required this.timeline,
    required this.peak,
    required this.avgWorking,
    required this.contractions,
    required this.timeUnderTension,
    required this.fatiguePct,
    required this.mdfTimes,
    required this.mdfHz,
    required this.zones,
    this.artifacts = const [],
  });

  final String id;
  final String exerciseSlug;
  final DateTime createdAt;
  final int durationS;
  final EmgKind kind;
  final int timelineHz;
  final List<double> timeline; // effort % over the recording
  final double peak;
  final double avgWorking; // mean effort while the muscle was working
  final List<EmgContraction> contractions;
  final double timeUnderTension; // seconds
  final double? fatiguePct; // drop in median frequency; null = not enough data
  final List<double> mdfTimes;
  final List<double> mdfHz;
  final Map<String, double> zones; // rest / light / moderate / hard, seconds
  final List<EmgSpan> artifacts; // rejected stretches (timeline is bridged)

  /// Seconds of the recording that were rejected.
  double get artifactSeconds =>
      artifacts.fold(0.0, (a, s) => a + math.max(0, s.end - s.start));

  EmgExercise? get exercise => EmgExercise.fromSlug(exerciseSlug);
  List<double> get repPeaks => [for (final c in contractions) c.peak];

  /// How evenly the reps were pushed: spread of rep peaks as a % of their
  /// average (coefficient of variation). Null with fewer than 3 reps.
  double? get repSpread {
    final p = repPeaks;
    if (p.length < 3) return null;
    final mean = p.reduce((a, b) => a + b) / p.length;
    if (mean <= 0) return null;
    var v = 0.0;
    for (final x in p) {
      v += (x - mean) * (x - mean);
    }
    return math.sqrt(v / p.length) / mean * 100;
  }

  /// Average effort early vs late in the set: rep peaks of the first and last
  /// third of reps, or (holds / few reps) mean effort of the first and last
  /// third of the working timeline. Null when there is too little data.
  (double early, double late)? get earlyVsLate {
    if (kind == EmgKind.rep && contractions.length >= 4) {
      final p = repPeaks;
      final n = math.max(1, p.length ~/ 3);
      return (_mean(p.sublist(0, n)), _mean(p.sublist(p.length - n)));
    }
    final working = [
      for (final v in timeline)
        if (v >= 10) v,
    ];
    if (working.length < 30) return null;
    final n = working.length ~/ 3;
    return (
      _mean(working.sublist(0, n)),
      _mean(working.sublist(working.length - n)),
    );
  }

  /// From the server's report JSON (snake_case, created = unix seconds).
  factory EmgSessionReport.fromServer(Map<String, dynamic> j) {
    final created = j['created'];
    return EmgSessionReport(
      id: (j['id'] as String?) ?? '',
      exerciseSlug: (j['exercise'] as String?) ?? '',
      createdAt: created is num
          ? DateTime.fromMillisecondsSinceEpoch((created * 1000).round())
          : DateTime.now(),
      durationS: (j['duration_s'] as num?)?.toInt() ?? 0,
      kind: j['kind'] == 'hold' ? EmgKind.hold : EmgKind.rep,
      timelineHz: (j['timeline_hz'] as num?)?.toInt() ?? 20,
      timeline: _doubles(j['timeline']),
      peak: _d(j['peak']),
      avgWorking: _d(j['avg_working']),
      contractions: [
        for (final c in (j['contractions'] as List? ?? const []))
          if (c is Map) EmgContraction.fromJson(Map<String, dynamic>.from(c)),
      ],
      timeUnderTension: _d(j['time_under_tension']),
      fatiguePct: (j['fatigue_pct'] as num?)?.toDouble(),
      mdfTimes: _doubles(j['mdf_times']),
      mdfHz: _doubles(j['mdf_hz']),
      zones: _zones(j['zones']),
      artifacts: _spans(j['artifacts']),
    );
  }

  /// Firestore shape (camelCase, like the other per-user documents).
  Map<String, dynamic> toJson() => {
    'id': id,
    'exercise': exerciseSlug,
    'createdAt': createdAt.toIso8601String(),
    'durationS': durationS,
    'kind': kind.name,
    'timelineHz': timelineHz,
    'timeline': timeline,
    'peak': peak,
    'avgWorking': avgWorking,
    'contractions': [for (final c in contractions) c.toJson()],
    'timeUnderTension': timeUnderTension,
    'fatiguePct': fatiguePct,
    'mdfTimes': mdfTimes,
    'mdfHz': mdfHz,
    'zones': zones,
    'artifacts': [for (final s in artifacts) s.toJson()],
  };

  factory EmgSessionReport.fromJson(Map<String, dynamic> j) => EmgSessionReport(
    id: (j['id'] as String?) ?? '',
    exerciseSlug: (j['exercise'] as String?) ?? '',
    createdAt:
        DateTime.tryParse((j['createdAt'] as String?) ?? '') ?? DateTime.now(),
    durationS: (j['durationS'] as num?)?.toInt() ?? 0,
    kind: j['kind'] == 'hold' ? EmgKind.hold : EmgKind.rep,
    timelineHz: (j['timelineHz'] as num?)?.toInt() ?? 20,
    timeline: _doubles(j['timeline']),
    peak: _d(j['peak']),
    avgWorking: _d(j['avgWorking']),
    contractions: [
      for (final c in (j['contractions'] as List? ?? const []))
        if (c is Map) EmgContraction.fromJson(Map<String, dynamic>.from(c)),
    ],
    timeUnderTension: _d(j['timeUnderTension']),
    fatiguePct: (j['fatiguePct'] as num?)?.toDouble(),
    mdfTimes: _doubles(j['mdfTimes']),
    mdfHz: _doubles(j['mdfHz']),
    zones: _zones(j['zones']),
    artifacts: _spans(j['artifacts']),
  );
}

double _mean(List<double> v) =>
    v.isEmpty ? 0 : v.reduce((a, b) => a + b) / v.length;

double _d(Object? v) =>
    (v is num && v.toDouble().isFinite) ? v.toDouble() : 0.0;

List<double> _doubles(Object? v) => [
  for (final e in (v as List? ?? const []))
    if (e is num && e.toDouble().isFinite) e.toDouble(),
];

Map<String, double> _zones(Object? v) {
  final m = v is Map ? v : const {};
  return {
    for (final k in const ['rest', 'light', 'moderate', 'hard']) k: _d(m[k]),
  };
}
