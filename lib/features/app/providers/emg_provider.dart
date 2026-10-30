import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../data/models/emg.dart';
import '../../../data/services/firestore_service.dart';

/// The signed-in user's EMG session history (users/{uid}/emgSessions).
class EmgProvider extends ChangeNotifier {
  EmgProvider({FirestoreService? firestore}) : _firestore = firestore;

  final FirestoreService? _firestore;
  final List<EmgSessionReport> _sessions = [];

  /// Newest first.
  List<EmgSessionReport> get sessions => List.unmodifiable(_sessions);

  /// Load this uid's sessions. Called by AuthGate on sign-in.
  Future<void> loadForCurrentUser() async {
    _sessions.clear();
    notifyListeners();
    final raw = await _firestore?.loadEmgSessions() ?? const [];
    for (final j in raw) {
      try {
        _sessions.add(EmgSessionReport.fromJson(j));
      } catch (_) {
        // Skip a malformed doc rather than losing the whole history.
      }
    }
    notifyListeners();
  }

  /// Drop in-memory sessions (sign-out); the account keeps its cloud copy.
  void reset() {
    _sessions.clear();
    notifyListeners();
  }

  EmgSessionReport? byId(String id) {
    for (final s in _sessions) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Add a finished session and save it. The save is not awaited: a Firestore
  /// write only completes once the server confirms it, and on a slow network
  /// that would hold up the report. Firestore queues it and syncs later.
  void addFinished(EmgSessionReport report) {
    _sessions.removeWhere((s) => s.id == report.id);
    _sessions.insert(0, report);
    notifyListeners();
    unawaited(_save(report));
  }

  Future<void> _save(EmgSessionReport r) async {
    try {
      await _firestore?.saveEmgSession(r.id, r.toJson());
    } catch (e) {
      debugPrint('Saving EMG session failed: $e');
    }
  }
}
