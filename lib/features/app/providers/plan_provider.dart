import 'dart:math' as math;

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
///
/// Program day d falls on calendar date startDate + (d - 1). It is a training
/// day when that week's plan has a session on that weekday, otherwise a rest
/// day ([DayStatus.rest]) carrying an optional recovery session.
///
/// [now] is the clock (tests inject a fixed date so weekdays are known).
class PlanProvider extends ChangeNotifier {
  PlanProvider(this._storage,
      {PlanEngine engine = const PlanEngine(), DateTime Function()? now})
      : _engine = engine,
        _now = now ?? DateTime.now {
    _startDate = _now();
    _restore(_loadGen);
  }

  final LocalStorageService _storage;
  final PlanEngine _engine;
  final DateTime Function() _now;

  UserProfile? _profile;
  TrainingPlan? _plan;
  // The engine plan for each program week (0..3), cached on regenerate. Rest
  // days and the timeline both read it.
  List<TrainingPlan> _weekPlans = const [];
  late DateTime _startDate;
  // Which 28-day block the user is in (0 = the first). When a block ends the
  // next one starts on its own, and the engine keeps progressing: block 1
  // uses engine weeks 4 to 7, and so on.
  int _block = 0;
  // Bumped on every sign-in load and sign-out, so a slow read for a previous
  // account can't overwrite the current one's progress.
  int _loadGen = 0;
  final Set<String> _completedIds = {};
  // Calendar dates (yyyy-MM-dd) on which the user completed at least one
  // session (recovery and library workouts included): the source of truth
  // for streak + weekly activity, so those numbers reflect real behaviour.
  final Set<String> _completedDates = {};
  // Program day numbers (1..28) the user has actually finished. The timeline
  // needs this, not a per-date flag: plan session ids repeat across the 28 days
  // AND a user can finish two days in one sitting, which a boolean can't model.
  final Set<int> _completedDays = {};
  bool _restored = false;
  // Calendar day (yyyy-MM-dd) the cached plan + program were built for. The
  // program's done/active/upcoming statuses and the current week's plan depend
  // on "today", so they are rebuilt once the date moves on (app left open
  // across midnight) instead of showing yesterday's state until a restart.
  String _builtFor = '';
  bool _syncing = false;

