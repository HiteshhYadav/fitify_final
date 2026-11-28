import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/models/training_plan.dart';
import '../../../data/services/coach_copy.dart';
import '../../onboarding/providers/onboarding_provider.dart';
import '../providers/plan_provider.dart';
import '../screens/edit_preferences_screen.dart';
import '../screens/workout_detail_screen.dart';

/// Home is purely the personalised day-by-day program (Day 1 ... Day 28).
/// Past days collapse into a per-stage summary so the timeline opens on the
/// active day. Progress charts / Recent Analysis / Recommended live on Discover.
///
/// Rest days ([DayStatus.rest]) render as a calm compact row; tapping one opens
/// its optional recovery session like any workout.
class HomeTab extends StatelessWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    final profile = context.watch<OnboardingProvider>().profile;
    final name = (profile.name?.trim().isNotEmpty ?? false)
        ? profile.name!.trim()
        : 'Athlete';
    final plan = context.watch<PlanProvider>();
    final now = DateTime.now();
    final doneToday = plan.completedOn(now);

    // The provider marks a past training day "done" even when it was skipped.
    // Only call a day completed when there is a real record of it: a workout
    // logged on that date, or a history entry for that program day.
    final historyDays = <int>{
      for (final h in plan.workoutHistory)
        if (h['programDay'] is num) (h['programDay'] as num).toInt(),
    };
    final loggedDays = <int>{
      for (final st in plan.program)
        for (final d in st.days)
          if (d.status == DayStatus.done &&
              (historyDays.contains(d.day) ||
                  plan.completedOn(plan.dateForDay(d.day))))
            d.day,
    };

    // "TODAY" only when the active day really is today's, still-open session.
    // After finishing today's workout (or on a rest day) the active card is
    // the next one, so it reads "NEXT UP".
    final today = DateTime(now.year, now.month, now.day);
    final activeIsToday = !doneToday &&
        plan.dateForDay(plan.activeDayNumber) == today;
    final timeline = _TimelineInfo(
      loggedDays: loggedDays,
      currentDay: plan.currentDay,
      activeIsToday: activeIsToday,
    );

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
        children: [
          // ---- Header: name + today's context, streak chip on real activity ----
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(CoachCopy.greetingTitle(name),
                        style: AppTextStyles.display
                            .copyWith(fontSize: 28, height: 1.1)),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (doneToday) ...[
                          Icon(Icons.check_circle_rounded,
                              size: 14, color: AppColors.success),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: Text(
                            doneToday
                                ? 'Session complete'
                                : CoachCopy.greetingSub(profile, plan.plan),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.body.copyWith(
                                color: doneToday
                                    ? AppColors.success
                                    : AppColors.textSecondary,
                                fontSize: 14.5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              // A "🔥 0" chip reads as failure: only celebrate real activity.
              if (plan.currentStreak > 0) ...[
                const SizedBox(width: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      const Text('🔥', style: TextStyle(fontSize: 14)),
                      const SizedBox(width: 5),
                      Text('${plan.currentStreak}',
                          style: AppTextStyles.label
                              .copyWith(color: AppColors.warning)),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 24),

          // ---- Program timeline ----
          if (plan.program.isEmpty)
            _NoPlan()
          else ...[
            _ProgramHeader(
                title: plan.programTitle,
                subtitle: plan.plan?.splitName ?? 'Personalized plan'),
            const SizedBox(height: 18),
            for (final stage in plan.program)
              _StageBlock(stage: stage, info: timeline),
          ],
        ],
      ),
    );
  }
}

/// What the timeline needs beyond each [ProgramDay]'s own status.
class _TimelineInfo {
  const _TimelineInfo({
    required this.loggedDays,
    required this.currentDay,
    required this.activeIsToday,
  });

  /// Done days with a real workout record (see [HomeTab.build]).
  final Set<int> loggedDays;
  final int currentDay;
  final bool activeIsToday;

  bool isLogged(ProgramDay d) =>
      d.status == DayStatus.done && loggedDays.contains(d.day);

  /// A past training day the provider marks done with no workout logged.
  bool isSkipped(ProgramDay d) =>
      d.status == DayStatus.done && !loggedDays.contains(d.day);

  /// Days that sit behind the collapsed summary: finished or skipped
  /// training days, and rest days already behind us.
  bool isPast(ProgramDay d) =>
      d.status == DayStatus.done || (d.isRest && d.day < currentDay);
}

class _NoPlan extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 60),
      child: Column(
        children: [
          Icon(Icons.event_note_rounded,
              size: 44, color: AppColors.textTertiary),
          const SizedBox(height: 12),
          Text('Your plan is being prepared',
              style: AppTextStyles.title, textAlign: TextAlign.center),
        ],
      ),
    );
  }
}

