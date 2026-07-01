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

  static const _profileKey = 'user_profile';
  static const _planProgressKey = 'plan_progress';
  static const _themeDarkKey = 'theme_dark';
  static const _imperialKey = 'units_imperial';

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
    await prefs.setString(_profileKey, jsonEncode(profile.toJson()));
    await _firestore?.saveProfile(profile);
  }

  Future<UserProfile?> loadProfile() async {
    // Try cloud first so data follows the user across devices/reinstalls.
    final cloud = await _firestore?.loadProfile();
    if (cloud != null) {
      // Cache locally so the next cold start is instant.
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_profileKey, jsonEncode(cloud.toJson()));
      return cloud;
    }
    // Fallback to local (offline or first-ever launch).
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_profileKey);
    if (raw == null) return null;
    try {
      return UserProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> savePlanProgress(Map<String, dynamic> progress) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_planProgressKey, jsonEncode(progress));
    await _firestore?.savePlanProgress(progress);
  }

  Future<Map<String, dynamic>?> loadPlanProgress() async {
    final cloud = await _firestore?.loadPlanProgress();
    if (cloud != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_planProgressKey, jsonEncode(cloud));
      return cloud;
    }
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_planProgressKey);
    if (raw == null) return null;
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_profileKey);
  }
}
