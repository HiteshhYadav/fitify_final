import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/navigation/page_transitions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/primary_button.dart';
import 'gender_screen.dart';
import '../../../core/widgets/fitify_logo.dart';

class WelcomeScreen extends StatelessWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // Always light (dark status-bar icons), whatever the saved theme.
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: AppColors.onbBackground,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenH),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Spacer(flex: 3),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '👏',
                            style: AppTextStyles.display.copyWith(fontSize: 34),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Hello!',
                            style: AppTextStyles.display.copyWith(
                              fontSize: 56,
                              color: AppColors.onbTextDark,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const _CoachAvatar(),
                  ],
                ),
                const SizedBox(height: 24),
                RichText(
                  text: TextSpan(
                    style: AppTextStyles.bodyLarge.copyWith(
                      fontSize: 18,
                      height: 1.5,
                      color: AppColors.onbTextDark,
                      fontWeight: FontWeight.w500,
                    ),
                    children: [
                      const TextSpan(
                        text:
                            "I'm your personal coach.\nHere are some questions to tailor a ",
                      ),
                      TextSpan(
                        text: 'personalized plan',
                        style: TextStyle(color: AppColors.onbPrimary),
                      ),
                      const TextSpan(text: ' for you.'),
                    ],
                  ),
                ),
                const Spacer(flex: 4),
                PrimaryButton(
                  label: "I'M READY",
                  dark: true,
                  onPressed: () => Navigator.of(
                    context,
                  ).push(slideFadeRoute(const GenderScreen())),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The Fitify app icon, shown as the coach greeting the user.
class _CoachAvatar extends StatelessWidget {
  const _CoachAvatar();

  @override
  Widget build(BuildContext context) {
    return const FitifyAppIcon(size: 104);
  }
}
