import 'package:flutter/material.dart';

import '../models/workout.dart';

abstract class WorkoutRepository {
  List<Workout> all();
  List<Workout> byCategory(WorkoutCategory category);
  Workout? byId(String id);
  Workout get featured;
}

class InMemoryWorkoutRepository implements WorkoutRepository {
  final List<Workout> _workouts = _seed();

  @override
  List<Workout> all() => _workouts;

  @override
  List<Workout> byCategory(WorkoutCategory category) =>
      _workouts.where((w) => w.category == category).toList();

  @override
  Workout? byId(String id) {
    for (final w in _workouts) {
      if (w.id == id) return w;
    }
    return null;
  }

  @override
  Workout get featured => _workouts.first;

  static List<Workout> _seed() {
    // Shared exercise pools
    const warmup = Exercise(
      name: 'Jumping Jacks',
      description: 'Full-body cardio warm-up.',
      durationSec: 30,
      icon: Icons.directions_run_rounded,
      muscle: MuscleGroup.cardio,
      modality: ExerciseModality.cardio,
    );
    const highKnees = Exercise(
      name: 'High Knees',
      description: 'Drive knees to hip height at pace.',
      durationSec: 30,
      icon: Icons.directions_run_rounded,
      muscle: MuscleGroup.cardio,
      modality: ExerciseModality.cardio,
    );
    const squats = Exercise(
      name: 'Bodyweight Squats',
      description: 'Sit back into your heels, chest up.',
      reps: 15,
      icon: Icons.airline_seat_legroom_reduced_rounded,
      muscle: MuscleGroup.legs,
    );
    const pushups = Exercise(
      name: 'Push-ups',
      description: 'Lower with control, push explosively.',
      reps: 12,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.chest,
      modality: ExerciseModality.calisthenics,
    );
    const plank = Exercise(
      name: 'Plank Hold',
      description: 'Brace your core, keep a neutral spine.',
      durationSec: 45,
      icon: Icons.airline_seat_flat_rounded,
      muscle: MuscleGroup.core,
      modality: ExerciseModality.calisthenics,
    );
    const lunges = Exercise(
      name: 'Reverse Lunges',
      description: 'Step back, drop the rear knee, push through the front heel.',
      reps: 20,
      icon: Icons.directions_walk_rounded,
      muscle: MuscleGroup.legs,
    );
    const climbers = Exercise(
      name: 'Mountain Climbers',
      description: 'Drive knees to chest at pace.',
      durationSec: 30,
      icon: Icons.terrain_rounded,
      muscle: MuscleGroup.cardio,
      modality: ExerciseModality.hiit,
    );
    const burpees = Exercise(
      name: 'Burpees',
      description: 'Squat, plank, jump: a full-body burner.',
      reps: 10,
      icon: Icons.local_fire_department_rounded,
      muscle: MuscleGroup.cardio,
      modality: ExerciseModality.hiit,
    );
    const bridges = Exercise(
      name: 'Glute Bridges',
      description: 'Drive hips up, squeeze glutes at top.',
      reps: 18,
      icon: Icons.airline_seat_flat_angled_rounded,
      muscle: MuscleGroup.glutes,
    );
    const bicycle = Exercise(
      name: 'Bicycle Crunches',
      description: 'Opposite elbow to knee, slow and controlled.',
      reps: 24,
      icon: Icons.directions_bike_rounded,
      muscle: MuscleGroup.core,
    );
    const jumpSquats = Exercise(
      name: 'Jump Squats',
      description: 'Squat then explode up; land soft.',
      reps: 12,
      icon: Icons.bolt_rounded,
      muscle: MuscleGroup.legs,
      modality: ExerciseModality.hiit,
    );
    const sidePlank = Exercise(
      name: 'Side Plank',
      description: 'Stack hips, brace obliques, hold tall.',
      durationSec: 30,
      icon: Icons.align_horizontal_left_rounded,
      muscle: MuscleGroup.core,
      modality: ExerciseModality.calisthenics,
    );
    const legRaises = Exercise(
      name: 'Leg Raises',
      description: 'Lower the legs slowly, no lower back arch.',
      reps: 14,
      icon: Icons.swap_vert_rounded,
      muscle: MuscleGroup.core,
    );
    const russianTwist = Exercise(
      name: 'Russian Twists',
      description: 'Lean back, rotate side to side.',
      reps: 24,
      icon: Icons.sync_alt_rounded,
      muscle: MuscleGroup.core,
    );
    const dips = Exercise(
      name: 'Triceps Dips',
      description: 'Hands on chair edge, lower elbows, press back.',
      reps: 12,
      icon: Icons.chair_alt_rounded,
      muscle: MuscleGroup.arms,
      modality: ExerciseModality.calisthenics,
    );
    const supermanHold = Exercise(
      name: 'Superman Hold',
      description: 'Lift chest and legs, squeeze lower back.',
      durationSec: 30,
      icon: Icons.flight_rounded,
      muscle: MuscleGroup.back,
    );
    const wallSit = Exercise(
      name: 'Wall Sit',
      description: 'Thighs parallel to floor, hold and breathe.',
      durationSec: 45,
      icon: Icons.event_seat_rounded,
      muscle: MuscleGroup.legs,
    );
    const pikepu = Exercise(
      name: 'Pike Push-ups',
      description: 'Hips high, lower the crown of your head.',
      reps: 10,
      icon: Icons.change_history_rounded,
      muscle: MuscleGroup.shoulders,
      modality: ExerciseModality.calisthenics,
    );
    const catcow = Exercise(
      name: 'Cat-Cow Flow',
      description: 'Alternate arching and rounding with your breath.',
      durationSec: 40,
      icon: Icons.self_improvement_rounded,
      muscle: MuscleGroup.mobility,
      modality: ExerciseModality.mobility,
    );
    const downdog = Exercise(
      name: 'Downward Dog',
      description: 'Press hips up and back, lengthen hamstrings.',
      durationSec: 40,
      icon: Icons.change_history_rounded,
      muscle: MuscleGroup.mobility,
      modality: ExerciseModality.yoga,
    );
    const childPose = Exercise(
      name: 'Child\'s Pose',
      description: 'Sink hips back, relax shoulders, breathe slow.',
      durationSec: 45,
      icon: Icons.spa_rounded,
      muscle: MuscleGroup.mobility,
      modality: ExerciseModality.stretching,
    );
    const cooldown = Exercise(
      name: 'Cool-down Breathing',
      description: 'Slow nasal breaths to lower heart rate. Well done.',
      durationSec: 60,
      icon: Icons.self_improvement_rounded,
      muscle: MuscleGroup.mobility,
      modality: ExerciseModality.stretching,
    );
    const hamStretch = Exercise(
      name: 'Standing Hamstring Stretch',
      description: 'Hinge at the hips, soft knees, lengthen the back.',
      durationSec: 30,
      icon: Icons.straighten_rounded,
      muscle: MuscleGroup.mobility,
      modality: ExerciseModality.stretching,
    );
    const hipFlexor = Exercise(
      name: 'Hip Flexor Stretch',
      description: 'Low lunge, sink the hips forward and hold.',
      durationSec: 40,
      icon: Icons.accessibility_rounded,
      muscle: MuscleGroup.mobility,
      modality: ExerciseModality.stretching,
    );
    const donkeyKicks = Exercise(
      name: 'Donkey Kicks',
      description: 'Kick one heel toward the ceiling, squeeze the glute.',
      reps: 16,
      icon: Icons.pets_rounded,
      muscle: MuscleGroup.glutes,
    );
    const sumoSquats = Exercise(
      name: 'Sumo Squats',
      description: 'Wide stance, toes out, targets inner thighs and glutes.',
      reps: 15,
      icon: Icons.airline_seat_legroom_reduced_rounded,
      muscle: MuscleGroup.glutes,
    );
    const dbCurl = Exercise(
      name: 'Dumbbell Curl',
      description: 'Supinate the wrist as you curl.',
      reps: 12,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.arms,
      modality: ExerciseModality.dumbbell,
    );
    const dbPress = Exercise(
      name: 'Dumbbell Shoulder Press',
      description: 'Press from ear height to overhead.',
      reps: 10,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.shoulders,
      modality: ExerciseModality.dumbbell,
    );
    const dbRow = Exercise(
      name: 'Dumbbell Row',
      description: 'Row to the hip for a pure lat pull.',
      reps: 12,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.back,
      modality: ExerciseModality.dumbbell,
    );
    const dbSquat = Exercise(
      name: 'Goblet Squat',
      description: 'Dumbbell at chest, squat deep.',
      reps: 12,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.legs,
      modality: ExerciseModality.dumbbell,
    );
    const rdl = Exercise(
      name: 'Romanian Deadlift',
      description: 'Hinge, feel the hamstring stretch, drive back up.',
      reps: 12,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.glutes,
      modality: ExerciseModality.dumbbell,
    );
    const lateralRaise = Exercise(
      name: 'Lateral Raise',
      description: 'Raise dumbbells to shoulder height, slight elbow bend.',
      reps: 12,
      icon: Icons.fitness_center_rounded,
      muscle: MuscleGroup.shoulders,
      modality: ExerciseModality.dumbbell,
    );

    // The minutes and kcal below are the original hand-written guesses. They
    // ran about twice the real length of the moves, so the shown duration is
    // worked out from the exercises (the same formula the plan sessions use),
    // and the kcal keep each workout's own burn rate per minute.
    Workout w(
      String id,
      String title,
      WorkoutCategory c,
      Difficulty d,
      int min,
      int kcal,
      List<Exercise> ex,
    ) {
      final real = Workout.estimateMinutes(ex, Workout.defaultRestSeconds);
      return Workout(
          id: id,
          title: title,
          category: c,
          difficulty: d,
          minutes: real,
          calories: (kcal / min * real).round(),
          exercises: ex);
    }

    return [
      // ── QUICK (10-15 min) ─────────────────────────────────────
      w('w_q1', 'Morning Ignite', WorkoutCategory.beginner, Difficulty.beginner,
          12, 90,
          [warmup, squats, pushups, plank, cooldown]),

      w('w_q2', 'Core 10', WorkoutCategory.strength, Difficulty.beginner,
          10, 80,
          [plank, bicycle, legRaises, sidePlank, cooldown]),

      w('w_q3', 'Express HIIT', WorkoutCategory.cardio, Difficulty.intermediate,
          14, 140,
          [highKnees, burpees, climbers, jumpSquats, cooldown]),

      w('w_q4', 'Morning Flow', WorkoutCategory.stretching, Difficulty.beginner,
          12, 60,
          [catcow, downdog, childPose, hamStretch, hipFlexor, cooldown]),

      w('w_q5', 'Upper Body Blast', WorkoutCategory.strength,
          Difficulty.intermediate, 15, 120,
          [warmup, pushups, pikepu, dips, supermanHold, cooldown]),

      // ── STANDARD (20-30 min) ──────────────────────────────────
      w('w_s1', 'Full Body Burn', WorkoutCategory.fullBody,
          Difficulty.intermediate, 22, 200,
          [warmup, squats, pushups, lunges, plank, bicycle, bridges, cooldown]),

      w('w_s2', 'Fat Blast', WorkoutCategory.weightLoss, Difficulty.intermediate,
          20, 220,
          [highKnees, burpees, climbers, jumpSquats, burpees, climbers, cooldown]),

      w('w_s3', 'Lean Muscle', WorkoutCategory.muscleGain, Difficulty.intermediate,
          25, 210,
          [warmup, pushups, squats, lunges, dips, bridges, supermanHold, plank, cooldown]),

      w('w_s4', 'Glute & Leg Sculptor', WorkoutCategory.strength,
          Difficulty.intermediate, 24, 200,
          [warmup, squats, sumoSquats, lunges, bridges, donkeyKicks, wallSit, cooldown]),

      w('w_s5', 'Core Power', WorkoutCategory.strength, Difficulty.intermediate,
          20, 170,
          [warmup, plank, bicycle, legRaises, russianTwist, sidePlank, plank, cooldown]),

      w('w_s6', 'Push Day', WorkoutCategory.muscleGain, Difficulty.intermediate,
          24, 210,
          [warmup, pushups, pikepu, dips, pushups, pikepu, plank, cooldown]),

      w('w_s7', 'Dumbbell Upper', WorkoutCategory.muscleGain,
          Difficulty.intermediate, 28, 230,
          [warmup, dbCurl, dbPress, dbRow, lateralRaise, dips, supermanHold, cooldown]),

      w('w_s8', 'Dumbbell Lower', WorkoutCategory.strength,
          Difficulty.intermediate, 26, 220,
          [warmup, dbSquat, rdl, lunges, donkeyKicks, bridges, wallSit, cooldown]),

      w('w_s9', 'Yoga Flow', WorkoutCategory.mobility, Difficulty.beginner,
          22, 100,
          [catcow, downdog, childPose, hipFlexor, hamStretch, cooldown]),

      w('w_s10', 'Beginner Total Body', WorkoutCategory.beginner,
          Difficulty.beginner, 20, 150,
          [warmup, squats, pushups, bridges, plank, cooldown]),

      // ── LONG (35-50 min) ─────────────────────────────────────
      w('w_l1', 'Total Fitness', WorkoutCategory.fullBody, Difficulty.advanced,
          42, 380,
          [
            warmup, highKnees, squats, pushups, lunges, bridges, climbers,
            plank, bicycle, jumpSquats, dips, supermanHold, russianTwist,
            legRaises, sidePlank, cooldown
          ]),

      w('w_l2', 'HIIT Cardio Inferno', WorkoutCategory.cardio,
          Difficulty.advanced, 38, 420,
          [
            warmup, burpees, climbers, jumpSquats, highKnees, burpees,
            climbers, jumpSquats, highKnees, burpees, cooldown
          ]),

      w('w_l3', 'Muscle Builder', WorkoutCategory.muscleGain,
          Difficulty.advanced, 45, 360,
          [
            warmup, pushups, squats, dips, lunges, pikepu, bridges,
            pushups, wallSit, supermanHold, plank, bicycle, cooldown
          ]),

      w('w_l4', 'Dumbbell Full Body', WorkoutCategory.muscleGain,
          Difficulty.advanced, 48, 390,
          [
            warmup, dbCurl, dbPress, dbRow, dbSquat, rdl, lateralRaise,
            dips, bridges, plank, bicycle, cooldown
          ]),

      w('w_l5', 'Fat Loss Warrior', WorkoutCategory.weightLoss,
          Difficulty.advanced, 40, 450,
          [
            highKnees, burpees, jumpSquats, climbers, sumoSquats, burpees,
            climbers, squats, jumpSquats, bridges, plank, cooldown
          ]),

      w('w_l6', 'Deep Flexibility', WorkoutCategory.stretching,
          Difficulty.beginner, 35, 120,
          [catcow, downdog, childPose, hipFlexor, hamStretch,
           hamStretch, hipFlexor, downdog, cooldown]),

      // ── PRO / HIGH-CALORIE (50-60 min) ───────────────────────
      w('w_p1', 'Peak Performance', WorkoutCategory.fullBody,
          Difficulty.advanced, 58, 520,
          [
            warmup, highKnees, burpees, squats, pushups, climbers, jumpSquats,
            lunges, dips, bicycle, plank, supermanHold, russianTwist,
            legRaises, sidePlank, bridges, burpees, cooldown
          ]),

      w('w_p2', 'Calorie Furnace', WorkoutCategory.weightLoss,
          Difficulty.advanced, 55, 550,
          [
            warmup, burpees, highKnees, jumpSquats, climbers, burpees,
            highKnees, jumpSquats, climbers, sumoSquats, bridges, burpees,
            climbers, plank, cooldown
          ]),

      w('w_p3', 'Dumbbell Power Hour', WorkoutCategory.muscleGain,
          Difficulty.advanced, 52, 460,
          [
            warmup, dbCurl, dbPress, dbRow, dbSquat, rdl, lateralRaise,
            dbCurl, dbPress, dbRow, dips, pikepu, plank, cooldown
          ]),

      w('w_p4', 'Advanced HIIT Athlete', WorkoutCategory.intermediate,
          Difficulty.advanced, 50, 480,
          [
            warmup, burpees, jumpSquats, climbers, highKnees, burpees,
            squats, pushups, plank, bicycle, jumpSquats, burpees, cooldown
          ]),
    ];
  }
}
