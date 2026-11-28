import 'package:flutter/foundation.dart';

import '../../../data/models/onboarding_enums.dart';
import '../../../data/models/user_profile.dart';
import '../../../data/services/local_storage_service.dart';

/// Holds the in-progress onboarding answers and persists them when complete.
class OnboardingProvider extends ChangeNotifier {
  OnboardingProvider(this._storage) {
    _hydrate();
  }

  final LocalStorageService _storage;

  static const _blank = UserProfile(
    heightCm: 170,
    currentWeightKg: 70,
    targetWeightKg: 65,
  );

  UserProfile _profile = _blank;
  UserProfile get profile => _profile;

  bool _loaded = false;
  bool get isLoaded => _loaded;

  // Bumped on every sign-in load and sign-out. A slow profile read for a
  // previous account sees a different number when it returns and is dropped,
  // so a fast account switch can never show one user's answers to the next.
  int _loadGen = 0;

  Future<void> _hydrate() async {
    final gen = _loadGen;
    final saved = await _storage.loadProfile();
    if (gen != _loadGen) return; // a sign-in / sign-out took over
    if (saved != null) {
      _profile = saved;
    }
    _loaded = true;
    notifyListeners();
  }

  /// Load the signed-in user's profile from storage (cloud-first, uid-scoped).
  /// Resets to a blank profile first so a previously-loaded account's data can
  /// never linger for the next user. Called by [AuthGate] when a user signs in.
  Future<void> loadForCurrentUser() async {
    // Reset without notifying: an intermediate blank profile would fire the
    // PlanProvider proxy and overwrite the returning user's saved plan
    // progress. Notify once, after the real profile is loaded.
    final gen = ++_loadGen;
    _loaded = false;
    _profile = _blank;
    final saved = await _storage.loadProfile();
    if (gen != _loadGen) return; // a newer sign-in / sign-out took over
    if (saved != null) _profile = saved;
    _loaded = true;
    notifyListeners();
  }

  /// Drop all in-memory onboarding state (sign-out). No cloud write: the
  /// account keeps its own cloud/uid-scoped data for when it signs back in.
  void reset() {
    _loadGen++;
    _profile = _blank;
    _loaded = true;
    _storage.clearUserCache();
    notifyListeners();
  }

  void _update(UserProfile next) {
    _profile = next;
    // Persist in-progress answers locally so closing the app mid-onboarding
    // restores progress instead of starting over.
    if (!_profile.onboardingComplete) {
      _storage.saveProfileLocal(_profile);
    }
    notifyListeners();
  }

  // ---- Single-value setters ----
  void setGender(Gender v) => _update(_profile.copyWith(gender: v));
  void setCurrentBodyShape(BodyShape v) =>
      _update(_profile.copyWith(currentBodyShape: v));
  void setDesiredBodyShape(DesiredShape v) =>
      _update(_profile.copyWith(desiredBodyShape: v));
  void setHeight(int cm) => _update(_profile.copyWith(heightCm: cm));
  void setCurrentWeight(int kg) =>
      _update(_profile.copyWith(currentWeightKg: kg));
  void setTargetWeight(int kg) => _update(_profile.copyWith(targetWeightKg: kg));
  void setLastWorkout(WorkoutRecency v) =>
      _update(_profile.copyWith(lastWorkout: v));
  void setIntensity(WorkoutIntensity v) =>
      _update(_profile.copyWith(intensity: v));
  void setName(String v) => _update(_profile.copyWith(name: v));

  void updateProfile(UserProfile next) => _update(next);

  // ---- Multi-select toggles ----
  void toggleGoal(FitnessGoal goal) {
    final goals = List<FitnessGoal>.from(_profile.goals);
    goals.contains(goal) ? goals.remove(goal) : goals.add(goal);
    _update(_profile.copyWith(goals: goals));
  }

  void toggleActivity(Activity activity) {
    final acts = List<Activity>.from(_profile.activities);
    acts.contains(activity) ? acts.remove(activity) : acts.add(activity);
    _update(_profile.copyWith(activities: acts));
  }

  bool isGoalSelected(FitnessGoal g) => _profile.goals.contains(g);
  bool isActivitySelected(Activity a) => _profile.activities.contains(a);

  /// Persist the completed profile locally.
  Future<void> finish() async {
    _profile = _profile.copyWith(onboardingComplete: true);
    await _storage.saveProfile(_profile);
    notifyListeners();
  }
}