/// Big program title + a tune/settings glyph, like the reference header.
class _ProgramHeader extends StatelessWidget {
  const _ProgramHeader({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final parts = title.split(' ');
    final lead = parts.first; // "28-Day"
    final rest = parts.skip(1).join(' ').toUpperCase();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(lead.toUpperCase(),
                  style: AppTextStyles.caption.copyWith(
                      color: AppColors.textTertiary,
                      letterSpacing: 1.2,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(rest,
                  style: AppTextStyles.display
                      .copyWith(fontSize: 26, height: 1.05)),
              const SizedBox(height: 4),
              Text(subtitle,
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.accent)),
            ],
          ),
        ),
        Semantics(
          button: true,
          label: 'Edit preferences',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const EditPreferencesScreen()),
            ),
            // 44x44 hit area around the 36pt visual chip.
            child: SizedBox(
              width: 44,
              height: 44,
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.tune_rounded,
                      color: AppColors.textSecondary, size: 20),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// "Stage N: Name" header + its day tiles. Past days collapse behind a
/// tappable summary so the active day sits near the top.
class _StageBlock extends StatefulWidget {
  const _StageBlock({required this.stage, required this.info});
  final ProgramStage stage;
  final _TimelineInfo info;

  @override
  State<_StageBlock> createState() => _StageBlockState();
}

class _StageBlockState extends State<_StageBlock> {
  bool _showPast = false;

  @override
  Widget build(BuildContext context) {
    final stage = widget.stage;
    final info = widget.info;
    final past = stage.days.where(info.isPast).toList();
    final open = stage.days.where((d) => !info.isPast(d)).toList();
    final completed = past.where(info.isLogged).length;
    final skipped = past.where(info.isSkipped).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 14),
          child: Row(
            children: [
              Expanded(
                child: Text('Stage ${stage.index + 1}: ${stage.name}',
                    style: AppTextStyles.title.copyWith(fontSize: 17)),
              ),
              const SizedBox(width: 10),
              // Completed training days out of training days (rest excluded).
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: AppColors.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text('$completed/${stage.total}',
                    style: AppTextStyles.caption.copyWith(
                        color: AppColors.accent, fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        if (past.isNotEmpty) ...[
          _PastToggle(
            completed: completed,
            skipped: skipped,
            expanded: _showPast,
            onTap: () => setState(() => _showPast = !_showPast),
          ),
          if (_showPast)
            for (final d in past) _DayRow(day: d, info: info),
        ],
        for (final d in open) _DayRow(day: d, info: info),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// Collapsed "N days completed" strip on the timeline rail. Counts only
/// training days with a logged workout; rest days are never counted.
class _PastToggle extends StatelessWidget {
  const _PastToggle({
    required this.completed,
    required this.skipped,
    required this.expanded,
    required this.onTap,
  });
  final int completed;
  final int skipped;
  final bool expanded;
  final VoidCallback onTap;

  String get _summary {
    final parts = <String>[
      if (completed > 0)
        '$completed ${completed == 1 ? 'day' : 'days'} completed',
      if (skipped > 0) '$skipped skipped',
    ];
    return parts.isEmpty ? 'Earlier days' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: 22,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: Align(
                    alignment: Alignment.center,
                    child: Container(width: 2, color: AppColors.border),
                  ),
                ),
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.accent.withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: GlassSurface(
                  radius: 16,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  child: Row(
                    children: [
                      Icon(
                          completed > 0
                              ? Icons.check_circle_rounded
                              : Icons.history_rounded,
                          size: 18,
                          color: completed > 0
                              ? AppColors.accent
                              : AppColors.textTertiary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(_summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.label
                                .copyWith(color: AppColors.textSecondary)),
                      ),
                      Icon(
                          expanded
                              ? Icons.expand_less_rounded
                              : Icons.expand_more_rounded,
                          color: AppColors.textTertiary),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One timeline row: a rail (dot + connecting line) on the left, day card right.
class _DayRow extends StatelessWidget {
  const _DayRow({required this.day, required this.info});
  final ProgramDay day;
  final _TimelineInfo info;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _Rail(
            status: day.status,
            logged: info.isLogged(day),
            compact: day.isRest,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: day.isRest ? 10 : 12),
              child: day.isRest
                  ? _RestDayCard(day: day)
                  : _DayCard(day: day, info: info),
            ),
          ),
        ],
      ),
    );
  }
}

class _Rail extends StatelessWidget {
  const _Rail({
    required this.status,
    required this.logged,
    required this.compact,
  });
  final DayStatus status;

  /// A done day with a real workout record (filled dot + check). A skipped
  /// day keeps a hollow dot so it never reads as completed.
  final bool logged;

  /// Rest rows are shorter, so their dot sits higher.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final active = status == DayStatus.active;
    final rest = status == DayStatus.rest;
    final filled = active || logged;
    final dotColor = filled
        ? AppColors.accent
        : AppColors.textTertiary.withValues(alpha: rest ? 0.35 : 0.5);
    final size = active ? 18.0 : (rest ? 10.0 : 14.0);
    return SizedBox(
      width: 22,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          Positioned.fill(
            child: Align(
              alignment: Alignment.center,
              child: Container(width: 2, color: AppColors.border),
            ),
          ),
          Padding(
            padding: EdgeInsets.only(top: compact ? 20 : 30),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: filled ? dotColor : AppColors.background,
                border: Border.all(color: dotColor, width: 2),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color: AppColors.accent.withValues(alpha: 0.5),
                          blurRadius: 8,
                        )
                      ]
                    : null,
              ),
              child: logged
                  ? const Icon(Icons.check, size: 9, color: Colors.white)
                  : null,
            ),
          ),
        ],
      ),
    );
  }
}

