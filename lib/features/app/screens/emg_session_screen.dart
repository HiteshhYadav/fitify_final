import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../../core/navigation/page_transitions.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/widgets/glass.dart';
import '../../../core/widgets/primary_button.dart';
import '../../../data/models/emg.dart';
import '../../../data/services/emg_api.dart';
import '../providers/emg_provider.dart';
import '../widgets/emg_charts.dart';
import 'emg_report_screen.dart';

/// A session: a short intro, then calibration (relax, squeeze), 3-2-1, the
/// timed recording, then straight into the report. The server owns the clock; this screen
/// polls it and draws whatever phase it is in.
class EmgSessionScreen extends StatefulWidget {
  const EmgSessionScreen({
    super.key,
    required this.exercise,
    required this.durationS,
  });

  final EmgExercise exercise;
  final int durationS;

  @override
  State<EmgSessionScreen> createState() => _EmgSessionScreenState();
}

class _EmgSessionScreenState extends State<EmgSessionScreen> {
  static const _pollEvery = Duration(milliseconds: 250);

  final _api = const EmgApi();
  String? _id;
  EmgLiveState? _state;
  String? _startError; // set when the session could not start
  Timer? _timer;
  bool _polling = false;
  bool _finished = false;
  bool _begun = false; // intro shown until the user taps Begin
  double _levelMax = 0; // loudest calibration signal so far, scales the meter

  @override
  void dispose() {
    _timer?.cancel();
    final id = _id;
    if (id != null && !_finished) _api.cancel(id);
    super.dispose();
  }

  Future<void> _start() async {
    setState(() {
      _begun = true;
      _startError = null;
      _state = null;
      _levelMax = 0;
    });
    final id = await _api.start(widget.exercise, widget.durationS);
    if (!mounted) return;
    if (id == null) {
      setState(() => _startError = 'offline');
      return;
    }
    _id = id;
    _timer?.cancel();
    _timer = Timer.periodic(_pollEvery, (_) => _poll());
  }

