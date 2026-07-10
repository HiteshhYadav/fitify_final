import 'package:flutter/material.dart';

/// Post-workout video analysis domain models. The flagship feature: users
/// upload a recorded video of an exercise, a (future) ML service evaluates it,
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

/// A single scored dimension (0–100) shown in the report + radar chart.
class MetricScore {
  final String label;
  final int score; // 0..100
  const MetricScore(this.label, this.score);
}

class DetectedIssue {
  final String title;
  final String severity; // 'minor' | 'moderate' | 'major'
  const DetectedIssue(this.title, this.severity);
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

  /// 0..1 confidence from the pose classifier (null when the exercise wasn't
  /// ML-detected, e.g. the offline mock fallback).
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
