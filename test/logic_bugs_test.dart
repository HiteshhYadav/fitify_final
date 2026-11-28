import 'dart:async';

import 'package:fitify/data/exercise_catalog.dart';
import 'package:fitify/data/models/chat_message.dart';
import 'package:fitify/data/models/onboarding_enums.dart';
import 'package:fitify/data/models/training_plan.dart';
import 'package:fitify/data/models/user_profile.dart';
import 'package:fitify/data/models/workout.dart';
import 'package:fitify/data/repositories/assistant_repository.dart';
import 'package:fitify/data/repositories/workout_repository.dart';
import 'package:fitify/data/services/coach_copy.dart';
import 'package:fitify/data/services/local_storage_service.dart';
import 'package:fitify/data/services/plan_engine.dart';
import 'package:fitify/features/app/providers/plan_provider.dart';
import 'package:fitify/features/onboarding/providers/onboarding_provider.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Records what the provider persists, so tests can see the history writes.
class RecordingStorage extends LocalStorageService {
  final completions = <Map<String, dynamic>>[];

  @override
  Future<void> saveWorkoutCompletion({
    required Map<String, dynamic> progress,
    required String workoutId,
    required Map<String, dynamic> session,
  }) async {
    completions.add({'workoutId': workoutId, ...session});
  }
}

/// A profile read the test releases by hand, to model a slow network.
class SlowStorage extends LocalStorageService {
  final reads = <Completer<UserProfile?>>[];

  @override
  Future<UserProfile?> loadProfile() {
    final c = Completer<UserProfile?>();
    reads.add(c);
    return c.future;
  }

  @override
  Future<void> clearUserCache() async {}
}

// Five sessions a week: Mon, Tue, Wed, Fri, Sat.
const fiveDay = UserProfile(
  name: 'Test',
  heightCm: 180,
  currentWeightKg: 80,
  targetWeightKg: 72,
  goals: [FitnessGoal.buildMuscle],
  intensity: WorkoutIntensity.challenging,
  lastWorkout: WorkoutRecency.thisWeek,
  onboardingComplete: true,
);

/// A Monday, so Day 1 is a known weekday.
final monday = DateTime(2026, 11, 23, 9);

class Clock {
  DateTime now = monday;
  void advanceDays(int n) =>
      now = DateTime(now.year, now.month, now.day + n, now.hour);
}

Future<PlanProvider> ready(LocalStorageService storage, Clock clock,
    {UserProfile p = fiveDay}) async {
  final plan = PlanProvider(storage, now: () => clock.now);
  plan.updateProfile(p);
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return plan;
}

