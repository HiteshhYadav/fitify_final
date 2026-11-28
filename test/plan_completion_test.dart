import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fitify/data/models/onboarding_enums.dart';
import 'package:fitify/data/models/training_plan.dart';
import 'package:fitify/data/models/user_profile.dart';
import 'package:fitify/data/models/workout.dart';
import 'package:fitify/data/services/local_storage_service.dart';
import 'package:fitify/features/app/providers/plan_provider.dart';

// 5 sessions a week: Mon, Tue, Wed, Fri, Sat (Thu + Sun are rest days).
const profile = UserProfile(
  name: 'Test', heightCm: 180, currentWeightKg: 80, targetWeightKg: 72,
  goals: [FitnessGoal.buildMuscle], intensity: WorkoutIntensity.challenging,
  lastWorkout: WorkoutRecency.thisWeek, onboardingComplete: true,
);

// 3 sessions a week: Mon, Wed, Fri (Tue, Thu, Sat, Sun are rest days).
const threeDay = UserProfile(
  name: 'Easy', heightCm: 170, currentWeightKg: 70, targetWeightKg: 65,
  goals: [FitnessGoal.loseWeight], intensity: WorkoutIntensity.easyStart,
  lastWorkout: WorkoutRecency.thisWeek, onboardingComplete: true,
);

/// A Monday morning, so program weekdays are known: Day 1 = Monday.
final monday = DateTime(2026, 11, 23, 9);

/// Test clock: the provider reads [clock.now] whenever it needs "today".
class Clock {
  DateTime now = monday;
  void advanceDays(int n) =>
      now = DateTime(now.year, now.month, now.day + n, now.hour);
}

Future<PlanProvider> ready({UserProfile p = profile, Clock? clock}) async {
  final c = clock ?? Clock();
  final plan = PlanProvider(LocalStorageService(), now: () => c.now);
  plan.updateProfile(p);
  // allow _restore()/_regenerate() microtasks to settle
  for (var i = 0; i < 5; i++) { await Future<void>.delayed(Duration.zero); }
  return plan;
}

/// Re-read "today" after moving the clock (the app does this on any profile
/// update or restart).
void refresh(PlanProvider plan, UserProfile p) => plan.updateProfile(p);

Iterable<ProgramDay> allDays(PlanProvider plan) =>
    plan.program.expand((s) => s.days);

