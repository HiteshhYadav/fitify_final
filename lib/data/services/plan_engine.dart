import '../exercise_catalog.dart';
import '../models/onboarding_enums.dart';
import '../models/training_plan.dart';
import '../models/user_profile.dart';
import '../models/workout.dart';

/// Deterministic, offline personalised plan engine.
/// Inputs: profile + week index. Same inputs always yield the same plan.
///
/// Adaptive progression by week index:
///   Weeks 0-1: beginner difficulty, 3-exercise main block.
///   Weeks 2-3: intermediate difficulty, 4-exercise main block, dumbbell
///              moves unlocked for home-fitness users.
///   Week 4+:   advanced for Challenging / Push My Limits, main block keeps
///              growing (+1 every two weeks, capped at 7).
/// Detrained users (never / 6+ months) stay beginner throughout. Volume rises
/// 8% per week. The app's 28-day program
/// (PlanProvider) only uses weeks 0-3; later weeks stay supported here.
class PlanEngine {
  const PlanEngine();

  TrainingPlan generate(UserProfile p, {int week = 0}) {
    final days = _sessionsPerWeek(p);
    final split = _split(days);
    final diff = _difficulty(p, week);
    final weekdays = _scheduleDays(days);

    final sessions = <PlannedSession>[];
    for (var i = 0; i < split.length; i++) {
      sessions.add(
        _buildSession(
          p: p,
          week: week,
          index: i,
          focus: split[i],
          weekday: weekdays[i],
          difficulty: diff,
        ),
      );
    }

    return TrainingPlan(
      weekIndex: week,
      splitName: _splitName(days),
      sessions: sessions,
    );
  }

  // ── Frequency ────────────────────────────────────────────────────────────

  int _sessionsPerWeek(UserProfile p) =>
      sessionsPerWeekFor(p.intensity, p.lastWorkout);

  /// Sessions per week for an intensity, capped by how recently the user
  /// trained. The intensity pickers show this number so the label always
  /// matches the plan the user gets.
  static int sessionsPerWeekFor(
    WorkoutIntensity? intensity,
    WorkoutRecency? recency,
  ) {
    var base = switch (intensity) {
      WorkoutIntensity.easyStart => 3,
      WorkoutIntensity.breakSweat => 4,
      WorkoutIntensity.challenging => 5,
      WorkoutIntensity.pushLimits => 6,
      null => 3,
    };
    switch (recency) {
      case WorkoutRecency.never:
      case WorkoutRecency.moreThanSixMonths:
        base = base.clamp(3, 4);
      case WorkoutRecency.threeToSixMonths:
        base = base.clamp(3, 5);
      default:
        break;
    }
    return base.clamp(3, 6);
  }

  /// One line for an intensity option, for example "3 workouts a week. Gentle
  /// pace to ease in", or the capped count for someone getting back into it.
  static String scheduleLine(
    WorkoutIntensity intensity,
    WorkoutRecency? recency,
  ) {
    final n = sessionsPerWeekFor(intensity, recency);
    final uncapped = sessionsPerWeekFor(intensity, null);
    if (n < uncapped) return '$n workouts a week while you get back into it';
    return '$n workouts a week. ${intensity.subtitle}';
  }

  // ── Split ─────────────────────────────────────────────────────────────────

  List<String> _split(int days) => switch (days) {
    3 => const ['Full Body', 'Full Body', 'Full Body'],
    4 => const ['Upper Body', 'Lower Body', 'Upper Body', 'Lower Body'],
    5 => const ['Push', 'Pull', 'Legs', 'Full Body', 'Core & Cardio'],
    _ => const ['Push', 'Pull', 'Legs', 'Push', 'Pull', 'Legs'],
  };

  String _splitName(int days) => switch (days) {
    3 => 'Full Body',
    4 => 'Upper / Lower',
    5 => 'Push · Pull · Legs +',
    _ => 'Push · Pull · Legs',
  };

  List<int> _scheduleDays(int days) => switch (days) {
    3 => const [1, 3, 5],
    4 => const [1, 2, 4, 5],
    5 => const [1, 2, 3, 5, 6],
    _ => const [1, 2, 3, 4, 5, 6],
  };

  // ── Difficulty: adapts to both profile AND week (stage) ──────────────────

  Difficulty _difficulty(UserProfile p, int week) {
    final detrained =
        p.lastWorkout == WorkoutRecency.never ||
        p.lastWorkout == WorkoutRecency.moreThanSixMonths;

    // Week-based stage progression
    if (detrained || week < 2) return Difficulty.beginner;
    if (week < 4) return Difficulty.intermediate;
    if (p.intensity == WorkoutIntensity.pushLimits ||
        p.intensity == WorkoutIntensity.challenging) {
      return Difficulty.advanced;
    }
    return Difficulty.intermediate;
  }