void _openSession(BuildContext context, PlannedSession s) {
  Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => WorkoutDetailScreen(workout: s.asWorkout())));
}

/// A scheduled day off: calm, compact and muted. Still tappable, because the
/// day carries an optional light recovery session.
class _RestDayCard extends StatelessWidget {
  const _RestDayCard({required this.day});
  final ProgramDay day;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Day ${day.day}, rest day. Optional light recovery stretches.',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openSession(context, day.session),
        child: GlassSurface(
          radius: 16,
          shadow: false,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: AppColors.surfaceElevated,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.bedtime_rounded,
                    size: 17, color: AppColors.textTertiary),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Rest day',
                        style: AppTextStyles.label
                            .copyWith(color: AppColors.textSecondary)),
                    const SizedBox(height: 2),
                    Text('Optional: light recovery stretches',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption.copyWith(
                            color: AppColors.textTertiary, fontSize: 12)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Text('Day ${day.day}',
                  style: AppTextStyles.caption.copyWith(
                      color: AppColors.textTertiary,
                      fontWeight: FontWeight.w600)),
              Icon(Icons.chevron_right_rounded,
                  size: 18, color: AppColors.textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// The day card. Active = vivid accent card with Start Now; others = glass
/// card with a thumbnail + duration/calories.
class _DayCard extends StatelessWidget {
  const _DayCard({required this.day, required this.info});
  final ProgramDay day;
  final _TimelineInfo info;

  @override
  Widget build(BuildContext context) {
    final s = day.session;
    const grads = AppColors.dayTileGradients;
    final grad = grads[(day.day - 1) % grads.length];
    final active = day.status == DayStatus.active;
    final upcoming = day.status == DayStatus.upcoming;
    final skipped = info.isSkipped(day);

    if (active) {
      return GestureDetector(
        onTap: () => _openSession(context, s),
        child: Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                AppColors.accentGradient.colors.first.withValues(alpha: 0.8),
                AppColors.accentNavy.withValues(alpha: 0.9),
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(22),
            border:
                Border.all(color: Colors.white.withValues(alpha: 0.4), width: 1),
            boxShadow: [
              BoxShadow(
                color: AppColors.accent.withValues(alpha: 0.32),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(info.activeIsToday ? 'TODAY' : 'NEXT UP',
                        style: AppTextStyles.caption.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            fontSize: 10)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text('Day ${day.day}',
                  style: AppTextStyles.display
                      .copyWith(color: Colors.white, fontSize: 34)),
              Text(s.title,
                  style: AppTextStyles.body
                      .copyWith(color: Colors.white70, fontSize: 13)),
              const SizedBox(height: 12),
              Row(
                children: [
                  _chip(Icons.schedule_rounded, '${s.estMinutes} mins'),
                  const SizedBox(width: 8),
                  _chip(Icons.local_fire_department_rounded,
                      '${s.estCalories} kcal'),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.play_arrow_rounded,
                        color: AppColors.accent, size: 20),
                    const SizedBox(width: 6),
                    Text('Start Now',
                        style: AppTextStyles.button
                            .copyWith(color: AppColors.accent)),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    // Done / upcoming compact row. Keep upcoming near-solid: the glass card is
    // already translucent, so stacking heavy Opacity made rows look disabled.
    // A skipped day is dimmed and says so, rather than passing as completed.
    return Opacity(
      opacity: upcoming ? 0.9 : (skipped ? 0.75 : 1),
      child: GestureDetector(
        onTap: () => _openSession(context, s),
        child: GlassSurface(
          radius: 18,
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Day ${day.day}',
                        style: AppTextStyles.heading.copyWith(fontSize: 22)),
                    const SizedBox(height: 4),
                    Text(
                        skipped
                            ? 'Skipped · no workout logged'
                            : '${s.estMinutes} mins   |   ${s.estCalories} kcal',
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 76,
                height: 60,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                      colors: grad,
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(s.category.icon, color: Colors.white, size: 26),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: Colors.white),
          const SizedBox(width: 5),
          Text(label,
              style: AppTextStyles.caption
                  .copyWith(color: Colors.white, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