  static String _ymd(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Whole calendar days from [a] to [b], ignoring time of day and DST.
  static int _daysBetween(DateTime a, DateTime b) =>
      DateTime.utc(b.year, b.month, b.day)
          .difference(DateTime.utc(a.year, a.month, a.day))
          .inDays;

  /// Calendar date of program day [day] (Day 1 = the start date).
  DateTime dateForDay(int day) =>
      DateTime(_startDate.year, _startDate.month, _startDate.day + day - 1);

  /// Whether program day [day] is a scheduled rest day: that week's plan has
  /// no session on the day's weekday. False outside 1..[kProgramDays].
  bool isRestDay(int day) {
    _syncClock();
    if (day < 1 || day > kProgramDays) return false;
    final week = (day - 1) ~/ kDaysPerStage;
    final plan = week < _weekPlans.length ? _weekPlans[week] : _plan;
    if (plan == null) return false;
    return !plan.isTrainingDay(dateForDay(day).weekday);
  }

  /// Whether today is a scheduled rest day.
  bool get isRestToday => isRestDay(currentDay);

  /// Rest-day check for any calendar date (the streak walks back past the
  /// program start too). Outside the program the weekly schedule repeats.
  bool _isRestDate(DateTime date) {
    final day = _daysBetween(_startDate, date) + 1;
    if (day >= 1 && day <= kProgramDays) return isRestDay(day);
    final plan = _plan;
    return plan != null && !plan.isTrainingDay(date.weekday);
  }

  /// Whether a session was completed on the given calendar day.
  bool completedOn(DateTime day) => _completedDates.contains(_ymd(day));

  /// A training day counts as done once finished, or once the calendar has
  /// moved past it (existing behaviour for skipped days). Rest days are never
  /// "done": there was nothing to finish.
  bool isDayComplete(int day) =>
      !isRestDay(day) && (_completedDays.contains(day) || day < currentDay);

  /// The day the user is on now: the first TRAINING day at or after today's
  /// calendar day that hasn't been finished (rest days are skipped). Finishing
  /// the active day therefore advances to the next training day immediately,
  /// even for a second workout on the same date.
  int get activeDayNumber {
    _syncClock();
    for (var d = currentDay; d <= kProgramDays; d++) {
      if (!isRestDay(d) && !_completedDays.contains(d)) return d;
    }
    for (var d = kProgramDays; d >= 1; d--) {
      if (!isRestDay(d)) return d; // all finished: stay on the last one
    }
    return kProgramDays;
  }

  /// Consecutive days (ending today, or yesterday if today is still open) with
  /// at least one completed workout. A scheduled rest day without a workout
  /// neither breaks nor extends it; a missed training day breaks it. 0 when
  /// there's no history yet.
  int get currentStreak {
    if (_completedDates.isEmpty) return 0;
    final now = _now();
    var day = DateTime(now.year, now.month, now.day);
    DateTime before(DateTime d) => DateTime(d.year, d.month, d.day - 1);
    if (!_completedDates.contains(_ymd(day))) {
      day = before(day); // today not done yet is ok
    }
    var streak = 0;
    var restRun = 0; // guard: a week always has training days
    while (restRun < 7) {
      if (_completedDates.contains(_ymd(day))) {
        streak++;
        restRun = 0;
      } else if (_isRestDate(day)) {
        restRun++;
      } else {
        break;
      }
      day = before(day);
    }
    return streak;
  }

  /// Distinct days with a completed workout in the current Mon-Sun week.
  int get completedDaysThisWeek {
    final now = _now();
    final monday = DateTime(now.year, now.month, now.day - (now.weekday - 1));
    var n = 0;
    for (var i = 0; i < 7; i++) {
      final d = DateTime(monday.year, monday.month, monday.day + i);
      if (_completedDates.contains(_ymd(d))) n++;
    }
    return n;
  }

  TrainingPlan? get plan {
    _syncClock();
    return _plan;
  }

  bool get hasPlan => _plan != null;
  DateTime get startDate => _startDate;

  // ---- 28-day program timeline (Home) ----
  static const int kProgramDays = 28;
  static const int kDaysPerStage = 7;

  List<ProgramStage> _program = const [];
  List<ProgramStage> get program {
    _syncClock();
    return _program;
  }

  /// Today's day number in the program (1-based, clamped to the program
  /// length). Counted in calendar days, so Day 2 starts at midnight.
  int get currentDay {
    _syncClock();
    final elapsed = _daysBetween(_startDate, _now());
    return (elapsed + 1).clamp(1, kProgramDays);
  }

  /// e.g. "28-Day Muscle Gain" (plus ", round 2" once the first block ends),
  /// driven by the user's primary goal.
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
    final round = _block > 0 ? ', round ${_block + 1}' : '';
    return '$kProgramDays-Day $what$round';
  }

  /// The session for the active day (drives the Home "Start Now" button).
  /// Always a training session: the active day is never a rest day.
  PlannedSession? get activeDaySession {
    for (final st in program) {
      for (final d in st.days) {
        if (d.status == DayStatus.active) return d.session;
      }
    }
    return todaySession;
  }

  /// 0-based number of whole weeks since the plan began (drives progression).
  /// Never negative, even if the device clock moves back before the start.
  int get weekIndex => math.max(0, _daysBetween(_startDate, _now()) ~/ 7);

  /// Reload this user's plan progress (start date + completed sessions) from
  /// storage. Called by [AuthGate] on sign-in so each account restores its own
  /// progression rather than inheriting the previous user's.
  Future<void> loadForCurrentUser() async {
    final gen = ++_loadGen;
    _restored = false;
    _completedIds.clear();
    _completedDates.clear();
    _completedDays.clear();
    _history = const [];
    await _restore(gen);
    if (gen != _loadGen) return; // a newer sign-in / sign-out took over
    // Exercise-level history for THIS uid (cloud-only; empty when offline).
    final history = await _storage.loadWorkoutHistory();
    if (gen != _loadGen) return;
    _history = history;
    notifyListeners();
  }

  /// Clear all plan state in memory (sign-out).
  void reset() {
    _loadGen++;
    _profile = null;
    _plan = null;
    _weekPlans = const [];
    _program = const [];
    _completedIds.clear();
    _completedDates.clear();
    _completedDays.clear();
    _history = const [];
    _startDate = _now();
    _block = 0;
    _restored = false;
    notifyListeners();
  }

