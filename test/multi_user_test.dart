import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:fitify/data/models/chat_message.dart';
import 'package:fitify/data/models/onboarding_enums.dart';
import 'package:fitify/data/models/user_profile.dart';
import 'package:fitify/data/repositories/assistant_repository.dart';
import 'package:fitify/data/services/firestore_service.dart';
import 'package:fitify/data/services/local_storage_service.dart';
import 'package:fitify/features/app/providers/assistant_provider.dart';
import 'package:fitify/features/app/providers/plan_provider.dart';
import 'package:fitify/features/onboarding/providers/onboarding_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:provider/provider.dart';

/// One device, several accounts: everything stored per uid, like Firestore.
class FakeCloud {
  String? uid;
  bool failProfileReads = false;
  final profiles = <String, UserProfile>{};
  final progress = <String, Map<String, dynamic>>{};
}

class FakeStorage extends LocalStorageService {
  FakeStorage(this.cloud);
  final FakeCloud cloud;

  @override
  Future<void> saveProfile(UserProfile profile) async {
    if (cloud.uid != null) cloud.profiles[cloud.uid!] = profile;
  }

  @override
  Future<void> saveProfileLocal(UserProfile profile) async {}

  @override
  Future<UserProfile?> loadProfile() async =>
      cloud.failProfileReads ? null : cloud.profiles[cloud.uid];

  @override
  Future<void> clearUserCache() async {}

  @override
  Future<void> savePlanProgress(Map<String, dynamic> progress) async {
    if (cloud.uid != null) cloud.progress[cloud.uid!] = progress;
  }

  @override
  Future<Map<String, dynamic>?> loadPlanProgress() async =>
      cloud.progress[cloud.uid];

  @override
  Future<void> saveWorkoutCompletion({
    required Map<String, dynamic> progress,
    required String workoutId,
    required Map<String, dynamic> session,
  }) =>
      savePlanProgress(progress);

  @override
  Future<List<Map<String, dynamic>>> loadWorkoutHistory() async => const [];
}

/// The real providers, wired like main.dart and driven in AuthGate's order.
class Harness {
  Harness(this.tester);
  final WidgetTester tester;
  final cloud = FakeCloud();

  OnboardingProvider get onb =>
      tester.element(find.byKey(_key)).read<OnboardingProvider>();
  PlanProvider get plan =>
      tester.element(find.byKey(_key)).read<PlanProvider>();

  static const _key = Key('child');

  Future<void> start() async {
    final storage = FakeStorage(cloud);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => OnboardingProvider(storage)),
        ChangeNotifierProxyProvider<OnboardingProvider, PlanProvider>(
          // A fixed Monday, so the rest-day schedule is known: an easy-start
          // user trains Mon / Wed / Fri (Days 1, 3, 5).
          create: (_) =>
              PlanProvider(storage, now: () => DateTime(2026, 11, 23, 9)),
          update: (_, o, p) => p!..updateProfile(o.profile),
        ),
      ],
      child: Consumer<PlanProvider>(
          builder: (_, _, _) => const SizedBox(key: _key)),
    ));
    await tester.pump();
  }

  Future<void> signIn(String uid) async {
    cloud.uid = uid;
    await onb.loadForCurrentUser();
    await tester.pump();
    await plan.loadForCurrentUser();
    await tester.pump();
  }

  Future<void> signOut() async {
    cloud.uid = null;
    onb.reset();
    plan.reset();
    await tester.pump();
  }

  Future<void> onboard(String name) async {
    onb.setName(name);
    await tester.pump();
    onb.setIntensity(WorkoutIntensity.easyStart);
    await tester.pump();
    await onb.finish();
    await tester.pump();
  }

  Future<void> completeAWorkout() async {
    await plan.markComplete(plan.activeDaySession!);
    await tester.pump();
  }
}

class _FakeAuth implements FirebaseAuth {
  var signedOut = false;
  @override
  Future<void> signOut() async => signedOut = true;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _BrokenGoogle implements GoogleSignIn {
  @override
  Future<GoogleSignInAccount?> signOut() async =>
      throw Exception('Google Sign-In is not set up on this platform');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _FakeDb implements FirebaseFirestore {
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _CapturingRepo implements AssistantRepository {
  String? context;
  @override
  Future<String> reply(String prompt, List<ChatMessage> history,
      {String context = ''}) async {
    this.context = context;
    return 'ok';
  }
}

void main() {
  testWidgets('each account keeps its own profile and progress',
      (tester) async {
    final h = Harness(tester);
    await h.start();

    await h.signIn('A');
    await h.onboard('Asha');
    await h.completeAWorkout();
    expect(h.plan.currentStreak, 1);

    await h.signOut();
    await h.signIn('B');
    expect(h.onb.profile.name, isNull, reason: 'B must not see A\'s profile');
    expect(h.onb.profile.onboardingComplete, isFalse);
    expect(h.plan.currentStreak, 0, reason: 'B must not see A\'s progress');

    await h.onboard('Bilal');
    expect(h.plan.currentStreak, 0);
    await h.completeAWorkout();
    await h.completeAWorkout();
    // Monday, then the next TRAINING day: Tuesday (Day 2) is a rest day.
    expect(h.plan.isDayComplete(1), isTrue);
    expect(h.plan.isRestDay(2), isTrue);
    expect(h.plan.isDayComplete(3), isTrue);

    await h.signOut();
    await h.signIn('A');
    expect(h.onb.profile.name, 'Asha');
    expect(h.plan.currentStreak, 1);
    expect((h.cloud.progress['A']!['completedDays'] as List).length, 1,
        reason: 'B\'s workouts must not land on A');
    expect((h.cloud.progress['B']!['completedDays'] as List).length, 2);
  });

  testWidgets('a failed profile read never wipes saved progress',
      (tester) async {
    final h = Harness(tester);
    await h.start();
    await h.signIn('A');
    await h.onboard('Asha');
    await h.completeAWorkout();
    await h.signOut();

    h.cloud.failProfileReads = true; // e.g. offline on a fresh sign-in
    await h.signIn('A');
    expect((h.cloud.progress['A']!['completedDays'] as List).length, 1);
    expect(h.plan.currentStreak, 1);

    // Even answering onboarding again must not reset the real progress.
    h.onb.setName('Asha');
    await tester.pump();
    expect((h.cloud.progress['A']!['completedDays'] as List).length, 1);
    expect(h.plan.currentStreak, 1);
  });

  test('sign-out still ends the session when Google sign-out fails', () async {
    final auth = _FakeAuth();
    final service = FirestoreService(
        db: _FakeDb(), auth: auth, google: _BrokenGoogle());
    await service.signOut();
    expect(auth.signedOut, isTrue);
  });

  test('the coach keeps its personal context through sign-in', () async {
    final repo = _CapturingRepo();
    final assistant = AssistantProvider(repo);
    assistant.setContext('Name: Asha. Goal: build muscle.', name: 'Asha');
    await assistant.loadForCurrentUser();
    await assistant.send('hi');
    expect(repo.context, contains('Asha'));
  });
}
