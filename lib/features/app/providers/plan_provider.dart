import 'package:flutter/foundation.dart';

import '../../../data/models/onboarding_enums.dart';
import '../../../data/models/training_plan.dart';
import '../../../data/models/workout.dart';
import '../../../data/models/user_profile.dart';
import '../../../data/services/local_storage_service.dart';
import '../../../data/services/plan_engine.dart';

/// Owns the user's personalised [TrainingPlan]. The plan is regenerated
/// deterministically from the profile via [PlanEngine]; only progress
/// (start date + completed session ids) is persisted.
class PlanProvider extends ChangeNotifier {
  PlanProvider(this._storage, {PlanEngine engine = const PlanEngine()})
      : _engine = engine {
    _restore();
  }

  final LocalStorageService _storage;
  final PlanEngine _engine;

  UserProfile? _profile;
  TrainingPlan? _plan;
  DateTime _startDate = DateTime.now();
  final Set<String> _completedIds = {};
  // Calendar dates (yyyy-MM-dd) on which the user completed at least one
  // session — the source of truth for streak + weekly-activity, so those
  // numbers reflect real behaviour, not the plan schedule.
  final Set<String> _completedDates = {};
  // Program day numbers (1..28) the user has actually finished. The timeline
  // needs this, not a per-date flag: plan session ids repeat across the 28 days
  // AND a user can finish two days in one sitting, which a boolean can't model.
  final Set<int> _completedDays = {};
  bool _restored = false;

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Whether a session was completed on the given calendar day.
  bool completedOn(DateTime day) => _completedDates.contains(_ymd(day));

  /// A program day counts as done once finished, or once the calendar has moved
  /// past it (existing behaviour for skipped days).
  bool isDayComplete(int day) =>
      _completedDays.contains(day) || day < currentDay;

  /// The day the user is on now: the first day at or after today's calendar day
  /// that hasn't been finished. Finishing the active day therefore advances to
  /// the next one immediately — even for a second workout on the same date.
  int get activeDayNumber {
    for (var d = currentDay; d <= kProgramDays; d++) {
      if (!_completedDays.contains(d)) return d;
    }
    return kProgramDays;
  }

  /// Consecutive days (ending today, or yesterday if today is still open) with
  /// at least one completed workout. 0 when there's no history yet.
  int get currentStreak {
    if (_completedDates.isEmpty) return 0;
    var day = DateTime.now();
    if (!_completedDates.contains(_ymd(day))) {
      day = day.subtract(const Duration(days: 1)); // today not done yet is ok
    }
    var streak = 0;
    while (_completedDates.contains(_ymd(day))) {
      streak++;
      day = day.subtract(const Duration(days: 1));
    }
    return streak;
  }