  // ── Session builder ───────────────────────────────────────────────────────

  PlannedSession _buildSession({
    required UserProfile p,
    required int week,
    required int index,
    required String focus,
    required int weekday,
    required Difficulty difficulty,
  }) {
    final wantsFatLoss =
        p.goals.contains(FitnessGoal.loseWeight) ||
        p.goals.contains(FitnessGoal.improveFitness);
    final wantsMuscle =
        p.goals.contains(FitnessGoal.buildMuscle) ||
        p.desiredBodyShape == DesiredShape.muscular ||
        p.desiredBodyShape == DesiredShape.athletic;
    final wantsDumbbell =
        p.activities.contains(Activity.homeFitness) && week >= 2;

    final likes = p.activities.map(_activityToModality).toSet();
    final regions = _regionsFor(focus);

    // Adaptive main-block size: grows with the week (stage).
    // Weeks 0-1: 3 exercises, +1 every two weeks, up to 7 from week 8.
    final stageBonus = (week ~/ 2).clamp(0, 4);
    final baseMain = 3 + stageBonus;
    final mainCount = wantsMuscle ? baseMain + 1 : baseMain;

    // HIIT finisher count also grows with the stage (fat-loss focused).
    final finisherCount = wantsFatLoss ? 1 + (week ~/ 3) : 0;

    final picks = <Exercise>[];

    // 1. Warm-up
    picks.add(_pickWarmup(likes, week + index));

    // 2. Main block
    picks.addAll(
      _pickMain(
        regions: regions,
        count: mainCount,
        likes: likes,
        preferCardio: wantsFatLoss,
        rotate: week + index,
        includeDumbbell: wantsDumbbell,
      ),
    );

    // 3. HIIT finishers
    for (var f = 0; f < finisherCount; f++) {
      picks.add(_pickFinisher(likes, week + index + f));
    }

    // 4. Cool-down
    picks.add(_pickCooldown(likes, regions, week + index));

    // De-dupe, tune volume
    final seen = <String>{};
    final unique = <Exercise>[];
    for (final e in picks) {
      if (seen.add(e.name)) unique.add(e);
    }
    final tuned = unique
        .map((e) => _tune(e, wantsMuscle: wantsMuscle, week: week))
        .toList();

    return PlannedSession(
      id: 'w${week}_s$index',
      title: '$focus Session',
      focus: focus,
      exercises: tuned,
      restSeconds: wantsFatLoss ? 20 : (wantsMuscle ? 60 : 40),
      difficulty: difficulty,
      weekday: weekday,
    );
  }

  // ── Exercise selectors ────────────────────────────────────────────────────

  List<MuscleGroup> _regionsFor(String focus) => switch (focus) {
    'Push' => const [
      MuscleGroup.chest,
      MuscleGroup.shoulders,
      MuscleGroup.arms,
    ],
    'Pull' => const [MuscleGroup.back, MuscleGroup.core],
    'Legs' => const [MuscleGroup.legs, MuscleGroup.glutes],
    'Upper Body' => const [
      MuscleGroup.chest,
      MuscleGroup.back,
      MuscleGroup.shoulders,
      MuscleGroup.arms,
    ],
    'Lower Body' => const [
      MuscleGroup.legs,
      MuscleGroup.glutes,
      MuscleGroup.core,
    ],
    'Core & Cardio' => const [MuscleGroup.core, MuscleGroup.cardio],
    _ => const [
      MuscleGroup.legs,
      MuscleGroup.chest,
      MuscleGroup.back,
      MuscleGroup.core,
    ],
  };

  ExerciseModality _activityToModality(Activity a) => switch (a) {
    Activity.homeFitness => ExerciseModality.dumbbell,
    Activity.calisthenics => ExerciseModality.calisthenics,
    Activity.stretching => ExerciseModality.stretching,
    Activity.running => ExerciseModality.cardio,
    Activity.yoga => ExerciseModality.yoga,
    Activity.hiit => ExerciseModality.hiit,
    Activity.mobility => ExerciseModality.mobility,
  };

  /// Rotates through the warm-ups the user likes most (by week + session),
  /// so the same move doesn't open every session. Catalog order breaks ties,
  /// which keeps it deterministic.
  Exercise _pickWarmup(Set<ExerciseModality> likes, int rotate) {
    final pool = ExerciseCatalog.byMuscle(MuscleGroup.cardio).toList();
    if (pool.isEmpty) return ExerciseCatalog.byName('Jumping Jacks');
    final top = _topAffinity(pool, likes);
    return top[rotate % top.length];
  }

