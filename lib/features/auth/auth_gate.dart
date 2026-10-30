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

/// Single source of truth for auth routing AND per-user data loading. Listens
/// to Firebase auth state and, on every transition:
///   • signed in  → load THIS uid's profile + plan from Firestore, then route
///                  to onboarding (incomplete) or the main app (complete).
///   • signed out → clear all in-memory user state and show Login.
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
    final newUid = user?.uid;

    if (newUid == null) {
      // Signed out — wipe in-memory state so the next account starts clean.
      context.read<OnboardingProvider>().reset();
      context.read<PlanProvider>().reset();
      context.read<AnalysisProvider>().reset();
      context.read<EmgProvider>().reset();
      context.read<AssistantProvider>().reset();
      if (mounted) setState(() { _uid = null; _ready = true; _loading = false; });
      return;
    }

    if (newUid == _uid) {
      if (mounted && !_ready) setState(() => _ready = true);
      return; // already loaded for this user
    }

    // Signed in / switched user — load that account's data before routing.
    setState(() { _loading = true; _ready = true; });
    await context.read<OnboardingProvider>().loadForCurrentUser();
    if (!mounted) return;
    await context.read<PlanProvider>().loadForCurrentUser();
    if (!mounted) return;
    // Form-analysis history + saved coach conversation for THIS uid.
    await context.read<AnalysisProvider>().loadForCurrentUser();
    if (!mounted) return;
    await context.read<EmgProvider>().loadForCurrentUser();
    if (!mounted) return;
    await context.read<AssistantProvider>().loadForCurrentUser();
    if (!mounted) return;
    setState(() { _uid = newUid; _loading = false; });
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
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [AppColors.accent, const Color(0xFF1A56DB)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.accent.withValues(alpha: 0.35),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.bolt_rounded,
                      color: Colors.white, size: 40),
                ),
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