Iterable<ProgramDay> allDays(PlanProvider plan) =>
    plan.program.expand((s) => s.days);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('profile', () {
    test('body numbers survive a JSON round-trip, even as doubles', () {
      final p = UserProfile.fromJson({
        'heightCm': 175.0,
        'currentWeightKg': 70.0,
        'targetWeightKg': 65,
      });
      expect(p.heightCm, 175);
      expect(p.currentWeightKg, 70);
      expect(p.targetWeightKg, 65);
    });
  });

  group('account switch', () {
    test('a slow profile read for the previous account is dropped', () async {
      final storage = SlowStorage();
      final onb = OnboardingProvider(storage);
      storage.reads.first.complete(null); // the constructor's own read
      await Future<void>.delayed(Duration.zero);

      final a = onb.loadForCurrentUser(); // account A, slow
      final b = onb.loadForCurrentUser(); // account B signs in meanwhile
      storage.reads[2].complete(const UserProfile(name: 'B'));
      await b;
      storage.reads[1].complete(const UserProfile(name: 'A')); // A answers late
      await a;

      expect(onb.profile.name, 'B');
    });
  });

  group('plan provider', () {
    test('rolling past midnight refreshes the timeline without a restart',
        () async {
      final clock = Clock();
      final plan = await ready(RecordingStorage(), clock);
      expect(allDays(plan).firstWhere((d) => d.day == 1).status,
          DayStatus.active);

      clock.advanceDays(1); // app left open overnight, no provider event
      final day1 = allDays(plan).firstWhere((d) => d.day == 1);
      final day2 = allDays(plan).firstWhere((d) => d.day == 2);
      expect(day1.status, DayStatus.done, reason: 'Monday is behind us');
      expect(day2.status, DayStatus.active, reason: 'Tuesday is today');
      expect(plan.plan!.weekIndex, 0);

      clock.advanceDays(6); // into program week 2
      expect(plan.plan!.weekIndex, 1, reason: 'the weekly plan moves on');
    });

    test('a clock set before the start date never gives a negative week', () {
      final clock = Clock();
      final plan = PlanProvider(RecordingStorage(), now: () => clock.now);
      clock.advanceDays(-20);
      expect(plan.weekIndex, 0);
      expect(plan.currentDay, 1);
    });

    test('doing a finished session again does not skip the next day',
        () async {
      final clock = Clock();
      final plan = await ready(RecordingStorage(), clock);
      final first = plan.activeDaySession!;
      await plan.markCompleteById(first.id);
      expect(plan.activeDayNumber, 2);

      await plan.markCompleteById(first.id); // repeat Monday's workout
      expect(plan.activeDayNumber, 2,
          reason: 'a repeat is not progress: Tuesday must stay open');
      expect(allDays(plan).firstWhere((d) => d.day == 2).status,
          DayStatus.active);
    });

    test('a second library workout the same day still reaches history',
        () async {
      final storage = RecordingStorage();
      final plan = await ready(storage, Clock());
      await plan.markCompleteById(plan.activeDaySession!.id);
      expect(storage.completions, hasLength(1));

      final library = InMemoryWorkoutRepository().all().first;
      await plan.markCompleteById(library.id, performed: library);
      expect(storage.completions, hasLength(2),
          reason: 'the library workout was done, so it is logged');
      expect(plan.workoutHistory.first['workoutId'], library.id);

      // The very same workout again the same day is the same history doc.
      await plan.markCompleteById(library.id, performed: library);
      expect(storage.completions, hasLength(2));
      expect(plan.workoutHistory, hasLength(2));
    });
  });

  group('plan engine', () {
    const engine = PlanEngine();
    const sessionsFor = {
      WorkoutIntensity.easyStart: 3,
      WorkoutIntensity.breakSweat: 4,
      WorkoutIntensity.challenging: 5,
      WorkoutIntensity.pushLimits: 6,
    };

    test('every choice yields real, duplicate-free sessions and the picked '
        'number of training days', () {
      for (final intensity in WorkoutIntensity.values) {
        for (final recency in WorkoutRecency.values) {
          for (final goals in [
            <FitnessGoal>[],
            [FitnessGoal.buildMuscle],
            [FitnessGoal.loseWeight, FitnessGoal.improveFitness],
          ]) {
            final p = UserProfile(
              intensity: intensity,
              lastWorkout: recency,
              goals: goals,
              activities: Activity.values,
              onboardingComplete: true,
            );
            for (var week = 0; week < 4; week++) {
              final plan = engine.generate(p, week: week);
              var want = sessionsFor[intensity]!;
              if (recency == WorkoutRecency.never ||
                  recency == WorkoutRecency.moreThanSixMonths) {
                want = want.clamp(3, 4);
              } else if (recency == WorkoutRecency.threeToSixMonths) {
                want = want.clamp(3, 5);
              }
              final why = '$intensity $recency week $week';
              expect(plan.sessionsPerWeek, want, reason: why);
              expect(plan.sessions.map((s) => s.weekday).toSet(),
                  hasLength(want),
                  reason: '$why: one session per weekday');
              for (final s in plan.sessions) {
                final names = s.exercises.map((e) => e.name).toList();
                expect(names, isNotEmpty, reason: why);
                expect(names.toSet(), hasLength(names.length),
                    reason: '$why: repeated exercise in ${s.id}');
                for (final e in s.exercises) {
                  expect(e.isTimed != (e.reps != null), isTrue,
                      reason: '${e.name} needs reps or a duration, not both');
                }
              }
            }
            final rest = engine.recoverySession(p, week: 0, weekday: 2);
            expect(rest.exercises, isNotEmpty);
            expect(rest.exercises.map((e) => e.name).toSet(),
                hasLength(rest.exercises.length));
          }
        }
      }
    });

    test('the catalogue has unique names and a reps-or-duration on every move',
        () {
      final names = ExerciseCatalog.all.map((e) => e.name).toList();
      expect(names.toSet(), hasLength(names.length));
      for (final e in ExerciseCatalog.all) {
        expect(e.isTimed != (e.reps != null), isTrue, reason: e.name);
        expect(e.description, isNotEmpty, reason: e.name);
      }
    });

    test('a session carries its rest time into the workout it opens', () {
      final plan = engine.generate(fiveDay, week: 0);
      final s = plan.sessions.first;
      expect(s.asWorkout().restSeconds, s.restSeconds);
      expect(s.asWorkout().minutes, s.estMinutes);
    });
  });

  group('library workouts', () {
    test('shown minutes and calories come from the exercises', () {
      for (final w in InMemoryWorkoutRepository().all()) {
        expect(w.minutes,
            Workout.estimateMinutes(w.exercises, Workout.defaultRestSeconds),
            reason: w.title);
        final perMin = w.calories / w.minutes;
        expect(perMin, inInclusiveRange(2.5, 16),
            reason: '${w.title}: a believable burn rate');
      }
    });
  });

  group('coach', () {
    test('on a rest day the brief says so instead of naming a workout today',
        () {
      final plan = const PlanEngine().generate(fiveDay, week: 0);
      final thursday = DateTime(2026, 11, 26, 9); // not in Mon/Tue/Wed/Fri/Sat
      final brief = CoachCopy.assistantBrief(fiveDay, plan, now: thursday);
      expect(brief, contains('rest day'));
      expect(brief, isNot(contains("Today's session")));

      final friday = DateTime(2026, 11, 27, 9);
      expect(CoachCopy.assistantBrief(fiveDay, plan, now: friday),
          contains("Today's session"));
    });

    test('the brief carries every onboarding answer that shapes the plan', () {
      final p = fiveDay.copyWith(
        gender: Gender.female,
        currentBodyShape: BodyShape.skinny,
        desiredBodyShape: DesiredShape.athletic,
        activities: [Activity.yoga],
      );
      final brief = CoachCopy.assistantBrief(p, null);
      for (final part in [
        'Build Muscle',
        '180 cm',
        '80 kg',
        '72 kg',
        'Skinny',
        'Athletic',
        'This Week',
        'Challenging',
        'Yoga',
      ]) {
        expect(brief, contains(part));
      }
    });

    test('the offline coach does not greet when "hi" is inside another word',
        () async {
      final repo = MockAssistantRepository();
      final reply = await repo.reply(
          'How do I improve my hip mobility', <ChatMessage>[]);
      expect(reply, isNot(contains("I'm your Fitify coach")));
      final hello = await repo.reply('hi', <ChatMessage>[]);
      expect(hello, contains("I'm your Fitify coach"));
    });
  });
}