ProgramDay activeDay(PlanProvider plan) =>
    allDays(plan).firstWhere((d) => d.status == DayStatus.active);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('completing today flips day to done and advances active day', () async {
    final clock = Clock();
    final plan = await ready(clock: clock);
    expect(plan.program, isNotEmpty, reason: 'program should build');

    final before = activeDay(plan).day;
    expect(before, 1, reason: 'Monday is a training day');
    expect(plan.completedOn(clock.now), isFalse);
    expect(plan.currentStreak, 0);

    // Complete today's session through the same path the session screen uses.
    await plan.markCompleteById(activeDay(plan).session.id);

    // Immediately (no restart): that day is done, the next is active.
    final doneDays = allDays(plan)
        .where((d) => d.status == DayStatus.done).map((d) => d.day);
    expect(doneDays, contains(before), reason: 'completed day must show done');
    expect(activeDay(plan).day, before + 1,
        reason: 'next training day (Tuesday) becomes active');
    expect(plan.completedOn(clock.now), isTrue);
    expect(plan.currentStreak, 1);
    expect(plan.completedDaysThisWeek, 1);
  });

  test('second workout on the SAME day still advances the active day', () async {
    // Regression: the active marker used to be a per-calendar-day boolean, so
    // finishing a second session on one date left the day stuck as active.
    final plan = await ready();

    final first = activeDay(plan).day;
    await plan.markCompleteById(activeDay(plan).session.id);
    expect(activeDay(plan).day, first + 1, reason: 'first completion advances');

    // Same calendar date, second workout.
    final second = activeDay(plan).day;
    await plan.markCompleteById(activeDay(plan).session.id);
    expect(activeDay(plan).day, second + 1,
        reason: 'second completion on the same date must ALSO advance');

    final done = allDays(plan)
        .where((d) => d.status == DayStatus.done).map((d) => d.day);
    expect(done, containsAll(<int>[first, second]),
        reason: 'both finished days show in the completed section');
  });

  test('completion persists across a provider reload (app restart)', () async {
    final clock = Clock();
    final plan = await ready(clock: clock);
    final active = activeDay(plan);
    await plan.markCompleteById(active.session.id);

    // Simulate relaunch: brand-new provider reading the same storage.
    final fresh = await ready(clock: clock);
    expect(fresh.completedOn(clock.now), isTrue,
        reason: 'completion must survive restart');
    expect(fresh.currentStreak, 1);
    expect(activeDay(fresh).day, active.day + 1);
  });

  test('a 3-day user gets rest days on non-training weekdays', () async {
    final plan = await ready(p: threeDay);
    expect(plan.sessionsThisWeek, 3);

    for (final d in allDays(plan)) {
      final weekday = plan.dateForDay(d.day).weekday;
      final training = weekday == DateTime.monday ||
          weekday == DateTime.wednesday ||
          weekday == DateTime.friday;
      expect(d.isRest, !training, reason: 'day ${d.day} (weekday $weekday)');
      expect(plan.isRestDay(d.day), d.isRest);
      if (training) {
        expect(d.session.weekday, weekday,
            reason: 'a training day runs the session planned for its weekday');
        expect(d.session.isRecovery, isFalse);
      } else {
        // Rest days still carry a light, optional recovery session.
        expect(d.session.isRecovery, isTrue);
        expect(d.session.exercises.length, inInclusiveRange(2, 3));
        for (final e in d.session.exercises) {
          expect(
              e.modality == ExerciseModality.stretching ||
                  e.modality == ExerciseModality.mobility,
              isTrue,
              reason: '${e.name} should be a stretch or mobility move');
        }
      }
    }

    // Weekly numbers line up with the timeline: each 7-day stage holds
    // exactly sessionsThisWeek training days, and its counter excludes rest.
    for (final st in plan.program) {
      expect(st.total, plan.sessionsThisWeek);
      expect(st.restCount, 4);
    }
  });

  test('the active day skips rest days', () async {
    final clock = Clock();
    final plan = await ready(p: threeDay, clock: clock);
    expect(activeDay(plan).day, 1);

    // Finish Monday: Tuesday (day 2) is a rest day, so Wednesday is next.
    await plan.markCompleteById(activeDay(plan).session.id);
    expect(activeDay(plan).day, 3);
    expect(plan.activeDayNumber, 3);
    expect(plan.activeDaySession!.isRecovery, isFalse);

    // On the rest day itself the active day is still the next training day.
    clock.advanceDays(1);
    refresh(plan, threeDay);
    expect(plan.isRestToday, isTrue);
    expect(activeDay(plan).day, 3);
    expect(allDays(plan).where((d) => d.status == DayStatus.active),
        hasLength(1));
  });

  test('the streak survives a rest day but not a missed training day',
      () async {
    final clock = Clock();
    final plan = await ready(p: threeDay, clock: clock);

    await plan.markCompleteById(activeDay(plan).session.id); // Monday
    expect(plan.currentStreak, 1);

    // Wednesday, before training: Tuesday was a rest day, so no break.
    clock.advanceDays(2);
    refresh(plan, threeDay);
    expect(plan.currentStreak, 1);

    await plan.markCompleteById(activeDay(plan).session.id); // Wednesday
    expect(plan.currentStreak, 2,
        reason: 'Mon + Wed count, the Tuesday rest day neither breaks nor adds');
    expect(plan.completedDaysThisWeek, 2);

    // Skip Friday's session (a training day): by Saturday the streak is gone.
    clock.advanceDays(3);
    refresh(plan, threeDay);
    expect(plan.currentStreak, 0);
  });

  test('a rest-day recovery session counts for the streak, never a day',
      () async {
    final clock = Clock();
    final plan = await ready(p: threeDay, clock: clock);
    await plan.markCompleteById(activeDay(plan).session.id); // Monday

    clock.advanceDays(1); // Tuesday, a rest day
    refresh(plan, threeDay);
    final restDay = allDays(plan).firstWhere((d) => d.day == 2);
    expect(restDay.isRest, isTrue);

    await plan.markCompleteById(restDay.session.id,
        performed: restDay.session.asWorkout());

    expect(plan.completedOn(clock.now), isTrue);
    expect(plan.currentStreak, 2);
    expect(allDays(plan).firstWhere((d) => d.day == 2).status, DayStatus.rest,
        reason: 'a rest day never turns into a done training day');
    expect(activeDay(plan).day, 3, reason: 'no program day was ticked');
    expect(plan.completedThisWeek, 1,
        reason: 'only the Monday plan session counts toward the split');
    expect(plan.workoutHistory.first['programDay'], 2);
  });

  test('after day 28 the next block starts at day 1 and keeps progressing',
      () async {
    final clock = Clock();
    final plan = await ready(clock: clock);
    await plan.markCompleteById(activeDay(plan).session.id);
    final firstId = plan.activeDaySession!.id;

    // Four weeks later: day 29 is day 1 of round 2.
    clock.advanceDays(28);
    expect(plan.currentDay, 1);
    expect(plan.programTitle, endsWith('round 2'));
    expect(activeDay(plan).day, 1, reason: 'the new block starts fresh');
    expect(allDays(plan).where((d) => d.status == DayStatus.done), isEmpty);
    // Engine weeks continue (week 4 here), so sessions are new, not a repeat.
    expect(plan.activeDaySession!.id, isNot(firstId));
    expect(plan.activeDaySession!.id, startsWith('w4_'));
    // Streak and history survive the rollover.
    expect(plan.workoutHistory, isNotEmpty);
  });

  test('a returning user lands in the right block after a long gap', () async {
    final clock = Clock();
    final plan = await ready(clock: clock);
    clock.advanceDays(60); // two whole blocks plus 4 days
    refresh(plan, profile);
    expect(plan.currentDay, 5);
    expect(plan.programTitle, endsWith('round 3'));
  });
}
