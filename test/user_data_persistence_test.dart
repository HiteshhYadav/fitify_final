import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fitify/data/models/analysis.dart';
import 'package:fitify/data/models/chat_message.dart';
import 'package:fitify/data/models/onboarding_enums.dart';
import 'package:fitify/data/models/user_profile.dart';
import 'package:fitify/data/services/analysis_server_config.dart';
import 'package:fitify/data/services/local_storage_service.dart';
import 'package:fitify/features/app/providers/plan_provider.dart';

/// Captures what the storage layer is asked to write (stands in for Firestore,
/// which needs a live Firebase app and can't run in the plain test VM).
class _CapturingStorage extends LocalStorageService {
  Map<String, dynamic>? progress;
  Map<String, dynamic>? session;
  String? workoutId;
  int completionWrites = 0;

  @override
  Future<void> saveWorkoutCompletion({
    required Map<String, dynamic> progress,
    required String workoutId,
    required Map<String, dynamic> session,
  }) async {
    this.progress = progress;
    this.session = session;
    this.workoutId = workoutId;
    completionWrites++;
    await super.saveWorkoutCompletion(
        progress: progress, workoutId: workoutId, session: session);
  }
}

const profile = UserProfile(
  name: 'Test', heightCm: 180, currentWeightKg: 80, targetWeightKg: 72,
  goals: [FitnessGoal.buildMuscle], intensity: WorkoutIntensity.challenging,
  lastWorkout: WorkoutRecency.thisWeek, onboardingComplete: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('AnalysisReport survives a JSON round-trip (metrics + video ref)', () {
    final original = AnalysisReport(
      id: 'r1',
      exercise: AnalyzableExercise.pushUp,
      createdAt: DateTime(2026, 8, 19, 10, 30),
      status: AnalysisStatus.complete,
      overallScore: 83,
      metrics: const [MetricScore('Posture', 88), MetricScore('Stability', 74)],
      issues: const [DetectedIssue('Hips sagging', 'moderate')],
      recommendations: const ['Brace your core'],
      repCount: 12,
      overlayVideoPath: 'http://127.0.0.1:8000/video/job42',
      videoPath: '/tmp/clip.mp4',
      overlayIsNetwork: true,
      confidence: 0.94,
      avgRom: 0.71,
      avgTempo: 2.4,
      symmetry: 5.5,
      romPerRep: const [70, 82, 61],
      tempoPerRep: const [2.1, 2.5],
      angleSignal: const [90, 120, 150],
      signalUnit: 'elbow angle',
    );

    final json = original.toJson();
    // Stored without the host, so it plays on any device / server address.
    expect(json['overlayVideoPath'], '/video/job42');
    final back = AnalysisReport.fromJson(json);

    expect(back.id, 'r1');
    expect(back.exercise, AnalyzableExercise.pushUp);
    expect(back.overallScore, 83);
    expect(back.createdAt, original.createdAt);
    expect(back.metrics.map((m) => '${m.label}:${m.score}'),
        ['Posture:88', 'Stability:74']);
    expect(back.issues.single.title, 'Hips sagging');
    expect(back.recommendations, ['Brace your core']);
    expect(back.repCount, 12);
    // The generated analysis video reference must survive, resolved against
    // the current analysis server.
    expect(back.overlayVideoPath, '$kAnalysisServer/video/job42');
    expect(back.overlayIsNetwork, isTrue);
    expect(back.confidence, closeTo(0.94, 1e-9));
    expect(back.avgRom, closeTo(0.71, 1e-9));
    expect(back.symmetry, closeTo(5.5, 1e-9));
    expect(back.romPerRep, [70, 82, 61]);
    expect(back.angleSignal, [90, 120, 150]);
    expect(back.signalUnit, 'elbow angle');
  });

  test('ChatMessage survives a JSON round-trip', () {
    final m = ChatMessage(
        role: ChatRole.user, text: 'How do I lose fat?', time: DateTime(2026, 8, 19));
    final back = ChatMessage.fromJson(m.toJson());
    expect(back.role, ChatRole.user);
    expect(back.isUser, isTrue);
    expect(back.text, 'How do I lose fat?');
    expect(back.time, DateTime(2026, 8, 19));
  });

  test('completing a workout writes progress AND exercise-level history once',
      () async {
    final storage = _CapturingStorage();
    // A fixed Monday (a training day), so the active day is today.
    final plan = PlanProvider(storage, now: () => DateTime(2026, 11, 23, 9))
      ..updateProfile(profile);
    for (var i = 0; i < 5; i++) { await Future<void>.delayed(Duration.zero); }

    final session = plan.activeDaySession!;
    await plan.markComplete(session);

    expect(storage.completionWrites, 1, reason: 'single atomic write');

    // Progress and history are handed over together.
    final p = storage.progress!;
    expect(p['completedDays'], contains(plan.currentDay));
    expect((p['completedDates'] as List), isNotEmpty);

    final h = storage.session!;
    expect(h['workoutId'], session.id);
    expect(h['title'], session.title);
    expect(h['programDay'], isA<int>());
    expect(h['estMinutes'], isA<int>());
    expect(h['estCalories'], isA<int>());

    // Exercise-level detail: each move carries reps OR a timed duration.
    final ex = (h['exercises'] as List).cast<Map>();
    expect(ex, isNotEmpty);
    expect(ex.length, session.exercises.length);
    expect(ex.first['name'], session.exercises.first.name);
    for (final e in ex) {
      expect(e['reps'] != null || e['durationSec'] != null, isTrue,
          reason: 'every exercise records reps or a hold/duration');
      expect(e['muscle'], isNotNull);
    }

    // In-memory history is available immediately for the UI.
    expect(plan.workoutHistory, hasLength(1));
    expect(plan.workoutHistory.first['workoutId'], session.id);
  });
}
