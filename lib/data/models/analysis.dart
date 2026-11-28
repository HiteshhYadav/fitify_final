import 'package:flutter/material.dart';

import '../services/analysis_server_config.dart';

/// Post-workout video analysis domain models. The flagship feature: users
/// upload a recorded video of an exercise, the analysis server evaluates it,
/// and a detailed report is returned. No real-time/camera processing.

/// The 12 exercises our pose classifier recognises (must match the model's
/// label map). `slug` is the lower-case name the ML backend returns.
enum AnalyzableExercise {
  squat('Squat', 'squat', Icons.accessibility_new_rounded, 'squat.png'),
  deadlift('Deadlift', 'deadlift', Icons.fitness_center_rounded, 'deadlift.png'),
  romanianDeadlift('Romanian Deadlift', 'romanian deadlift', Icons.straighten_rounded, 'romanian_deadlift.png'),
  pushUp('Push-Up', 'push-up', Icons.sports_martial_arts_rounded, 'pushup.png'),
  pullUp('Pull-Up', 'pull up', Icons.sports_handball_rounded, 'pullup.png'),
  shoulderPress('Shoulder Press', 'shoulder press', Icons.sports_gymnastics_rounded, 'shoulder_press.png'),
  hammerCurl('Hammer Curl', 'hammer curl', Icons.sports_mma_rounded, 'hammer_curl.png'),
  lateralRaise('Lateral Raise', 'lateral raise', Icons.open_in_full_rounded, 'lateral_raise.png'),
  plank('Plank', 'plank', Icons.airline_seat_flat_rounded, 'plank.png'),
  legRaises('Leg Raises', 'leg raises', Icons.airline_seat_legroom_extra_rounded, 'leg_raises.png'),
  russianTwist('Russian Twist', 'russian twist', Icons.rotate_right_rounded, 'russian_twist.png'),
  hipThrust('Hip Thrust', 'hip thrust', Icons.airline_seat_recline_normal_rounded, 'hip_thrust.png');

  const AnalyzableExercise(this.label, this.slug, this.icon, this.imageFileName);
  final String label;
  final String slug;
  final IconData icon;
  final String imageFileName;

  String get imagePath => 'assets/images/exercises/$imageFileName';
}

enum AnalysisStatus { processing, complete, failed }

/// A single scored dimension (0-100) shown in the report + radar chart.
class MetricScore {
  final String label;
  final int score; // 0..100
  const MetricScore(this.label, this.score);

  Map<String, dynamic> toJson() => {'label': label, 'score': score};
  factory MetricScore.fromJson(Map<String, dynamic> j) =>
      MetricScore((j['label'] as String?) ?? '', (j['score'] as num?)?.round() ?? 0);
}

class DetectedIssue {
  final String title;
  final String severity; // 'minor' | 'moderate' | 'major'
  const DetectedIssue(this.title, this.severity);

  Map<String, dynamic> toJson() => {'title': title, 'severity': severity};
  factory DetectedIssue.fromJson(Map<String, dynamic> j) => DetectedIssue(
      (j['title'] as String?) ?? '', (j['severity'] as String?) ?? 'minor');
}

class AnalysisReport {
  final String id;
  final AnalyzableExercise exercise;
  final DateTime createdAt;
  final AnalysisStatus status;
  final int overallScore; // 0..100

  /// Posture, Movement Quality, Range of Motion, Joint Angles, Stability.
  final List<MetricScore> metrics;
  final List<DetectedIssue> issues;
  final List<String> recommendations;

  final int? repCount;
  final int? holdSeconds;
  final String? overlayVideoPath;
  final String? videoPath;

  /// `true` when [overlayVideoPath] is an http(s) URL served by the analysis
  /// server (streamed) rather than a local file path.
  final bool overlayIsNetwork;

  /// 0..1 confidence from the pose classifier (null when the server did not
  /// report one).
  final double? confidence;

  /// Real per-clip numbers straight from the model (null / empty when unknown).
  final double? avgRom; // 0..1 fraction of full ROM
  final double? avgTempo; // seconds per rep
  final double? symmetry; // left/right degrees apart, null if n/a
  final List<double> romPerRep; // 0..100 %
  final List<double> tempoPerRep; // seconds
  final List<double> angleSignal; // joint angle over time (down-sampled)
  final String? signalUnit; // e.g. "elbow angle"

  const AnalysisReport({
    required this.id,
    required this.exercise,
    required this.createdAt,
    required this.status,
    required this.overallScore,
    this.metrics = const [],
    this.issues = const [],
    this.recommendations = const [],
    this.repCount,
    this.holdSeconds,
    this.overlayVideoPath,
    this.videoPath,
    this.overlayIsNetwork = false,
    this.confidence,
    this.avgRom,
    this.avgTempo,
    this.symmetry,
    this.romPerRep = const [],
    this.tempoPerRep = const [],
    this.angleSignal = const [],
    this.signalUnit,
  });

