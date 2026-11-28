import 'package:flutter/material.dart';

import 'app_colors.dart';

/// The one colour rule for a 0-100 form score, used everywhere a score is
/// shown (Analyze history, Discover, the report screen).
///
/// 60 and above reads as good (green); below 60 as a caution (orange).
/// Presentation only: the score value itself is never changed.
/// Not const-safe: [AppColors] values are theme getters.
Color scoreColor(int score) =>
    score >= 60 ? AppColors.success : AppColors.warning;
