import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:fitify/data/models/onboarding_enums.dart';
import 'package:fitify/data/models/training_plan.dart';
import 'package:fitify/data/models/user_profile.dart';
import 'package:fitify/data/services/local_storage_service.dart';
import 'package:fitify/features/app/providers/plan_provider.dart';

const profile = UserProfile(
  name: 'Test', heightCm: 180, currentWeightKg: 80, targetWeightKg: 72,
  goals: [FitnessGoal.buildMuscle], intensity: WorkoutIntensity.challenging,
  lastWorkout: WorkoutRecency.thisWeek, onboardingComplete: true,
);

Future<PlanProvider> ready() async {
  final p = PlanProvider(LocalStorageService());
  p.updateProfile(profile);
  // allow _restore()/_regenerate() microtasks to settle
  for (var i = 0; i < 5; i++) { await Future<void>.delayed(Duration.zero); }
  return p;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('completing today flips day to done and advances active day', () async {
    final plan = await ready();
    expect(plan.program, isNotEmpty, reason: 'program should build');

    ProgramDay activeDay() => plan.program
        .expand((s) => s.days)
        .firstWhere((d) => d.status == DayStatus.active);

    final before = activeDay().day;
    expect(plan.completedOn(DateTime.now()), isFalse);
    expect(plan.currentStreak, 0);

    // Complete today's session through the same path the session screen uses.
    await plan.markCompleteById(activeDay().session.id);

    // Immediately (no restart): that day is done, the next is active.
    final doneDays = plan.program.expand((s) => s.days)
        .where((d) => d.status == DayStatus.done).map((d) => d.day);
    expect(doneDays, contains(before), reason: 'completed day must show done');
    expect(activeDay().day, before + 1, reason: 'next day becomes active');
    expect(plan.completedOn(DateTime.now()), isTrue);
    expect(plan.currentStreak, 1);
    expect(plan.completedDaysThisWeek, 1);
  });

  test('second workout on the SAME day still advances the active day', () async {
    // Regression: the active marker used to be a per-calendar-day boolean, so
    // finishing a second session on one date left the day stuck as active.
    final plan = await ready();
    ProgramDay active() => plan.program
        .expand((s) => s.days)
        .firstWhere((d) => d.status == DayStatus.active);

    final first = active().day;
    await plan.markCompleteById(active().session.id);
    expect(active().day, first + 1, reason: 'first completion advances');

    // Same calendar date, second workout.
    final second = active().day;
    await plan.markCompleteById(active().session.id);
    expect(active().day, second + 1,
        reason: 'second completion on the same date must ALSO advance');

    final done = plan.program.expand((s) => s.days)
        .where((d) => d.status == DayStatus.done).map((d) => d.day);
    expect(done, containsAll(<int>[first, second]),
        reason: 'both finished days show in the completed section');
  });

  test('completion persists across a provider reload (app restart)', () async {
    final plan = await ready();
    final active = plan.program.expand((s) => s.days)
        .firstWhere((d) => d.status == DayStatus.active);
    await plan.markCompleteById(active.session.id);

    // Simulate relaunch: brand-new provider reading the same storage.
    final fresh = await ready();
    expect(fresh.completedOn(DateTime.now()), isTrue,
        reason: 'completion must survive restart');
    expect(fresh.currentStreak, 1);
    final freshActive = fresh.program.expand((s) => s.days)
        .firstWhere((d) => d.status == DayStatus.active);
    expect(freshActive.day, active.day + 1);
  });
}
