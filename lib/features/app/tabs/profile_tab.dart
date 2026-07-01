import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/models/analysis.dart';
import '../../../data/models/training_plan.dart';
import '../../onboarding/providers/onboarding_provider.dart';
import '../providers/analysis_provider.dart';
import '../providers/plan_provider.dart';
import '../providers/units_controller.dart';
import '../screens/analysis_report_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/history_calendar_screen.dart';
import '../widgets/app_widgets.dart';

class ProfileTab extends StatelessWidget {
  const ProfileTab({super.key});

  @override
  Widget build(BuildContext context) {
    final onb = context.watch<OnboardingProvider>();
    final p = onb.profile;
    final name = (p.name?.trim().isNotEmpty ?? false) ? p.name!.trim() : 'Athlete';
    final reports = context.watch<AnalysisProvider>().completed;
    final plan = context.watch<PlanProvider>();
    final units = context.watch<UnitsController>();
    final current = p.currentWeightKg ?? 90;
    final target = p.targetWeightKg ?? 70;

    final double? heightM = p.heightCm != null ? p.heightCm! / 100.0 : null;
    final double? bmi = (heightM != null && heightM > 0 && p.currentWeightKg != null)
        ? p.currentWeightKg! / (heightM * heightM)
        : null;


    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 120),
        children: [
          Row(
            children: [
              Text('Profile', style: AppTextStyles.display.copyWith(fontSize: 28)),
              const Spacer(),
              GestureDetector(
                onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const SettingsScreen())),
                child: const Icon(Icons.settings_outlined, size: 24),
              ),
            ],
          ),
          const SizedBox(height: 20),
          // Identity & Plan/Goals Card.
          DarkCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top section: Name & Avatar & Edit.
                Row(
                  children: [
                    _AvatarButton(name: name),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(name, style: AppTextStyles.heading.copyWith(fontSize: 20)),
                          const SizedBox(height: 2),
                          Text(
                            [
                              if (p.gender != null) p.gender!.label,
                              if (p.heightCm != null) units.height(p.heightCm!),
                            ].join(' · '),
                            style: AppTextStyles.caption
                                .copyWith(color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  height: 1,
                  color: AppColors.surfaceHighlight.withValues(alpha: 0.5),
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Plan Column (Left)
                    Expanded(
                      child: plan.plan != null
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Icon(Icons.auto_awesome_rounded,
                                    color: AppColors.accent, size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Plan: ${plan.plan!.splitName}',
                                        style: AppTextStyles.label.copyWith(fontSize: 14),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${plan.sessionsThisWeek} sessions/wk · Wk ${plan.weekIndex + 1}',
                                        style: AppTextStyles.caption.copyWith(
                                            color: AppColors.textSecondary, fontSize: 11),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'PLAN',
                                  style: AppTextStyles.caption.copyWith(
                                    color: AppColors.textTertiary,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.5,
                                    fontSize: 10,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'No active plan',
                                  style: AppTextStyles.caption.copyWith(
                                      color: AppColors.textTertiary, fontSize: 11),
                                ),
                              ],
                            ),
                    ),
                    // Vertical Divider
                    const SizedBox(width: 12),
                    Container(
                      width: 1,
                      height: 44,
                      color: AppColors.surfaceHighlight.withValues(alpha: 0.5),
                    ),
                    const SizedBox(width: 12),
                    // Goals Column (Right)
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'GOALS',
                            style: AppTextStyles.caption.copyWith(
                              color: AppColors.textTertiary,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.5,
                              fontSize: 10,
                            ),
                          ),
                          const SizedBox(height: 6),
                          p.goals.isNotEmpty
                              ? Wrap(
                                  spacing: 4,
                                  runSpacing: 4,
                                  children: [
                                    for (final g in p.goals)
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: AppColors.accentMuted.withValues(alpha: 0.5),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(g.icon, size: 11, color: AppColors.accent),
                                            const SizedBox(width: 3),
                                            Text(
                                              g.label,
                                              style: AppTextStyles.caption.copyWith(
                                                color: AppColors.accent,
                                                fontSize: 10,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                  ],
                                )
                              : Text(
                                  'No goals selected',
                                  style: AppTextStyles.caption.copyWith(
                                    color: AppColors.textTertiary,
                                    fontSize: 11,
                                  ),
                                ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          // Stats row.
          Row(
            children: [
              Expanded(
                child: _StatTile(
                  value: '${plan.completedThisWeek}',
                  labelText: 'WORKOUTS',
                  icon: Icons.fitness_center_rounded,
                  iconColor: Colors.green,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(
                  value: '${reports.length}',
                  labelText: 'ANALYSES',
                  icon: Icons.analytics_rounded,
                  iconColor: Colors.blue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _StatTile(
                  value: '${plan.sessionsThisWeek}',
                  labelText: 'WEEKLY GOAL',
                  icon: Icons.flag_rounded,
                  iconColor: Colors.orange,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Badges / Achievements section
          _BadgesSection(onSeeAll: () => _showAchievementsBottomSheet(context)),
          const SizedBox(height: 24),
          Text('Weight Progress', style: AppTextStyles.heading),
          const SizedBox(height: 12),
          DarkCard(
            child: Column(
              children: [
                Row(
                  children: [
                    _wCol('Current', units.weight(current), AppColors.textPrimary),
                    const Spacer(),
                    _wCol('Goal', units.weight(target), AppColors.accent),
                  ],
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: target < current ? (target / current).clamp(0, 1) : 1,
                    minHeight: 10,
                    backgroundColor: AppColors.surfaceHighlight,
                    valueColor: AlwaysStoppedAnimation(AppColors.accent),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                      '${(current - target).abs()} kg to go',
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textSecondary)),
                ),
              ],
            ),
          ),
          if (bmi != null) ...[
            const SizedBox(height: 24),
            Text('Body Mass Index (BMI)', style: AppTextStyles.heading),
            const SizedBox(height: 12),
            DarkCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        bmi.toStringAsFixed(1),
                        style: AppTextStyles.statValue.copyWith(
                          fontSize: 48,
                          color: _getBmiColor(bmi),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _getBmiCategory(bmi),
                              style: AppTextStyles.title.copyWith(
                                color: _getBmiColor(bmi),
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _getBmiRange(bmi),
                              style: AppTextStyles.caption.copyWith(
                                color: AppColors.textTertiary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _bmiBar(bmi),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _legendDot(const Color(0xFF3B82FF), 'Under'),
                      _legendDot(const Color(0xFF1FB271), 'Healthy'),
                      _legendDot(const Color(0xFFF5872A), 'Over'),
                      _legendDot(const Color(0xFFE5484D), 'Obese'),
                    ],
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          _HistorySectionCard(
            startDate: plan.startDate,
            program: plan.program,
            reports: reports,
          ),
          const SizedBox(height: 24),
          // Recent analyses — max 3, with "See All" link
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Recent Analyses', style: AppTextStyles.heading),
              if (reports.length > 3)
                GestureDetector(
                  onTap: () => _showAllAnalyses(context, reports),
                  child: Text('See All',
                      style: AppTextStyles.label.copyWith(
                        color: AppColors.accent,
                        fontWeight: FontWeight.w600,
                      )),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (reports.isEmpty)
            DarkCard(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.accentMuted,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(Icons.videocam_off_rounded,
                        color: AppColors.textTertiary, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text('No analyses yet',
                        style: AppTextStyles.body
                            .copyWith(color: AppColors.textTertiary)),
                  ),
                ],
              ),
            )
          else
            for (final r in reports.take(3)) _HistoryRow(report: r),
        ],
      ),
    );
  }

  Widget _wCol(String label, String value, Color c) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: AppTextStyles.caption.copyWith(color: AppColors.textTertiary)),
        Text(value, style: AppTextStyles.statValue.copyWith(color: c)),
      ],
    );
  }

  Color _getBmiColor(double bmi) {
    if (bmi < 18.5) return const Color(0xFF3B82FF); // Blue
    if (bmi < 25.0) return AppColors.success;      // Green
    if (bmi < 30.0) return AppColors.warning;      // Orange
    return AppColors.danger;                       // Red
  }

  String _getBmiCategory(double bmi) {
    if (bmi < 18.5) return 'Underweight';
    if (bmi < 25.0) return 'Healthy Weight';
    if (bmi < 30.0) return 'Overweight';
    return 'Obese';
  }

  String _getBmiRange(double bmi) {
    if (bmi < 18.5) return 'BMI < 18.5';
    if (bmi < 25.0) return 'BMI 18.5 – 24.9';
    if (bmi < 30.0) return 'BMI 25.0 – 29.9';
    return 'BMI ≥ 30.0';
  }

  Widget _legendDot(Color c, String text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: c,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          text,
          style: AppTextStyles.caption.copyWith(
            fontSize: 11,
            color: AppColors.textSecondary,
          ),
        ),
      ],
    );
  }

  Widget _bmiBar(double bmi) {
    int activeIndex = 0;
    if (bmi < 18.5) {
      activeIndex = 0;
    } else if (bmi < 25.0) {
      activeIndex = 1;
    } else if (bmi < 30.0) {
      activeIndex = 2;
    } else {
      activeIndex = 3;
    }

    final segments = [
      (const Color(0xFF3B82FF), 'Underweight'),
      (const Color(0xFF1FB271), 'Healthy'),
      (const Color(0xFFF5872A), 'Overweight'),
      (const Color(0xFFE5484D), 'Obese'),
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (int i = 0; i < 4; i++)
          Expanded(
            child: Container(
              height: i == activeIndex ? 8 : 5,
              margin: EdgeInsets.only(right: i == 3 ? 0 : 4),
              decoration: BoxDecoration(
                color: i == activeIndex
                    ? segments[i].$1
                    : segments[i].$1.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
      ],
    );
  }

  void _showAllAnalyses(BuildContext context, List<AnalysisReport> reports) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.92,
        builder: (_, scroll) => SafeArea(
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.surfaceHighlight,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                child: Row(
                  children: [
                    Text('All Analyses',
                        style: AppTextStyles.heading.copyWith(fontSize: 20)),
                    const Spacer(),
                    Text('${reports.length} total',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textTertiary)),
                  ],
                ),
              ),
              Expanded(
                child: ListView.separated(
                  controller: scroll,
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  itemCount: reports.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (_, i) => _HistoryRow(report: reports[i]),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAchievementsBottomSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Align(
                alignment: Alignment.center,
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.surfaceHighlight,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Badges & Achievements',
                style: AppTextStyles.heading.copyWith(fontSize: 20),
              ),
              const SizedBox(height: 20),
              Text(
                'EARNED BADGES',
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textTertiary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 12),
              _badgeRow(
                title: 'First Workout',
                description: 'Completed your very first active workout session.',
                icon: Icons.flag_rounded,
                iconColor: AppColors.accent,
                unlocked: true,
              ),
              const SizedBox(height: 12),
              _badgeRow(
                title: '5-Day Streak',
                description: 'Maintained a 5-day training streak this week.',
                icon: Icons.local_fire_department_rounded,
                iconColor: AppColors.warning,
                unlocked: true,
              ),
              const SizedBox(height: 12),
              _badgeRow(
                title: 'Form Master',
                description: 'Achieved a score of 90%+ on form analyses.',
                icon: Icons.verified_rounded,
                iconColor: AppColors.success,
                unlocked: true,
              ),
              const SizedBox(height: 24),
              Text(
                'UPCOMING BADGES',
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textTertiary,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 12),
              _badgeRow(
                title: '10-Day Streak',
                description: 'Maintain a 10-day training streak.',
                icon: Icons.local_fire_department_rounded,
                iconColor: AppColors.textTertiary,
                unlocked: false,
              ),
              const SizedBox(height: 12),
              _badgeRow(
                title: 'Elite Athlete',
                description: 'Complete a total of 20 workout sessions.',
                icon: Icons.emoji_events_rounded,
                iconColor: AppColors.textTertiary,
                unlocked: false,
              ),
              const SizedBox(height: 12),
              _badgeRow(
                title: 'Analysis Pro',
                description: 'Perform a total of 10 form analyses.',
                icon: Icons.analytics_rounded,
                iconColor: AppColors.textTertiary,
                unlocked: false,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _badgeRow({
    required String title,
    required String description,
    required IconData icon,
    required Color iconColor,
    required bool unlocked,
  }) {
    return Row(
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: unlocked ? iconColor.withValues(alpha: 0.12) : AppColors.surfaceHighlight.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
            border: unlocked ? null : Border.all(color: AppColors.surfaceHighlight, width: 1),
          ),
          child: Icon(
            icon,
            color: unlocked ? iconColor : AppColors.textTertiary.withValues(alpha: 0.5),
            size: 22,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    title,
                    style: AppTextStyles.label.copyWith(
                      fontSize: 14,
                      color: unlocked ? AppColors.textPrimary : AppColors.textSecondary,
                    ),
                  ),
                  if (!unlocked) ...[
                    const SizedBox(width: 6),
                    Icon(Icons.lock_outline_rounded, size: 12, color: AppColors.textTertiary),
                  ],
                ],
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: AppTextStyles.caption.copyWith(
                  fontSize: 11,
                  color: AppColors.textTertiary,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.value,
    required this.labelText,
    required this.icon,
    required this.iconColor,
  });

  final String value;
  final String labelText;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return DarkCard(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: SizedBox(
        width: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(value, 
                textAlign: TextAlign.center, 
                style: AppTextStyles.statValue.copyWith(fontSize: 32)),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 14, color: iconColor),
                const SizedBox(width: 4),
                Text(
                  labelText,
                  style: AppTextStyles.caption.copyWith(
                    color: AppColors.textSecondary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.report});
  final AnalysisReport report;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AnalysisReportScreen(report: report))),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        child: GlassSurface(
          radius: 18,
          padding: const EdgeInsets.all(14),
          child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.accentMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(report.exercise.icon, color: AppColors.accent),
            ),
            const SizedBox(width: 14),
            Expanded(
                child: Text(report.exercise.label,
                    style: AppTextStyles.title.copyWith(fontSize: 15.5))),
            Text('${report.overallScore}',
                style: AppTextStyles.statValue.copyWith(
                    color: report.overallScore >= 85
                        ? AppColors.success
                        : report.overallScore >= 70
                            ? AppColors.warning
                            : AppColors.danger)),
          ],
          ),
        ),
      ),
    );
  }
}

