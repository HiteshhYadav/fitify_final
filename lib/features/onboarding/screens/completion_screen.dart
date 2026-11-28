import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/primary_button.dart';
import '../providers/onboarding_provider.dart';

/// Terminal onboarding screen shown after the profile is saved, then the user
/// enters the main app.
///
/// `AuthGate` already swapped its root to `MainShell` when the profile was
/// marked complete, so "Start Training" just pops back to that root. Pushing a
/// second MainShell here would stack a duplicate shell on top of it.
class CompletionScreen extends StatelessWidget {
  const CompletionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final name = context.watch<OnboardingProvider>().profile.name?.trim();
    final greeting = (name == null || name.isEmpty) ? 'You' : name;
    // The finished questionnaire screens are still stacked underneath, so a
    // back gesture would drop the user into a completed onboarding. Back goes
    // to the app instead, same as the Start Training button.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).popUntil((r) => r.isFirst);
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AppColors.onbBackground,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenH),
            child: Column(
              children: [
                const Spacer(),
                Container(
                  width: 120,
                  height: 120,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.onbCardSelected,
                  ),
                  child: const Icon(
                    Icons.check_rounded,
                    color: AppColors.onbPrimary,
                    size: 72,
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  "You're all set, $greeting!",
                  textAlign: TextAlign.center,
                  style: AppTextStyles.display.copyWith(
                    fontSize: 30,
                    color: AppColors.onbTextDark,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Your personalized fitness plan is ready. Your AI coach will guide every workout from here.',
                  textAlign: TextAlign.center,
                  style: AppTextStyles.body.copyWith(
                    color: AppColors.onbTextGrey,
                    fontSize: 15.5,
                  ),
                ),
                const Spacer(),
                PrimaryButton(
                  label: 'Start Training',
                  dark: true,
                  icon: Icons.arrow_forward_rounded,
                  onPressed: () =>
                      Navigator.of(context).popUntil((r) => r.isFirst),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
