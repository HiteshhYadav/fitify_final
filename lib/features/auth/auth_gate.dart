import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_colors.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/widgets/glass.dart';
import '../app/main_shell.dart';
import '../onboarding/providers/onboarding_provider.dart';
import '../onboarding/screens/welcome_screen.dart';
import 'login_screen.dart';

/// Listens to Firebase auth state and routes:
///   not signed in  → LoginScreen
///   signed in, no onboarding → WelcomeScreen
///   signed in, onboarding done → MainShell
class AuthGate extends StatelessWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _Splash();
        }
        if (snapshot.data == null) {
          return const LoginScreen();
        }
        return Consumer<OnboardingProvider>(
          builder: (_, onb, child) {
            if (!onb.isLoaded) return const _Splash();
            return onb.profile.onboardingComplete
                ? const MainShell()
                : const WelcomeScreen();
          },
        );
      },
    );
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