class _HistorySectionCard extends StatelessWidget {
  const _HistorySectionCard({
    required this.startDate,
    required this.program,
    required this.reports,
  });

  final DateTime startDate;
  final List<ProgramStage> program;
  final List<AnalysisReport> reports;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    
    // Sunday-first weekday offset calculation: Sunday (0) to Saturday (6)
    final sundayOffset = today.weekday % 7;
    final startOfWeek = today.subtract(Duration(days: sundayOffset));
    final weekDates = List.generate(7, (i) => startOfWeek.add(Duration(days: i)));

    final completedWorkoutDates = <DateTime>{};
    for (final stage in program) {
      for (final day in stage.days) {
        if (day.status == DayStatus.done) {
          final date = startDate.add(Duration(days: day.day - 1));
          completedWorkoutDates.add(DateTime(date.year, date.month, date.day));
        }
      }
    }

    final completedAnalysisDates = <DateTime>{};
    for (final r in reports) {
      completedAnalysisDates.add(DateTime(r.createdAt.year, r.createdAt.month, r.createdAt.day));
    }

    int streak = 0;
    DateTime checkDate = today;
    
    bool todayOrYesterdayComplete = completedWorkoutDates.contains(checkDate) || 
                                    completedAnalysisDates.contains(checkDate) ||
                                    completedWorkoutDates.contains(checkDate.subtract(const Duration(days: 1))) ||
                                    completedAnalysisDates.contains(checkDate.subtract(const Duration(days: 1)));
                                    