  Future<void> _poll() async {
    final id = _id;
    if (id == null || _polling || _finished) return;
    _polling = true;
    final next = await _api.poll(id);
    _polling = false;
    if (!mounted || next == null) return;
    if (next.phase != _state?.phase) HapticFeedback.mediumImpact();
    setState(() {
      _state = next;
      _levelMax = math.max(_levelMax, next.level);
    });

    if (next.phase == EmgPhase.failed) {
      _timer?.cancel();
    } else if (next.phase == EmgPhase.done && next.report != null) {
      _finished = true;
      _timer?.cancel();
      final report = next.report!;
      context.read<EmgProvider>().addFinished(report);
      Navigator.of(
        context,
      ).pushReplacement(fadeRoute(EmgReportScreen(sessionId: report.id)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final failed = _startError != null || s?.phase == EmgPhase.failed;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: AmbientBackground(
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, size: 24),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            widget.exercise.label,
                            style: AppTextStyles.title,
                          ),
                          Text(
                            _stepLabel(s),
                            style: AppTextStyles.caption.copyWith(
                              color: AppColors.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 48),
                  ],
                ),
                Expanded(
                  child: !_begun
                      ? _Intro(
                          exercise: widget.exercise,
                          durationS: widget.durationS,
                          onBegin: _start,
                        )
                      : failed
                      ? _Failure(
                          reason: _startError ?? s?.failure ?? 'lost',
                          muscle: widget.exercise.muscle,
                          onRetry: _start,
                        )
                      : _Live(
                          state: s,
                          exercise: widget.exercise,
                          levelMax: _levelMax,
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _stepLabel(EmgLiveState? s) => !_begun
      ? 'Before you start'
      : switch (s?.phase) {
          EmgPhase.relax || EmgPhase.squeeze => 'Step 1 of 2  ·  Calibrate',
          EmgPhase.ready || EmgPhase.recording => 'Step 2 of 2  ·  Record',
          _ => widget.exercise.muscle,
        };
}

class _Live extends StatelessWidget {
  const _Live({
    required this.state,
    required this.exercise,
    required this.levelMax,
  });

  final EmgLiveState? state;
  final EmgExercise exercise;
  final double levelMax;

  @override
  Widget build(BuildContext context) {
    final s = state;
    if (s == null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: AppColors.accent,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Connecting to your sensor',
              style: AppTextStyles.body.copyWith(
                color: AppColors.textSecondary,
              ),
            ),
          ],
        ),
      );
    }

    final recording = s.phase == EmgPhase.recording;
    final left = s.phaseLeft.ceil();
    final (Color ring, Widget center) = switch (s.phase) {
      EmgPhase.relax => (
        AppColors.textTertiary,
        _Prompt(big: '$left', title: 'Relax', sub: exercise.relaxCue),
      ),
      EmgPhase.squeeze => (
        AppColors.warning,
        _Prompt(big: '$left', title: 'Squeeze', sub: exercise.squeezeCue),
      ),
      EmgPhase.ready => (
        AppColors.accent,
        _Prompt(big: '$left', title: 'Get ready', sub: 'Start your set on go'),
      ),
      _ => (AppColors.accent, _EffortReadout(effort: s.effortNow)),
    };
    final calibrating =
        s.phase == EmgPhase.relax || s.phase == EmgPhase.squeeze;
    final progress = recording
        ? (s.phaseTotal <= 0 ? 0.0 : s.elapsed / s.phaseTotal)
        : s.phaseProgress;

    return Column(
      children: [
        const Spacer(),
        EffortRing(progress: progress, color: ring, child: center),
        const Spacer(),
        if (calibrating)
          _SignalMeter(
            level: s.level,
            max: levelMax,
            squeezing: s.phase == EmgPhase.squeeze,
          )
        else
          AnimatedOpacity(
            opacity: recording ? 1 : 0,
            duration: const Duration(milliseconds: 250),
            child: Column(
              children: [
                GlassSurface(
                  radius: 24,
                  padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
                  child: EmgLineChart(
                    values: s.trace,
                    minY: 0,
                    maxY: 100,
                    height: 120,
                    liveDot: true,
                    yLabel: (v) => '${v.round()}%',
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: _Stat(
                        value: exercise.kind == EmgKind.hold
                            ? '${s.elapsed.round()}s'
                            : '${s.contractions}',
                        label: exercise.kind == EmgKind.hold ? 'Held' : 'Reps',
                      ),
                    ),
                    Expanded(
                      child: _Stat(
                        value: _clock(s.phaseLeft),
                        label: 'Time left',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _clock(double seconds) {
    final s = seconds.ceil().clamp(0, 5999);
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }
}

class _Prompt extends StatelessWidget {
  const _Prompt({required this.big, required this.title, required this.sub});
  final String big;
  final String title;
  final String sub;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          big,
          style: AppTextStyles.statValue.copyWith(fontSize: 72, height: 1),
        ),
        const SizedBox(height: 6),
        Text(title, style: AppTextStyles.heading),
        const SizedBox(height: 2),
        SizedBox(
          width: 180,
          child: Text(
            sub,
            textAlign: TextAlign.center,
            maxLines: 2,
            style: AppTextStyles.caption.copyWith(
              color: AppColors.textSecondary,
            ),
          ),
        ),
      ],
    );
  }
}

class _EffortReadout extends StatelessWidget {
  const _EffortReadout({required this.effort});
  final double effort;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${effort.round()}',
              style: AppTextStyles.statValue.copyWith(fontSize: 80, height: 1),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 10, left: 2),
              child: Text(
                '%',
                style: AppTextStyles.statValue.copyWith(
                  fontSize: 30,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
        Text(
          'of your max',
          style: AppTextStyles.caption.copyWith(color: AppColors.textSecondary),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(value, style: AppTextStyles.statValue.copyWith(fontSize: 34)),
        Text(
          label,
          style: AppTextStyles.caption.copyWith(color: AppColors.textTertiary),
        ),
      ],
    );
  }
}

class _Failure extends StatelessWidget {
  const _Failure({
    required this.reason,
    required this.muscle,
    required this.onRetry,
  });
  final String reason;
  final String muscle;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String title, String body) = switch (reason) {
      'weak_squeeze' => (
        Icons.front_hand_rounded,
        'No strong squeeze',
        'Check the sensor sits on your ${muscle.toLowerCase()}, then squeeze as hard as you can.',
      ),
      'offline' => (
        Icons.sensors_off_rounded,
        'Sensor not connected',
        'Power the sensor and join the same Wi-Fi as the laptop.',
      ),
      _ => (
        Icons.sensors_off_rounded,
        'Sensor disconnected',
        'The signal stopped mid-session. Check power and Wi-Fi.',
      ),
    };
    return Column(
      children: [
        const Spacer(),
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: AppColors.accentSoft,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 34, color: AppColors.accent),
        ),
        const SizedBox(height: 18),
        Text(title, style: AppTextStyles.heading),
        const SizedBox(height: 8),
        Text(
          body,
          textAlign: TextAlign.center,
          style: AppTextStyles.body.copyWith(color: AppColors.textSecondary),
        ),
        const Spacer(),
        PrimaryButton(
          label: 'Try Again',
          icon: Icons.refresh_rounded,
          onPressed: onRetry,
        ),
      ],
    );
  }
}