  List<Exercise> _pickMain({
    required List<MuscleGroup> regions,
    required int count,
    required Set<ExerciseModality> likes,
    required bool preferCardio,
    required int rotate,
    required bool includeDumbbell,
  }) {
    final result = <Exercise>[];
    var r = 0;
    var guard = 0;
    while (result.length < count && guard < count * 6) {
      final region = regions[r % regions.length];
      final pool = ExerciseCatalog.byMuscle(region)
          .where((e) => e.modality != ExerciseModality.stretching)
          .where(
            (e) => includeDumbbell || e.modality != ExerciseModality.dumbbell,
          )
          .toList();
      if (pool.isNotEmpty) {
        pool.sort((a, b) => _affinity(b, likes).compareTo(_affinity(a, likes)));
        final pick = pool[(rotate + r) % pool.length];
        if (!result.any((e) => e.name == pick.name)) result.add(pick);
      }
      r++;
      guard++;
    }
    return result;
  }

  Exercise _pickFinisher(Set<ExerciseModality> likes, int rotate) {
    final pool = ExerciseCatalog.byModality(ExerciseModality.hiit).toList();
    if (pool.isEmpty) return ExerciseCatalog.byName('Mountain Climbers');
    return pool[rotate % pool.length];
  }

  /// A stretch for the muscles this session worked when the catalog has one,
  /// otherwise any stretch (or yoga move, for yoga fans). Rotated per week.
  Exercise _pickCooldown(
    Set<ExerciseModality> likes,
    List<MuscleGroup> regions,
    int rotate,
  ) {
    final wantsYoga = likes.contains(ExerciseModality.yoga);
    final pool = ExerciseCatalog.all
        .where(
          (e) =>
              e.modality == ExerciseModality.stretching ||
              (wantsYoga && e.modality == ExerciseModality.yoga),
        )
        .toList();
    if (pool.isEmpty) return ExerciseCatalog.byName('Cool-down Breathing');
    final matching = pool.where((e) => regions.contains(e.muscle)).toList();
    final choices = matching.isNotEmpty ? matching : pool;
    return choices[rotate % choices.length];
  }

  /// Light recovery for a rest day: one mobility move and two stretches (a
  /// yoga hold instead of the second stretch for yoga fans). Optional, short
  /// and deterministic; never part of the weekly split. [week] and [weekday]
  /// make its id unique across the 28-day program.
  PlannedSession recoverySession(
    UserProfile p, {
    required int week,
    required int weekday,
  }) {
    final likes = p.activities.map(_activityToModality).toSet();
    final mobility = ExerciseCatalog.byModality(
      ExerciseModality.mobility,
    ).where((e) => e.isTimed).toList();
    final stretches = ExerciseCatalog.byModality(
      ExerciseModality.stretching,
    ).where((e) => e.name != 'Cool-down Breathing').toList();
    final yoga = ExerciseCatalog.byModality(ExerciseModality.yoga).toList();
    final r = week * 7 + weekday;

    final picks = <Exercise>[
      if (mobility.isNotEmpty) mobility[r % mobility.length],
      if (stretches.isNotEmpty) stretches[r % stretches.length],
      if (likes.contains(ExerciseModality.yoga) && yoga.isNotEmpty)
        yoga[r % yoga.length]
      else if (stretches.length > 1)
        stretches[(r + 3) % stretches.length],
    ];
    final seen = <String>{};
    final moves = [
      for (final e in picks)
        if (seen.add(e.name)) e,
    ];
    if (moves.isEmpty) moves.add(ExerciseCatalog.byName('Cool-down Breathing'));

    return PlannedSession(
      id: 'w${week}_r$weekday',
      title: 'Recovery Session',
      focus: PlannedSession.recoveryFocus,
      exercises: moves,
      restSeconds: 15,
      difficulty: Difficulty.beginner,
      weekday: weekday,
    );
  }

  /// The [pool] entries the user likes most, in catalog order.
  List<Exercise> _topAffinity(
    List<Exercise> pool,
    Set<ExerciseModality> likes,
  ) {
    var best = 0;
    for (final e in pool) {
      final a = _affinity(e, likes);
      if (a > best) best = a;
    }
    return [
      for (final e in pool)
        if (_affinity(e, likes) == best) e,
    ];
  }

  int _affinity(Exercise e, Set<ExerciseModality> likes) =>
      likes.contains(e.modality) ? 1 : 0;

  /// Scale reps/duration per goal and week (+8% per week, clamped).
  Exercise _tune(Exercise e, {required bool wantsMuscle, required int week}) {
    final progression = 1 + week * 0.08; // +8% per week (gentler than before)
    if (e.isTimed) {
      final scaled = (e.durationSec! * progression).round();
      return e.copyWith(durationSec: scaled.clamp(15, 120));
    }
    final base = e.reps ?? 12;
    // Hypertrophy: stay 8-12; endurance/fat-loss: push reps higher.
    final goalAdj = wantsMuscle ? 0.9 : 1.1;
    final scaled = (base * goalAdj * progression).round();
    return e.copyWith(reps: scaled.clamp(6, 35));
  }
}