  Future<void> _restore(int gen) async {
    final prog = await _storage.loadPlanProgress();
    if (gen != _loadGen) return; // stale read for a previous account
    if (prog != null) {
      final iso = prog['startDate'] as String?;
      _startDate = iso != null ? (DateTime.tryParse(iso) ?? _now()) : _now();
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
      _block = (prog['block'] as num?)?.toInt() ?? 0;
      if (_rollOver()) _persist();
    } else {
      // Not persisted here: "no progress" can also mean the read failed, and
      // writing now would overwrite real progress. New users are saved as
      // soon as onboarding starts (see updateProfile).
      _startDate = _now();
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
      _startDate = _now();
      _block = 0;
      _completedIds.clear();
      _persist();
    }
    if (_restored) _regenerate();
  }

  void _regenerate() {
    if (_profile == null) return;
    _rebuild();
    notifyListeners();
  }

  /// Engine week for week [w] (0..3) of the current block.
  int _engineWeek(int w) => _block * (kProgramDays ~/ kDaysPerStage) + w;

  /// Starts the next 28-day block once the current one has ended: the start
  /// date moves on by whole blocks and the day ticks clear. Calendar dates
  /// (streak, weekly activity) and history are kept. Returns true if it moved.
  bool _rollOver() {
    final elapsed = _daysBetween(_startDate, _now());
    if (elapsed < kProgramDays) return false;
    final blocks = elapsed ~/ kProgramDays;
    _startDate = DateTime(
        _startDate.year, _startDate.month, _startDate.day + blocks * kProgramDays);
    _block += blocks;
    _completedDays.clear();
    _completedIds.clear();
    return true;
  }

  /// Rebuilds the cached plans and timeline without notifying, for callers
  /// that are reading (a getter must not notify during a widget build).
  void _rebuild() {
    final p = _profile;
    if (p == null) return;
    _builtFor = _ymd(_now()); // first, so re-entrant reads see it as current
    if (_restored && _rollOver()) _persist();
    _weekPlans = [
      for (var w = 0; w < kProgramDays ~/ kDaysPerStage; w++)
        _engine.generate(p, week: _engineWeek(w)),
    ];
    final week = weekIndex;
    _plan = (week >= 0 && week < _weekPlans.length)
        ? _weekPlans[week]
        : _engine.generate(p, week: _engineWeek(week));
    _program = _buildProgram(p);
  }

  /// Rebuild when the calendar day has changed since the cache was built.
  void _syncClock() {
    if (_syncing || !_restored || _profile == null) return;
    if (_builtFor == _ymd(_now())) return;
    _syncing = true;
    try {
      _rebuild();
    } finally {
      _syncing = false;
    }
  }