  /// Firestore shape for `users/{uid}/analysisHistory/{id}`: the full report
  /// metrics plus a reference to the generated overlay video.
  Map<String, dynamic> toJson() => {
        'id': id,
        'exercise': exercise.slug,
        'createdAt': createdAt.toIso8601String(),
        'status': status.name,
        'overallScore': overallScore,
        'metrics': [for (final m in metrics) m.toJson()],
        'issues': [for (final i in issues) i.toJson()],
        'recommendations': recommendations,
        'repCount': repCount,
        'holdSeconds': holdSeconds,
        // Reference to the rendered skeleton-overlay clip and the source clip
        // on this device. A server clip is stored as its path (`/video/<id>`),
        // not the full URL, so it still resolves on another device.
        'overlayVideoPath': (overlayIsNetwork && overlayVideoPath != null)
            ? serverRelativePath(overlayVideoPath!)
            : overlayVideoPath,
        'videoPath': videoPath,
        'overlayIsNetwork': overlayIsNetwork,
        'confidence': confidence,
        'avgRom': avgRom,
        'avgTempo': avgTempo,
        'symmetry': symmetry,
        'romPerRep': romPerRep,
        'tempoPerRep': tempoPerRep,
        'angleSignal': angleSignal,
        'signalUnit': signalUnit,
      };

  /// [serverBase] overrides the analysis server a stored overlay path is
  /// resolved against (tests); by default it is the current server.
  factory AnalysisReport.fromJson(Map<String, dynamic> j,
      {String? serverBase}) {
    List<double> dbl(dynamic v) => [
          for (final e in (v as List? ?? []))
            if (e is num && e.toDouble().isFinite) e.toDouble(),
        ];
    double? finite(dynamic v) =>
        (v is num && v.toDouble().isFinite) ? v.toDouble() : null;
    final slug = j['exercise'] as String?;
    final isNetwork = (j['overlayIsNetwork'] as bool?) ?? false;
    final overlay = j['overlayVideoPath'] as String?;
    return AnalysisReport(
      id: (j['id'] as String?) ?? 'r${DateTime.now().microsecondsSinceEpoch}',
      exercise: AnalyzableExercise.values.firstWhere(
        (e) => e.slug == slug,
        orElse: () => AnalyzableExercise.squat,
      ),
      createdAt:
          DateTime.tryParse((j['createdAt'] as String?) ?? '') ?? DateTime.now(),
      status: AnalysisStatus.values.firstWhere(
        (s) => s.name == j['status'],
        orElse: () => AnalysisStatus.complete,
      ),
      overallScore: (j['overallScore'] as num?)?.round() ?? 0,
      metrics: [
        for (final m in (j['metrics'] as List? ?? []))
          MetricScore.fromJson(Map<String, dynamic>.from(m as Map)),
      ],
      issues: [
        for (final i in (j['issues'] as List? ?? []))
          DetectedIssue.fromJson(Map<String, dynamic>.from(i as Map)),
      ],
      recommendations: [
        for (final r in (j['recommendations'] as List? ?? [])) r as String,
      ],
      repCount: (j['repCount'] as num?)?.round(),
      holdSeconds: (j['holdSeconds'] as num?)?.round(),
      // New reports store `/video/<id>`, older ones a full URL with whatever
      // host was used then: both resolve against today's server.
      overlayVideoPath: (isNetwork && overlay != null)
          ? resolveServerUrl(overlay, base: serverBase)
          : overlay,
      videoPath: j['videoPath'] as String?,
      overlayIsNetwork: isNetwork,
      confidence: finite(j['confidence']),
      avgRom: finite(j['avgRom']),
      avgTempo: finite(j['avgTempo']),
      symmetry: finite(j['symmetry']),
      romPerRep: dbl(j['romPerRep']),
      tempoPerRep: dbl(j['tempoPerRep']),
      angleSignal: dbl(j['angleSignal']),
      signalUnit: j['signalUnit'] as String?,
    );
  }

  AnalysisReport copyWith({
    AnalysisStatus? status,
    int? overallScore,
    List<MetricScore>? metrics,
    List<DetectedIssue>? issues,
    List<String>? recommendations,
    int? repCount,
    int? holdSeconds,
    String? overlayVideoPath,
    String? videoPath,
    bool? overlayIsNetwork,
    double? confidence,
    double? avgRom,
    double? avgTempo,
    double? symmetry,
    List<double>? romPerRep,
    List<double>? tempoPerRep,
    List<double>? angleSignal,
    String? signalUnit,
  }) {
    return AnalysisReport(
      id: id,
      exercise: exercise,
      createdAt: createdAt,
      status: status ?? this.status,
      overallScore: overallScore ?? this.overallScore,
      metrics: metrics ?? this.metrics,
      issues: issues ?? this.issues,
      recommendations: recommendations ?? this.recommendations,
      repCount: repCount ?? this.repCount,
      holdSeconds: holdSeconds ?? this.holdSeconds,
      overlayVideoPath: overlayVideoPath ?? this.overlayVideoPath,
      videoPath: videoPath ?? this.videoPath,
      overlayIsNetwork: overlayIsNetwork ?? this.overlayIsNetwork,
      confidence: confidence ?? this.confidence,
      avgRom: avgRom ?? this.avgRom,
      avgTempo: avgTempo ?? this.avgTempo,
      symmetry: symmetry ?? this.symmetry,
      romPerRep: romPerRep ?? this.romPerRep,
      tempoPerRep: tempoPerRep ?? this.tempoPerRep,
      angleSignal: angleSignal ?? this.angleSignal,
      signalUnit: signalUnit ?? this.signalUnit,
    );
  }
}