/// Before calibration: what is about to happen and why, then Begin.
class _Intro extends StatelessWidget {
  const _Intro({
    required this.exercise,
    required this.durationS,
    required this.onBegin,
  });
  final EmgExercise exercise;
  final int durationS;
  final VoidCallback onBegin;

  @override
  Widget build(BuildContext context) {
    Widget step(int n, String title, String cue, Color color) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.14),
            shape: BoxShape.circle,
          ),
          child: Text('$n', style: AppTextStyles.label.copyWith(color: color)),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    title,
                    style: AppTextStyles.label.copyWith(
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '$kEmgCalibrationSeconds s',
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.textTertiary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                cue,
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    return Column(
      children: [
        const Spacer(),
        Container(
          width: 76,
          height: 76,
          decoration: BoxDecoration(
            color: AppColors.accentSoft,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.tune_rounded, size: 34, color: AppColors.accent),
        ),
        const SizedBox(height: 18),
        Text('Quick calibration', style: AppTextStyles.heading),
        const SizedBox(height: 6),
        Text(
          'We measure your ${exercise.muscle.toLowerCase()} at rest and at '
          'full effort, so every number becomes a % of your own max.',
          textAlign: TextAlign.center,
          style: AppTextStyles.body.copyWith(color: AppColors.textSecondary),
        ),
        const SizedBox(height: 22),
        GlassSurface(
          radius: 22,
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              step(1, 'Relax', exercise.relaxCue, AppColors.accent),
              Divider(height: 24, color: AppColors.border),
              step(2, 'Squeeze', exercise.squeezeCue, AppColors.warning),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Then 3, 2, 1 and your $durationS s set begins.',
          style: AppTextStyles.caption.copyWith(color: AppColors.textTertiary),
        ),
        const Spacer(),
        PrimaryButton(
          label: 'Begin',
          icon: Icons.play_arrow_rounded,
          onPressed: onBegin,
        ),
      ],
    );
  }
}

/// Live signal level during calibration, so the user sees the sensor react.
/// Scaled to the loudest moment so far (raw counts have no fixed scale yet).
class _SignalMeter extends StatelessWidget {
  const _SignalMeter({
    required this.level,
    required this.max,
    required this.squeezing,
  });
  final double level;
  final double max;
  final bool squeezing;

  @override
  Widget build(BuildContext context) {
    final fill = (level / math.max(max, 60)).clamp(0.0, 1.0);
    final color = squeezing ? AppColors.warning : AppColors.accent;
    return GlassSurface(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.graphic_eq_rounded, size: 18, color: color),
              const SizedBox(width: 8),
              Text(
                'Signal',
                style: AppTextStyles.label.copyWith(
                  color: AppColors.textPrimary,
                ),
              ),
              const Spacer(),
              Text(
                squeezing ? 'Should rise' : 'Should stay low',
                style: AppTextStyles.caption.copyWith(
                  color: AppColors.textTertiary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              children: [
                Container(
                  height: 12,
                  color: AppColors.surfaceHighlight.withValues(alpha: 0.7),
                ),
                TweenAnimationBuilder<double>(
                  tween: Tween(end: fill),
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOut,
                  builder: (_, v, _) => FractionallySizedBox(
                    widthFactor: v,
                    child: Container(height: 12, color: color),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