  /// Builds the Day 1 ... Day 28 timeline on the real calendar: each day gets
  /// the session its week's plan schedules on that weekday, or is a rest day
  /// with a light recovery session. The engine's week advances every 7 days
  /// (so volume ramps). Cached here, never recomputed on a widget rebuild.
  List<ProgramStage> _buildProgram(UserProfile p) {
    final activeDay = activeDayNumber;
    final names = _stageNames(p);
    final days = <ProgramDay>[];
    for (var d = 1; d <= kProgramDays; d++) {
      final week = (d - 1) ~/ kDaysPerStage;
      final weekday = dateForDay(d).weekday;
      final session = _weekPlans[week].sessionForWeekday(weekday);
      if (session == null) {
        days.add(ProgramDay(
          day: d,
          session: _engine.recoverySession(p, week: week, weekday: weekday),
          status: DayStatus.rest,
        ));
        continue;
      }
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

  PlannedSession? get todaySession => plan?.sessionForToday(_now());

  /// Training sessions in this program week. Equals the number of non-rest
  /// days in every 7-day stage, so it lines up with the timeline.
  int get sessionsThisWeek => plan?.sessionsPerWeek ?? 0;

  int get completedThisWeek => plan?.sessions.where(isComplete).length ?? 0;

  double get weekProgress =>
      sessionsThisWeek == 0 ? 0 : completedThisWeek / sessionsThisWeek;

  /// Calories / minutes banked from completed sessions this week.
  int get caloriesThisWeek => (plan?.sessions ?? const <PlannedSession>[])
      .where(isComplete)
      .fold(0, (sum, s) => sum + s.estCalories);

  int get activeMinutesThisWeek => (plan?.sessions ?? const <PlannedSession>[])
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
  /// the adapted [Workout]). Library workouts not in the plan, and a rest
  /// day's recovery session, still count as activity for the streak, but
  /// don't tick a plan session or a program day.
  Future<void> markCompleteById(String id, {Workout? performed}) =>
      _recordCompletion(id, performed: performed);

  /// Exercise-level record of what was actually performed.
  Map<String, dynamic> _historyEntry(String id, Workout? w, int day) => {
        'workoutId': id,
        'programDay': day,
        'title': w?.title,
        'category': w?.category.name,
        'difficulty': w?.difficulty.name,
        'completedAt': _now().toIso8601String(),
        'estMinutes': w?.minutes,
        'estCalories': w?.calories,
        'exerciseCount': w?.exercises.length ?? 0,
        'exercises': [
          for (final e in (w?.exercises ?? const <Exercise>[]))
            {
              'name': e.name,
              'muscle': e.muscle.name,
              'modality': e.modality.name,
              // reps OR a timed hold/duration, whichever this move uses.
              'reps': e.reps,
              'durationSec': e.durationSec,
            },
        ],
      };

  /// Single completion path: update in-memory state, rebuild the Home timeline
  /// so the day flips to done (and the next becomes active) immediately, then
  /// persist. The rebuild is what was missing: without it Home kept showing
  /// stale day statuses until the app restarted.
  Future<void> _recordCompletion(String id, {Workout? performed}) async {
    final day = activeDayNumber; // captured BEFORE the sets change
    // A rest day's recovery session only counts toward the streak (date).
    final restDay = _restDayFor(id);
    final inPlan = restDay == null && _isPlanSession(id);
    final now = _now();
    final today = _ymd(now);
    var changed = _completedDates.add(today);
    if (inPlan) {
      if (_completedIds.add(id)) changed = true;
      // Tick off the day the user is actually on. Session ids repeat across the
      // 28-day timeline, so the day number is what flips a specific day to done
      // and moves the active marker forward. Doing a session again whose own
      // day is already finished is a repeat, not progress: it must not tick
      // (and so skip) the next day.
      final own = _trainingDayFor(id);
      final repeat = own != null && _completedDays.contains(own);
      if (!repeat && _completedDays.add(day)) changed = true;
    }
    // A second library or recovery workout on a date that already counted
    // changes no progress but is still a workout the user did, so it gets its
    // history entry. The same workout again on the same date is the one
    // Firestore doc (keyed date + id), so it is not logged twice.
    final logged = _history.any((h) =>
        h['workoutId'] == id &&
        ((h['completedAt'] as String?)?.startsWith(today) ?? false));
    if (!changed && logged) return;
    _regenerate(); // recomputes _program with the new completion + notifies

    // Progress + history in one write, so a completed workout always has its
    // history entry (and vice-versa).
    final entry = _historyEntry(
        id, performed ?? _sessionById(id)?.asWorkout(), restDay ?? day);
    if (!logged) _history = [entry, ..._history];
    await _storage.saveWorkoutCompletion(
      progress: _progressJson(),
      workoutId: '${today}_$id',
      session: entry,
    );
  }

  /// Program day whose TRAINING session has this id, or null.
  int? _trainingDayFor(String id) {
    for (final st in _program) {
      for (final d in st.days) {
        if (!d.isRest && d.session.id == id) return d.day;
      }
    }
    return null;
  }

  /// A training session of any program week (the active day can sit in next
  /// week's plan when the user works ahead), or of this week's plan.
  bool _isPlanSession(String id) =>
      (_plan?.sessions.any((s) => s.id == id) ?? false) ||
      _weekPlans.any((w) => w.sessions.any((s) => s.id == id));

  /// Program day whose recovery session has this id, or null.
  int? _restDayFor(String id) {
    for (final st in _program) {
      for (final d in st.days) {
        if (d.isRest && d.session.id == id) return d.day;
      }
    }
    return null;
  }

  PlannedSession? _sessionById(String id) {
    for (final s in _plan?.sessions ?? const <PlannedSession>[]) {
      if (s.id == id) return s;
    }
    for (final st in _program) {
      for (final d in st.days) {
        if (d.session.id == id) return d.session;
      }
    }
    return null;
  }

  Map<String, dynamic> _progressJson() => {
        'startDate': _startDate.toIso8601String(),
        'completedIds': _completedIds.toList(),
        'completedDates': _completedDates.toList(),
        'completedDays': _completedDays.toList(),
        'block': _block,
      };

  Future<void> _persist() => _storage.savePlanProgress(_progressJson());
}
