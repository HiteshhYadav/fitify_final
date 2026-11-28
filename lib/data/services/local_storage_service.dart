import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/user_profile.dart';
import 'firestore_service.dart';

/// Thin wrapper over [SharedPreferences] for persisting the user profile and
/// plan progress. An optional [FirestoreService] is used for cloud sync:
/// writes go to both stores; reads prefer Firestore and fall back to local.
class LocalStorageService {
  LocalStorageService({FirestoreService? firestore}) : _firestore = firestore;

  final FirestoreService? _firestore;

  static const _profileBase = 'user_profile';
  static const _planProgressBase = 'plan_progress';
  static const _themeDarkKey = 'theme_dark';
  static const _imperialKey = 'units_imperial';

  /// User data is cached under a key scoped to the signed-in Firebase uid, so
  /// one account's cached profile/plan can never be read by another account on
  /// the same device. Signed-out reads/writes use a 'guest' scope.
  String _scoped(String base) =>
      '${base}_${_firestore?.currentUserId ?? 'guest'}';

  // ---- Device-only preferences (no cloud sync needed) ----

  Future<void> saveThemeDark(bool dark) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_themeDarkKey, dark);
  }

  Future<bool> loadThemeDark() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_themeDarkKey) ?? false;
  }

  Future<void> saveImperial(bool imperial) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_imperialKey, imperial);
  }

  Future<bool> loadImperial() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_imperialKey) ?? false;
  }

  // ---- User data (dual-write: local + Firestore) ----

  Future<void> saveProfile(UserProfile profile) async {
    // Scope the key BEFORE any await: if the account changes while the prefs
    // load, this write must still land under the uid that made it.
    final key = _scoped(_profileBase);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(profile.toJson()));
    await _firestore?.saveProfile(profile);
  }

  /// Local-only write for in-progress onboarding answers, so closing the app
  /// mid-onboarding doesn't lose progress. The full cloud write happens on
  /// completion via [saveProfile].
  Future<void> saveProfileLocal(UserProfile profile) async {
    final key = _scoped(_profileBase);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(profile.toJson()));
  }

  Future<UserProfile?> loadProfile() async {
    // The key is fixed up front, with the same uid the cloud read uses. If the
    // account switches while the read is in flight, the result is cached under
    // the account it belongs to, never the one that signed in meanwhile.
    final key = _scoped(_profileBase);
    // Try cloud first so data follows the user across devices/reinstalls.
    final cloud = await _firestore?.loadProfile();
    if (cloud != null) {
      // Cache locally (uid-scoped) so the next cold start is instant.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(cloud.toJson()));
      return cloud;
    }
    // Fallback to this user's own local cache (offline / mid-onboarding).
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      return UserProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Plan progress + the finished session's exercise-level history, written
  /// together. Local cache first (instant, offline-safe), then ONE Firestore
  /// batch so progress and history can never diverge.
  Future<void> saveWorkoutCompletion({
    required Map<String, dynamic> progress,
    required String workoutId,
    required Map<String, dynamic> session,
  }) async {
    final key = _scoped(_planProgressBase);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(progress));
    await _firestore?.saveWorkoutCompletion(
      progress: progress,
      workoutId: workoutId,
      session: session,
    );
  }

  Future<List<Map<String, dynamic>>> loadWorkoutHistory() async =>
      await _firestore?.loadWorkoutHistory() ?? const [];

  /// Clears the current scope's cached profile + plan progress (sign-out).
  Future<void> clearUserCache() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_scoped(_profileBase));
    await prefs.remove(_scoped(_planProgressBase));
  }

  Future<void> savePlanProgress(Map<String, dynamic> progress) async {
    final key = _scoped(_planProgressBase);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(progress));
    await _firestore?.savePlanProgress(progress);
  }

  Future<Map<String, dynamic>?> loadPlanProgress() async {
    final key = _scoped(_planProgressBase); // fixed before the cloud read
    final cloud = await _firestore?.loadPlanProgress();
    if (cloud != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, jsonEncode(cloud));
      return cloud;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }
}
