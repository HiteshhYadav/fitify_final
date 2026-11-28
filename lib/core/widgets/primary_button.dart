import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_text_styles.dart';
import '../theme/app_theme.dart';

/// Full-width CTA. Two looks:
/// - default: blue gradient (used in the dark app)
/// - [dark] = true: black pill (used on onboarding screens)
class PrimaryButton extends StatelessWidget {
  const PrimaryButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.enabled = true,
    this.icon,
    this.dark = false,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool enabled;
  final IconData? icon;
  final bool dark;

  /// Shows a small spinner in place of the label and ignores taps, so a slow
  /// save can't be triggered twice.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final active = enabled && onPressed != null && !busy;
    final gradient = dark ? AppColors.ctaDark : AppColors.accentGradient;
    final glow = dark ? Colors.black : AppColors.accent;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      // A busy button stays fully visible; only a disabled one fades.
      opacity: active || busy ? 1 : 0.45,
      child: GestureDetector(
        onTap: active ? onPressed : null,
        child: Container(
          height: 58,
          decoration: BoxDecoration(
            gradient: gradient,
            borderRadius: BorderRadius.circular(dark ? 30 : AppRadius.button),
            boxShadow: active
                ? [
                    BoxShadow(
                      color: glow.withValues(alpha: dark ? 0.28 : 0.32),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ]
                : null,
          ),
          child: busy
              ? const Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      color: Colors.white,
                    ),
                  ),
                )
              : Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      label,
                      style: AppTextStyles.button.copyWith(color: Colors.white),
                    ),
                    if (icon != null) ...[
                      const SizedBox(width: 8),
                      Icon(icon, size: 20, color: Colors.white),
                    ],
                  ],
                ),
        ),
      ),
    );
  }
}