    if (todayOrYesterdayComplete) {
      if (!completedWorkoutDates.contains(checkDate) && !completedAnalysisDates.contains(checkDate)) {
        checkDate = checkDate.subtract(const Duration(days: 1));
      }
      while (completedWorkoutDates.contains(checkDate) || completedAnalysisDates.contains(checkDate)) {
        streak++;
        checkDate = checkDate.subtract(const Duration(days: 1));
      }
    }

    final weekdays = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'History',
              style: AppTextStyles.heading,
            ),
            GestureDetector(
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => HistoryCalendarScreen(
                      startDate: startDate,
                      program: program,
                      reports: reports,
                    ),
                  ),
                );
              },
              child: Text(
                'All records',
                style: AppTextStyles.label.copyWith(
                  color: const Color(0xFF3B82FF),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DarkCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: List.generate(7, (index) {
                  final cellDate = weekDates[index];
                  final dayLabel = weekdays[index];
                  
                  final isToday = cellDate.year == today.year && cellDate.month == today.month && cellDate.day == today.day;
                  final isFuture = cellDate.isAfter(today);
                  final isWorkoutDone = completedWorkoutDates.contains(cellDate);
                  final isAnalysisDone = completedAnalysisDates.contains(cellDate);
                  final isDone = isWorkoutDone || isAnalysisDone;

                  Color textCol = AppColors.textPrimary;
                  Color? bg;
                  Border? border;

                  if (isDone) {
                    bg = isWorkoutDone ? AppColors.accent : AppColors.success;
                    textCol = Colors.white;
                  } else if (isToday) {
                    border = Border.all(color: AppColors.accent, width: 1.5);
                    textCol = AppColors.accent;
                  } else if (isFuture) {
                    textCol = AppColors.textTertiary.withValues(alpha: 0.5);
                  } else {
                    textCol = AppColors.textSecondary;
                  }

                  return Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          dayLabel,
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.textTertiary,
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: bg,
                            border: border,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '${cellDate.day}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isToday || isDone ? FontWeight.bold : FontWeight.normal,
                              color: textCol,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ),
              const SizedBox(height: 16),
              Container(
                height: 1,
                color: AppColors.surfaceHighlight.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Day Streak',
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.textTertiary,
                      fontSize: 11,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      const Text('🔥', style: TextStyle(fontSize: 18)),
                      const SizedBox(width: 6),
                      Text(
                        '$streak',
                        style: AppTextStyles.statValue.copyWith(
                          fontSize: 18,
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Editable avatar button — initials + camera edit overlay
// ─────────────────────────────────────────────────────────────────────────────
class _AvatarButton extends StatelessWidget {
  const _AvatarButton({required this.name});
  final String name;

  String get _initials {
    final parts = name.trim().split(' ');
    if (parts.isEmpty || parts.first.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Profile photo editing coming soon.'),
          behavior: SnackBarBehavior.floating,
        ),
      ),
      child: Stack(
        children: [
          Container(
            width: 60,
            height: 60,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [AppColors.accent, const Color(0xFF1A56DB)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              _initials,
              style: AppTextStyles.heading.copyWith(
                  color: Colors.white, fontSize: 22, letterSpacing: 0.5),
            ),
          ),
          Positioned(
            bottom: 0,
            right: 0,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.background, width: 1.5),
              ),
              child: Icon(Icons.camera_alt_rounded,
                  size: 11, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Apple Fitness-style badges horizontal scroll strip
// ─────────────────────────────────────────────────────────────────────────────
class _BadgesSection extends StatelessWidget {
  const _BadgesSection({required this.onSeeAll});
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    const badges = _allBadges;
    final earned = badges.where((b) => b.unlocked).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Achievements', style: AppTextStyles.heading),
            const Spacer(),
            GestureDetector(
              onTap: onSeeAll,
              child: Text('See All',
                  style: AppTextStyles.label.copyWith(
                      color: AppColors.accent, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '$earned of ${badges.length} earned',
          style: AppTextStyles.caption.copyWith(color: AppColors.textTertiary),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 110,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: badges.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (_, i) => _BadgeTile(badge: badges[i]),
          ),
        ),
      ],
    );
  }

  static const _allBadges = [
    _BadgeData(icon: Icons.flag_rounded, label: 'First Step', color: Color(0xFF3B82FF), unlocked: true, progress: 1.0),
    _BadgeData(icon: Icons.local_fire_department_rounded, label: '5-Day Streak', color: Color(0xFFF59E0B), unlocked: true, progress: 1.0),
    _BadgeData(icon: Icons.verified_rounded, label: 'Form Master', color: Color(0xFF10B981), unlocked: true, progress: 1.0),
    _BadgeData(icon: Icons.local_fire_department_rounded, label: '10-Day Streak', color: Color(0xFFF59E0B), unlocked: false, progress: 0.5),
    _BadgeData(icon: Icons.emoji_events_rounded, label: 'Elite Athlete', color: Color(0xFFA855F7), unlocked: false, progress: 0.2),
    _BadgeData(icon: Icons.analytics_rounded, label: 'Analysis Pro', color: Color(0xFF06B6D4), unlocked: false, progress: 0.3),
  ];
}

class _BadgeData {
  const _BadgeData({required this.icon, required this.label, required this.color, required this.unlocked, required this.progress});
  final IconData icon;
  final String label;
  final Color color;
  final bool unlocked;
  final double progress;
}

class _BadgeTile extends StatelessWidget {
  const _BadgeTile({required this.badge});
  final _BadgeData badge;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 82,
      child: Column(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: 72,
                height: 72,
                child: CircularProgressIndicator(
                  value: badge.progress,
                  strokeWidth: 4,
                  backgroundColor: badge.color.withValues(alpha: badge.unlocked ? 0.15 : 0.08),
                  valueColor: AlwaysStoppedAnimation(badge.unlocked ? badge.color : badge.color.withValues(alpha: 0.3)),
                ),
              ),
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: badge.unlocked ? badge.color.withValues(alpha: 0.14) : AppColors.surfaceElevated,
                  border: badge.unlocked ? Border.all(color: badge.color.withValues(alpha: 0.3), width: 1) : null,
                ),
                child: Icon(badge.icon, color: badge.unlocked ? badge.color : AppColors.textTertiary.withValues(alpha: 0.4), size: 26),
              ),
              if (!badge.unlocked)
                Positioned(
                  bottom: 6, right: 6,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceElevated,
                      shape: BoxShape.circle,
                      border: Border.all(color: AppColors.border.withValues(alpha: 0.5)),
                    ),
                    child: Icon(Icons.lock_rounded, size: 8, color: AppColors.textTertiary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            badge.label,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: AppTextStyles.caption.copyWith(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: badge.unlocked ? AppColors.textPrimary : AppColors.textTertiary,
            ),
          ),
        ],
      ),
    );
  }
}
