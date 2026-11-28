import 'package:flutter/material.dart';

/// Central palette for Fitify.
///
/// The MAIN APP supports a runtime light/dark toggle: the semantic colors below
/// are *getters* that resolve against [_dark]. Flip the mode with
/// [AppColors.setMode] (driven by `ThemeController`) and every widget that reads
/// `AppColors.background` etc. reskins on the next rebuild, with no per-widget edits.
///
/// ONBOARDING stays pure light always, so its `onb*` colors are plain consts.
class AppColors {
  AppColors._();

  // ===================== MODE =====================
  static bool _dark = false;
  static bool get isDark => _dark;
  static void setMode(bool dark) => _dark = dark;

  static Color _pick(Color light, Color dark) => _dark ? dark : light;

  // ===================== MAIN APP (light ⇄ dark) =====================
  static Color get background => _pick(const Color(0xFFF4F5FA), const Color(0xFF0A0B0E));
  static Color get surface => _pick(const Color(0xFFFFFFFF), const Color(0xFF15171C));
  static Color get surfaceElevated => _pick(const Color(0xFFE9EDF6), const Color(0xFF1C1F26));
  static Color get surfaceHighlight => _pick(const Color(0xFFDCE2EF), const Color(0xFF262A33));

  static Color get accent => _pick(const Color(0xFF2563FF), const Color(0xFF3B82FF));
  static Color get accentSoft => _pick(const Color(0xFFDCE6FF), const Color(0xFF1B2A4A));
  static const Color accentMuted = Color(0x142563FF); // translucent, reads on both
  static const Color premium = Color(0xFFF5C518); // "Go Premium" yellow

  // Light secondary/tertiary are kept dark enough to pass ~4.5:1 on white:
  // they carry captions and 11-13px labels, which wash out fast on glass.
  static Color get textPrimary => _pick(const Color(0xFF10131C), const Color(0xFFF3F5FA));
  static Color get textSecondary => _pick(const Color(0xFF4C5266), const Color(0xFFB2B9C8));
  static Color get textTertiary => _pick(const Color(0xFF6E7686), const Color(0xFF838B9B));

  // Darker in light mode (they label small text on white); brighter on dark.
  static Color get success => _pick(const Color(0xFF149963), const Color(0xFF1FB271));
  static Color get warning => _pick(const Color(0xFFDD7014), const Color(0xFFF5872A));
  static Color get danger => _pick(const Color(0xFFD93036), const Color(0xFFE5484D));
  static Color get border => _pick(const Color(0xFFD9DEEA), const Color(0xFF272B34));

  /// Deep end of the brand gradient (logo tile, profile avatar, sign-in CTA).
  static const Color accentDeep = Color(0xFF1A56DB);

  /// Navy end of the active-day card gradient on Home.
  static const Color accentNavy = Color(0xFF1B3A80);

  /// Slate-blue tint for soft drop shadows under light-mode glass.
  static const Color shadowTint = Color(0xFF1B2559);

  /// Thumbnail gradients for the Home day tiles, so each day reads distinctly.
  /// Decorative hues (white icon on top), identical in light and dark.
  static const List<List<Color>> dayTileGradients = [
    [Color(0xFF3B82FF), Color(0xFF1B3A80)],
    [Color(0xFF8B5CF6), Color(0xFF4C1D95)],
    [Color(0xFF10B981), Color(0xFF065F46)],
    [Color(0xFFF59E0B), Color(0xFF92400E)],
    [Color(0xFFEF4444), Color(0xFF7F1D1D)],
    [Color(0xFF06B6D4), Color(0xFF0E7490)],
    [Color(0xFFEC4899), Color(0xFF831843)],
  ];

  static const LinearGradient accentGradient = LinearGradient(
    colors: [Color(0xFF3B82FF), Color(0xFF2563FF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static LinearGradient get cardGradient => LinearGradient(
        colors: _dark
            ? const [Color(0xFF1B1E25), Color(0xFF15171C)]
            : const [Color(0xFFFFFFFF), Color(0xFFF1F4FB)],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      );

  /// Dark "pill" gradient used on onboarding CTAs (black button).
  static const LinearGradient ctaDark = LinearGradient(
    colors: [Color(0xFF2C2C2E), Color(0xFF0A0A0A)],
    begin: Alignment.centerLeft,
    end: Alignment.centerRight,
  );

  // ===================== ONBOARDING (always light) =====================
  static const Color onbBackground = Color(0xFFF3F4F9);
  static const Color onbCard = Color(0xFFFFFFFF);
  static const Color onbCardSelected = Color(0xFFEAF1FF);
  static const Color onbPrimary = Color(0xFF2563FF);
  static const Color onbGreen = Color(0xFF1FB271);
  static const Color onbOrange = Color(0xFFF5872A);
  static const Color onbTextDark = Color(0xFF10131C);
  static const Color onbTextGrey = Color(0xFF6B7280);
  static const Color onbTip = Color(0xFFE9EFFE);
  static const Color onbBorder = Color(0xFFE4E7EF);
  static const Color onbTrack = Color(0xFFE2E6F0); // progress / slider track

  // ---- Brand mark (mirrors branding/fitify_mark.svg; see FitifyLogo) ----
  static const List<Color> brandF = [Color(0xFF38BDF8), Color(0xFF2563FF), Color(0xFF4338CA)];
  static const List<Color> brandPlatesLight = [Color(0xFF334155), Color(0xFF0F172A)];
  static const List<Color> brandPlatesDark = [Color(0xFFF1F5F9), Color(0xFFCBD5E1)];
  static const List<Color> brandTile = [Color(0xFFFFFFFF), Color(0xFFEAEFF8)];
}
