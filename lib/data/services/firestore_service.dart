import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../models/user_profile.dart';

/// Cloud persistence + authentication layer.
/// Profile and plan progress live under users/{uid}.
class FirestoreService {
  FirestoreService({
    FirebaseFirestore? db,
    FirebaseAuth? auth,
    GoogleSignIn? google,
  })  : _db = db ?? FirebaseFirestore.instance,
        _auth = auth ?? FirebaseAuth.instance,
        _google = google ?? GoogleSignIn();

  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  final GoogleSignIn _google;

  User? get currentUser => _auth.currentUser;
  String? get currentUserId => _auth.currentUser?.uid;
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  DocumentReference<Map<String, dynamic>>? get _userDoc {
    final uid = _auth.currentUser?.uid;
    if (uid == null) return null;
    return _db.collection('users').doc(uid);
  }

  // ── Auth ──────────────────────────────────────────────────────────────────

  Future<UserCredential> signInWithEmail(String email, String password) =>
      _auth.signInWithEmailAndPassword(email: email, password: password);

  Future<UserCredential> createAccount(String email, String password) =>
      _auth.createUserWithEmailAndPassword(email: email, password: password);

  Future<UserCredential?> signInWithGoogle() async {
    final account = await _google.signIn();
    if (account == null) return null;
    final googleAuth = await account.authentication;
    final credential = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );
    return _auth.signInWithCredential(credential);
  }

  /// Firebase first and unconditionally: it is what actually changes the
  /// account. Google Sign-In throws on platforms it isn't set up for (web with
  /// no client id, Windows), and that must never leave the user stuck signed in.
  Future<void> signOut() async {
    await _auth.signOut();
    try {
      await _google.signOut();
    } catch (_) {
      // No Google session to end here.
    }
  }

  // ── User data ─────────────────────────────────────────────────────────────

  Future<void> saveProfile(UserProfile profile) async {
    await _userDoc?.set({'profile': profile.toJson()}, SetOptions(merge: true));
  }

  Future<UserProfile?> loadProfile() async {
    try {
      final snap = await _userDoc?.get();
      final data = snap?.data()?['profile'] as Map<String, dynamic>?;
      if (data == null) return null;
      return UserProfile.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<void> savePlanProgress(Map<String, dynamic> progress) async {
    await _userDoc?.set({'planProgress': progress}, SetOptions(merge: true));
  }

  Future<Map<String, dynamic>?> loadPlanProgress() async {
    try {
      final snap = await _userDoc?.get();
      return snap?.data()?['planProgress'] as Map<String, dynamic>?;
    } catch (_) {
      return null;
    }
  }

  // ── Workout history ───────────────────────────────────────────────────────

  /// Writes plan progress AND the finished session's history in ONE batch, so
  /// we can never end up with a workout marked complete but no history entry
  /// (or vice-versa). [workoutId] keys the history doc, making the write
  /// idempotent if a completion is retried.
  Future<void> saveWorkoutCompletion({
    required Map<String, dynamic> progress,
    required String workoutId,
    required Map<String, dynamic> session,
  }) async {
    final doc = _userDoc;
    if (doc == null) return;
    final batch = _db.batch();
    batch.set(doc, {'planProgress': progress}, SetOptions(merge: true));
    batch.set(
      doc.collection('workoutHistory').doc(workoutId),
      {...session, 'createdAt': FieldValue.serverTimestamp()},
      SetOptions(merge: true),
    );
    await batch.commit();
  }

  Future<List<Map<String, dynamic>>> loadWorkoutHistory({int limit = 50}) async {
    try {
      final snap = await _userDoc
          ?.collection('workoutHistory')
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
      return snap?.docs.map((d) => d.data()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  // ── Chat threads (keep last 3) ────────────────────────────────────────────

  Future<void> saveChatThread(String threadId, List<Map<String, dynamic>> messages) async {
    await _userDoc?.collection('chats').doc(threadId).set({
      'messages': messages,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    // Prune to 3 threads max
    try {
      final snaps = await _userDoc!
          .collection('chats')
          .orderBy('updatedAt', descending: true)
          .get();
      for (var i = 3; i < snaps.docs.length; i++) {
        await snaps.docs[i].reference.delete();
      }
    } catch (_) {}
  }

  // ── Analysis history ──────────────────────────────────────────────────────

  /// Stores one form-analysis report (metrics + overlay-video reference) under
  /// `users/{uid}/analysisHistory/{reportId}`. Keyed by report id so a retry
  /// overwrites rather than duplicating.
  Future<void> saveAnalysisReport(String reportId, Map<String, dynamic> report) async {
    await _userDoc?.collection('analysisHistory').doc(reportId).set({
      ...report,
      'createdAtServer': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<List<Map<String, dynamic>>> loadAnalysisReports({int limit = 50}) async {
    try {
      final snap = await _userDoc
          ?.collection('analysisHistory')
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
      return snap?.docs.map((d) => d.data()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  // ── EMG muscle-monitoring sessions ────────────────────────────────────────

  /// One finished EMG session report under `users/{uid}/emgSessions/{id}`.
  /// Merge-write, so a retried save never drops fields.
  Future<void> saveEmgSession(String id, Map<String, dynamic> session) async {
    await _userDoc?.collection('emgSessions').doc(id).set({
      ...session,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<List<Map<String, dynamic>>> loadEmgSessions({int limit = 50}) async {
    try {
      final snap = await _userDoc
          ?.collection('emgSessions')
          .orderBy('createdAt', descending: true)
          .limit(limit)
          .get();
      return snap?.docs.map((d) => d.data()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> loadChatThreads() async {
    try {
      final snap = await _userDoc
          ?.collection('chats')
          .orderBy('updatedAt', descending: true)
          .limit(3)
          .get();
      return snap?.docs.map((d) => d.data()).toList() ?? [];
    } catch (_) {
      return [];
    }
  }
}
