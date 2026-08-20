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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scoped(_profileBase), jsonEncode(profile.toJson()));
    await _firestore?.saveProfile(profile);
  }

  /// Local-only write for in-progress onboarding answers, so closing the app
  /// mid-onboarding doesn't lose progress. The full cloud write happens on
  /// completion via [saveProfile].
  Future<void> saveProfileLocal(UserProfile profile) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scoped(_profileBase), jsonEncode(profile.toJson()));
  }

  Future<UserProfile?> loadProfile() async {
    // Try cloud first so data follows the user across devices/reinstalls.
    final cloud = await _firestore?.loadProfile();
    if (cloud != null) {
      // Cache locally (uid-scoped) so the next cold start is instant.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_scoped(_profileBase), jsonEncode(cloud.toJson()));
      return cloud;
    }
    // Fallback to this user's own local cache (offline / mid-onboarding).
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_scoped(_profileBase));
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scoped(_planProgressBase), jsonEncode(progress));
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
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_scoped(_planProgressBase), jsonEncode(progress));
    await _firestore?.savePlanProgress(progress);
  }

  Future<Map<String, dynamic>?> loadPlanProgress() async {
    final cloud = await _firestore?.loadPlanProgress();
    if (cloud != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_scoped(_planProgressBase), jsonEncode(cloud));
      return cloud;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_scoped(_planProgressBase));
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_scoped(_profileBase));
  }
}