  /// Distinct days with a completed workout in the current Mon→Sun week.
  int get completedDaysThisWeek {
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: now.weekday - 1));
    var n = 0;
    for (var i = 0; i < 7; i++) {
      if (_completedDates.contains(_ymd(monday.add(Duration(days: i))))) n++;
    }
    return n;
  }

  TrainingPlan? get plan => _plan;
  bool get hasPlan => _plan != null;
  DateTime get startDate => _startDate;

  // ---- 28-day program timeline (Home) ----
  static const int kProgramDays = 28;
  static const int kDaysPerStage = 7;

  List<ProgramStage> _program = const [];
  List<ProgramStage> get program => _program;

  /// Today's day number in the program (1-based, clamped to the program length).
  int get currentDay {
    final elapsed = DateTime.now().difference(_startDate).inDays;
    return (elapsed + 1).clamp(1, kProgramDays);
  }

  /// e.g. "28-Day Muscle Gain" — driven by the user's primary goal.
  String get programTitle {
    final p = _profile;
    final goal = (p != null && p.goals.isNotEmpty)
        ? p.goals.first
        : FitnessGoal.improveFitness;
    final what = switch (goal) {
      FitnessGoal.loseWeight => 'Fat Burn',
      FitnessGoal.buildMuscle => 'Muscle Gain',
      FitnessGoal.improveFitness => 'Total Fitness',
      _ => 'Body Recomp',
    };
    return '$kProgramDays-Day $what';
  }

  /// The session for the active day (drives the Home "Start Now" button).
  PlannedSession? get activeDaySession {
    for (final st in _program) {
      for (final d in st.days) {
        if (d.status == DayStatus.active) return d.session;
      }
    }
    return todaySession;
  }

  /// 0-based number of whole weeks since the plan began (drives progression).
  int get weekIndex => DateTime.now().difference(_startDate).inDays ~/ 7;

  /// Reload this user's plan progress (start date + completed sessions) from
  /// storage. Called by [AuthGate] on sign-in so each account restores its own
  /// progression rather than inheriting the previous user's.
  Future<void> loadForCurrentUser() async {
    _restored = false;
    _completedIds.clear();
    _completedDates.clear();
    _completedDays.clear();
    _history = const [];
    await _restore();
    // Exercise-level history for THIS uid (cloud-only; empty when offline).
    _history = await _storage.loadWorkoutHistory();
    notifyListeners();
  }

  /// Clear all plan state in memory (sign-out).
  void reset() {
    _profile = null;
    _plan = null;
    _program = const [];
    _completedIds.clear();
    _completedDates.clear();
    _completedDays.clear();
    _history = const [];
    _startDate = DateTime.now();
    _restored = false;
    notifyListeners();
  }

  Future<void> _restore() async {
    final prog = await _storage.loadPlanProgress();
    if (prog != null) {
      final iso = prog['startDate'] as String?;
      _startDate = iso != null
          ? (DateTime.tryParse(iso) ?? DateTime.now())
          : DateTime.now();
      final ids = (prog['completedIds'] as List?)?.cast<String>() ?? const [];
      _completedIds
        ..clear()
        ..addAll(ids);
      final dates =
          (prog['completedDates'] as List?)?.cast<String>() ?? const [];
      _completedDates
        ..clear()
        ..addAll(dates);
      final doneDays = (prog['completedDays'] as List?) ?? const [];
      _completedDays
        ..clear()
        ..addAll(doneDays.map((e) => (e as num).toInt()));
    } else {
      // Not persisted here: "no progress" can also mean the read failed, and
      // writing now would overwrite real progress. New users are saved as
      // soon as onboarding starts (see updateProfile).
      _startDate = DateTime.now();
    }
    _restored = true;
    _regenerate();
  }

  /// Called when the profile changes (after onboarding or an edit). Generating
  /// a brand-new plan also (re)starts the progression clock.
  ///
  /// Only ever for this user's own loaded state, and never over real progress:
  /// a blank profile also shows up mid sign-in and when a profile read fails,
  /// and resetting then would wipe a returning user's saved progress.
  void updateProfile(UserProfile profile, {bool resetStart = false}) {
    _profile = profile;
    final noProgress = _completedIds.isEmpty &&
        _completedDates.isEmpty &&
        _completedDays.isEmpty;
    if (_restored &&
        (resetStart || (!profile.onboardingComplete && noProgress))) {
      _startDate = DateTime.now();
      _completedIds.clear();
      _persist();
    }
    if (_restored) _regenerate();
  }

  void _regenerate() {
    final p = _profile;
    if (p == null) return;
    _plan = _engine.generate(p, week: weekIndex);
    _program = _buildProgram(p);
    notifyListeners();
  }

  /// Builds the Day 1 … Day 28 timeline by cycling the weekly split across the
  /// program and advancing the engine's week every 7 days (so volume ramps).
  /// Cached here — never recomputed on a widget rebuild.
  List<ProgramStage> _buildProgram(UserProfile p) {
    final activeDay = activeDayNumber;
    final names = _stageNames(p);
    final days = <ProgramDay>[];
    for (var d = 1; d <= kProgramDays; d++) {
      final wkPlan = _engine.generate(p, week: (d - 1) ~/ 7);
      final session = wkPlan.sessions[(d - 1) % wkPlan.sessions.length];
      final status = isDayComplete(d)
          ? DayStatus.done
          : (d == activeDay ? DayStatus.active : DayStatus.upcoming);
      days.add(ProgramDay(day: d, session: session, status: status));
    }
    final stages = <ProgramStage>[];
    final stageCount = kProgramDays ~/ kDaysPerStage;
    for (var st = 0; st < stageCount; st++) {
      stages.add(ProgramStage(
        index: st,
        name: names[st % names.length],
        days: days.sublist(st * kDaysPerStage, (st + 1) * kDaysPerStage),
      ));
    }
    return stages;
  }

  List<String> _stageNames(UserProfile p) {
    final goal = p.goals.isNotEmpty ? p.goals.first : FitnessGoal.improveFitness;
    return switch (goal) {
      FitnessGoal.buildMuscle => const [
          'Muscle Awakening',
          'Build the Base',
          'Widen Your Frame',
          'Bulk & Power Up',
        ],
      FitnessGoal.loseWeight => const [
          'Ignite',
          'Burn Steady',
          'Shred Mode',
          'Define & Tone',
        ],
      _ => const [
          'Foundation',
          'Build Momentum',
          'Level Up',
          'Peak Form',
        ],
    };
  }

  PlannedSession? get todaySession => _plan?.sessionForToday(DateTime.now());

  int get sessionsThisWeek => _plan?.sessionsPerWeek ?? 0;

  int get completedThisWeek =>
      _plan?.sessions.where(isComplete).length ?? 0;

  double get weekProgress =>
      sessionsThisWeek == 0 ? 0 : completedThisWeek / sessionsThisWeek;

  /// Calories / minutes banked from completed sessions this week.
  int get caloriesThisWeek => _plan == null
      ? 0
      : _plan!.sessions
          .where(isComplete)
          .fold(0, (sum, s) => sum + s.estCalories);

  int get activeMinutesThisWeek => _plan == null
      ? 0
      : _plan!.sessions
          .where(isComplete)
          .fold(0, (sum, s) => sum + s.estMinutes);

  bool isComplete(PlannedSession s) => _completedIds.contains(s.id);

  /// Workout history for this user, newest first (exercise-level detail lives
  /// in each entry). Restored from Firestore on sign-in.
  List<Map<String, dynamic>> _history = const [];
  List<Map<String, dynamic>> get workoutHistory => _history;

  Future<void> markComplete(PlannedSession s) =>
      _recordCompletion(s.id, performed: s.asWorkout());

  /// Marks a session done by id (used by the session screen, which only holds
  /// the adapted [Workout]). Library workouts not in the plan still count as
  /// activity for the streak, but don't tick a plan session.
  Future<void> markCompleteById(String id, {Workout? performed}) =>
      _recordCompletion(id, performed: performed);

  /// Exercise-level record of what was actually performed.
  Map<String, dynamic> _historyEntry(String id, Workout? w, int day) => {
        'workoutId': id,
        'programDay': day,
        'title': w?.title,
        'category': w?.category.name,
        'difficulty': w?.difficulty.name,
        'completedAt': DateTime.now().toIso8601String(),
        'estMinutes': w?.minutes,
        'estCalories': w?.calories,
        'exerciseCount': w?.exercises.length ?? 0,
        'exercises': [
          for (final e in (w?.exercises ?? const <Exercise>[]))
            {
              'name': e.name,
              'muscle': e.muscle.name,
              'modality': e.modality.name,
              // reps OR a timed hold/duration — whichever this move uses.
              'reps': e.reps,
              'durationSec': e.durationSec,
            },
        ],
      };

  /// Single completion path: update in-memory state, rebuild the Home timeline
  /// so the day flips to done (and the next becomes active) immediately, then
  /// persist. The rebuild is what was missing — without it Home kept showing
  /// stale day statuses until the app restarted.
  Future<void> _recordCompletion(String id, {Workout? performed}) async {
    final inPlan = _plan?.sessions.any((s) => s.id == id) ?? false;
    final day = activeDayNumber; // captured BEFORE the sets change
    var changed = _completedDates.add(_ymd(DateTime.now()));
    if (inPlan) {
      if (_completedIds.add(id)) changed = true;
      // Tick off the day the user is actually on. Session ids repeat across the
      // 28-day timeline, so the day number is what flips a specific day to done
      // and moves the active marker forward.
      if (_completedDays.add(day)) changed = true;
    }
    if (!changed) return;
    _regenerate(); // recomputes _program with the new completion + notifies

    // Progress + history in one write, so a completed workout always has its
    // history entry (and vice-versa).
    final entry = _historyEntry(
        id, performed ?? _sessionById(id)?.asWorkout(), day);
    _history = [entry, ..._history];
    await _storage.saveWorkoutCompletion(
      progress: _progressJson(),
      workoutId: '${_ymd(DateTime.now())}_$id',
      session: entry,
    );
  }

  PlannedSession? _sessionById(String id) {
    for (final s in _plan?.sessions ?? const <PlannedSession>[]) {
      if (s.id == id) return s;
    }
    return null;
  }

  Map<String, dynamic> _progressJson() => {
        'startDate': _startDate.toIso8601String(),
        'completedIds': _completedIds.toList(),
        'completedDates': _completedDates.toList(),
        'completedDays': _completedDays.toList(),
      };

  Future<void> _persist() => _storage.savePlanProgress(_progressJson());
}
