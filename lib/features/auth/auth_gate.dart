import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/widgets/glass.dart';
import '../app/main_shell.dart';
import '../app/providers/analysis_provider.dart';
import '../app/providers/assistant_provider.dart';
import '../app/providers/emg_provider.dart';
import '../app/providers/plan_provider.dart';
import '../onboarding/providers/onboarding_provider.dart';
import '../onboarding/screens/welcome_screen.dart';
import 'login_screen.dart';
import '../../core/widgets/fitify_logo.dart';

/// Single source of truth for auth routing AND per-user data loading. Listens
/// to Firebase auth state and, on every transition:
///   - signed in:  load THIS uid's profile + plan from Firestore, then route
///                 to onboarding (incomplete) or the main app (complete).
///   - signed out: clear all in-memory user state and show Login.
/// Because each account's data is (re)loaded here, one user can never see
/// another user's profile, plan, or chat.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  StreamSubscription<User?>? _sub;
  String? _uid; // uid whose data is currently loaded (null = signed out)
  bool _ready = false; // first auth event received
  bool _loading = false; // per-user data load in progress
  // Bumped on every auth event. A load that finishes after a newer event
  // (sign-out or another account mid-load) sees a different number and
  // stops, so it can never route the old user into the app.
  int _authGen = 0;

  @override
  void initState() {
    super.initState();
    _sub = FirebaseAuth.instance.authStateChanges().listen(_handleAuth);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _handleAuth(User? user) async {
    final gen = ++_authGen;
    final newUid = user?.uid;

    if (newUid == null) {
      // Signed out: wipe in-memory state so the next account starts clean.
      context.read<OnboardingProvider>().reset();
      context.read<PlanProvider>().reset();
      context.read<AnalysisProvider>().reset();
      context.read<EmgProvider>().reset();
      context.read<AssistantProvider>().reset();
      if (mounted) setState(() { _uid = null; _ready = true; _loading = false; });
      return;
    }

    if (newUid == _uid && !_loading) {
      if (mounted && !_ready) setState(() => _ready = true);
      return; // already loaded for this user
    }

    // Signed in / switched user: load that account's data before routing.
    // Read the providers now, while the context is surely valid.
    final onboarding = context.read<OnboardingProvider>();
    final plan = context.read<PlanProvider>();
    final analysis = context.read<AnalysisProvider>();
    final emg = context.read<EmgProvider>();
    final assistant = context.read<AssistantProvider>();
    // Still this event, still this account?
    bool current() =>
        mounted &&
        gen == _authGen &&
        FirebaseAuth.instance.currentUser?.uid == newUid;

    setState(() { _loading = true; _ready = true; });
    var loaded = false;
    try {
      await onboarding.loadForCurrentUser();
      if (!current()) return;
      await plan.loadForCurrentUser();
      if (!current()) return;
      // Form-analysis history + saved coach conversation for THIS uid.
      await analysis.loadForCurrentUser();
      if (!current()) return;
      await emg.loadForCurrentUser();
      if (!current()) return;
      await assistant.loadForCurrentUser();
      if (!current()) return;
      loaded = true;
    } catch (e, s) {
      // Still route: whatever loaded is shown, and the providers already
      // fall back to empty state, so the user is never stuck on the splash.
      debugPrint('Loading data for $newUid failed: $e\n$s');
      loaded = current();
    } finally {
      // Only the newest event may end the splash; an older one that bailed
      // out leaves it to the event that replaced it. If the account changed
      // under us before its event arrived, show Login (never the previous
      // user's data) until that event routes properly.
      if (mounted && gen == _authGen) {
        setState(() {
          _uid = loaded ? newUid : null;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_ready || _loading) return const _Splash();
    if (_uid == null) return const LoginScreen();
    // Watch onboarding so completing it (which flips the flag) re-routes here.
    final complete =
        context.watch<OnboardingProvider>().profile.onboardingComplete;
    return complete ? const MainShell() : const WelcomeScreen();
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: AmbientBackground(
        child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const FitifyAppIcon(size: 84),
                const SizedBox(height: 20),
                Text('Fitify',
                    style: AppTextStyles.display
                        .copyWith(fontSize: 32, letterSpacing: -0.5)),
                const SizedBox(height: 32),
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    color: AppColors.accent.withValues(alpha: 0.7),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
  }
}
