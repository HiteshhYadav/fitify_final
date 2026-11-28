import '../models/onboarding_enums.dart';
import '../models/user_profile.dart';
import '../models/workout.dart';

/// Ranks the SHARED workout library for a user from their onboarding profile.
///
/// Personalization signals: goals, experience (recency), intensity, and
/// preferred activities. Gender is deliberately NOT used to filter or steer
/// recommendations - every user can receive the full exercise catalog. Using
/// gender to push "men → strength / women → cardio" would be a stereotype, so
/// it is left out; the same catalog is scored the same way for everyone.
List<Workout> recommendedWorkouts(
  List<Workout> all,
  UserProfile p, {
  int count = 3,
}) {
  if (all.isEmpty) return const [];
  final target = _targetLevel(p);
  final goalW = _goalWeights(p.goals);
  final actW = _activityWeights(p.activities);

  double score(Workout w) {
    var s = (goalW[w.category] ?? 0) + (actW[w.category] ?? 0);

    // Reward workouts whose moves match the user's preferred activities.
    if (p.activities.isNotEmpty && w.exercises.isNotEmpty) {
      final match = w.exercises
          .where((e) => _modalityMatchesAny(e.modality, p.activities))
          .length;
      s += 2.0 * (match / w.exercises.length);
    }

    // Match difficulty to the user's level; gently down-rank a big mismatch.
    final diff = (w.difficulty.index - target.index).abs();
    s += diff == 0 ? 2.0 : (diff == 1 ? 0.75 : -1.5);
    if (target == Difficulty.beginner && w.difficulty == Difficulty.advanced) {
      s -= 1.0;
    }

    // Tiny deterministic tiebreak so equal-scored picks are stable, not random.
    s += (w.id.hashCode % 100) / 1000.0;
    return s;
  }

  final ranked = [...all]..sort((a, b) => score(b).compareTo(score(a)));
  return ranked.take(count.clamp(1, all.length)).toList();
}

Difficulty _targetLevel(UserProfile p) {
  var level = switch (p.lastWorkout) {
    WorkoutRecency.never ||
    WorkoutRecency.moreThanSixMonths =>
      Difficulty.beginner,
    WorkoutRecency.threeToSixMonths ||
    WorkoutRecency.withinMonth ||
    WorkoutRecency.thisWeek =>
      Difficulty.intermediate,
    null => Difficulty.beginner,
  };
  switch (p.intensity) {
    case WorkoutIntensity.easyStart:
      level = Difficulty.beginner;
    case WorkoutIntensity.challenging:
      level = _bump(level);
    case WorkoutIntensity.pushLimits:
      level = Difficulty.advanced;
    case WorkoutIntensity.breakSweat:
    case null:
      break;
  }
  return level;
}

Difficulty _bump(Difficulty d) => switch (d) {
      Difficulty.beginner => Difficulty.intermediate,
      Difficulty.intermediate => Difficulty.advanced,
      Difficulty.advanced => Difficulty.advanced,
    };

Map<WorkoutCategory, double> _goalWeights(List<FitnessGoal> goals) {
  final w = <WorkoutCategory, double>{};
  void add(WorkoutCategory c, double v) => w[c] = (w[c] ?? 0) + v;
  for (final g in goals) {
    switch (g) {
      case FitnessGoal.loseWeight:
        add(WorkoutCategory.weightLoss, 3);
        add(WorkoutCategory.cardio, 2);
        add(WorkoutCategory.fullBody, 1);
      case FitnessGoal.buildMuscle:
        add(WorkoutCategory.muscleGain, 3);
        add(WorkoutCategory.strength, 2);
      case FitnessGoal.improveFitness:
        add(WorkoutCategory.fullBody, 3);
        add(WorkoutCategory.cardio, 1);
        add(WorkoutCategory.strength, 1);
      case FitnessGoal.stayHealthy:
        add(WorkoutCategory.mobility, 2);
        add(WorkoutCategory.stretching, 2);
        add(WorkoutCategory.fullBody, 1);
      case FitnessGoal.increaseVitality:
        add(WorkoutCategory.cardio, 2);
        add(WorkoutCategory.fullBody, 1);
        add(WorkoutCategory.mobility, 1);
      case FitnessGoal.lookAttractive:
        add(WorkoutCategory.muscleGain, 2);
        add(WorkoutCategory.weightLoss, 2);
        add(WorkoutCategory.fullBody, 1);
      case FitnessGoal.gainConfidence:
        add(WorkoutCategory.strength, 2);
        add(WorkoutCategory.fullBody, 1);
        add(WorkoutCategory.muscleGain, 1);
    }
  }
  return w;
}

Map<WorkoutCategory, double> _activityWeights(List<Activity> activities) {
  final w = <WorkoutCategory, double>{};
  void add(WorkoutCategory c, double v) => w[c] = (w[c] ?? 0) + v;
  for (final a in activities) {
    switch (a) {
      case Activity.running:
        add(WorkoutCategory.cardio, 2);
      case Activity.hiit:
        add(WorkoutCategory.cardio, 2);
        add(WorkoutCategory.weightLoss, 1);
      case Activity.yoga:
        add(WorkoutCategory.mobility, 2);
        add(WorkoutCategory.stretching, 1);
      case Activity.stretching:
        add(WorkoutCategory.stretching, 2);
        add(WorkoutCategory.mobility, 1);
      case Activity.mobility:
        add(WorkoutCategory.mobility, 2);
      case Activity.calisthenics:
        add(WorkoutCategory.strength, 1);
        add(WorkoutCategory.muscleGain, 1);
        add(WorkoutCategory.fullBody, 1);
      case Activity.homeFitness:
        add(WorkoutCategory.fullBody, 1);
    }
  }
  return w;
}

bool _modalityMatchesAny(ExerciseModality m, List<Activity> prefs) {
  for (final a in prefs) {
    final ok = switch (a) {
      Activity.running =>
        m == ExerciseModality.cardio || m == ExerciseModality.hiit,
      Activity.hiit =>
        m == ExerciseModality.hiit || m == ExerciseModality.cardio,
      Activity.yoga => m == ExerciseModality.yoga,
      Activity.stretching => m == ExerciseModality.stretching,
      Activity.mobility => m == ExerciseModality.mobility,
      Activity.calisthenics => m == ExerciseModality.calisthenics,
      Activity.homeFitness => false,
    };
    if (ok) return true;
  }
  return false;
}
