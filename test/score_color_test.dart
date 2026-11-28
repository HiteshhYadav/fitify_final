import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fitify/core/theme/app_colors.dart';
import 'package:fitify/core/theme/score_colors.dart';

// Mirrors RepBarChart._thresholdColor (ROM %).
Color romColor(double v) {
  if (v >= 60) return AppColors.success;
  return Color.lerp(AppColors.warning, AppColors.success, (v / 60).clamp(0.0, 1.0))!;
}

void main() {
  for (final dark in [false, true]) {
    group(dark ? 'dark mode' : 'light mode', () {
      setUp(() => AppColors.setMode(dark));
      tearDown(() => AppColors.setMode(false));

      test('overall score thresholds use the shared helper', () {
        expect(scoreColor(100), AppColors.success);
        expect(scoreColor(83), AppColors.success, reason: '83 must be green');
        expect(scoreColor(72), AppColors.success);
        expect(scoreColor(60), AppColors.success, reason: '60 must already be green');
        expect(scoreColor(59), AppColors.warning, reason: '59 must be orange');
        expect(scoreColor(35), AppColors.warning);
        expect(scoreColor(0), AppColors.warning);
      });
    });
  }

  test('ROM thresholds', () {
    expect(romColor(60), AppColors.success, reason: '60% must be green');
    expect(romColor(95), AppColors.success, reason: '>=60 stays consistently green');
    expect(romColor(100), AppColors.success);
    expect(romColor(0), AppColors.warning, reason: '0 is full orange');
    // below 60 ramps smoothly orange -> green, never a third unrelated hue
    final mid = romColor(30);
    expect(mid, isNot(AppColors.success));
    expect(mid, isNot(AppColors.warning));
  });
}
