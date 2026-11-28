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
  // About 3 s of silence (more with timeouts) before we call it lost, instead
  // of freezing on the last frame forever.
  static const _maxMissedPolls = 12;

  final _api = const EmgApi();
  String? _id;
  EmgLiveState? _state;
  String? _startError; // set when the session could not start
  Timer? _timer;
  bool _polling = false;
  bool _finished = false;
  bool _begun = false; // intro shown until the user taps Begin
  bool _starting = false; // guards Begin / Try Again against double taps
  bool _lost = false; // too many polls in a row failed
  int _missedPolls = 0;
  double _levelMax = 0; // loudest calibration signal so far, scales the meter
  // Live chart top (% of max). Starts at 100 and only steps up when a rep goes
  // past it, so the y-axis never moves while the user is working.
  double _traceTop = 100;
  DialogRoute<bool>? _confirmRoute; // the "End this session?" dialog, if open

  bool get _failed =>
      _startError != null || _lost || _state?.phase == EmgPhase.failed;

  /// Calibrating or recording: leaving now throws the session away.
  bool get _inProgress =>
      _begun && !_finished && !_failed && (_starting || _id != null);

  @override
  void dispose() {
    _timer?.cancel();
    final id = _id;
    if (id != null && !_finished) _api.cancel(id);
    super.dispose();
  }

  Future<void> _start() async {
    if (_starting) return;
    _timer?.cancel();
    final old = _id;
    if (old != null && !_finished) _api.cancel(old);
    _id = null;
    _starting = true;
    setState(() {
      _begun = true;
      _startError = null;
      _lost = false;
      _missedPolls = 0;
      _state = null;
      _levelMax = 0;
      _traceTop = 100;
    });
    final id = await _api.start(widget.exercise, widget.durationS);
    _starting = false;
    if (!mounted) {
      // The screen closed while we waited: don't leave a session running.
      if (id != null) _api.cancel(id);
      return;
    }
    if (id == null) {
      setState(() => _startError = 'offline');
      return;
    }
    setState(() => _id = id);
    _timer = Timer.periodic(_pollEvery, (_) => _poll());
  }

  Future<void> _poll() async {
    final id = _id;
    if (id == null || _polling || _finished || _lost) return;
    _polling = true;
    final next = await _api.poll(id);
    _polling = false;
    if (!mounted || id != _id) return;
    if (next == null) {
      if (++_missedPolls >= _maxMissedPolls) {
        _timer?.cancel();
        _api.cancel(id);
        _closeConfirm();
        setState(() => _lost = true);
      }
      return;
    }
    _missedPolls = 0;
    if (next.phase != _state?.phase) HapticFeedback.mediumImpact();
    setState(() {
      _state = next;
      _levelMax = math.max(_levelMax, next.level);
      if (next.trace.isNotEmpty) {
        final hi = next.trace.reduce(math.max);
        if (hi > _traceTop) _traceTop = (hi / 25).ceil() * 25.0;
      }
    });

    if (next.phase == EmgPhase.failed) {
      _timer?.cancel();
      _closeConfirm();
    } else if (next.phase == EmgPhase.done && next.report != null) {
      _finished = true;
      _timer?.cancel();
      // Close the exit dialog first so the report replaces THIS screen.
      _closeConfirm();
      final report = next.report!;
      context.read<EmgProvider>().addFinished(report);
      Navigator.of(
        context,
      ).pushReplacement(fadeRoute(EmgReportScreen(sessionId: report.id)));
    }
  }

  void _closeConfirm() {
    final r = _confirmRoute;
    if (r != null && r.isActive) Navigator.of(context).removeRoute(r);
    _confirmRoute = null;
  }

  /// Asked on the X button and on system back while a session is running.
  Future<void> _confirmExit() async {
    if (_confirmRoute != null) return;
    final nav = Navigator.of(context);
    final route = DialogRoute<bool>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: nav.context),
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'End this session?',
          style: AppTextStyles.title.copyWith(fontSize: 17),
        ),
        content: Text(
          'Your calibration and anything recorded so far will be lost.',
          style: AppTextStyles.body.copyWith(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Keep going',
              style: AppTextStyles.label.copyWith(color: AppColors.accent),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'End session',
              style: AppTextStyles.label.copyWith(color: AppColors.danger),
            ),
          ),
        ],
      ),
    );
    _confirmRoute = route;
    final leave = await nav.push(route);
    if (identical(_confirmRoute, route)) _confirmRoute = null;
    // Navigator.pop is not blocked by PopScope, so this always leaves.
    if (leave == true && mounted) nav.pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    final failed = _failed;
    return PopScope(
      canPop: !_inProgress,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmExit();
      },
      child: Scaffold(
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
                        tooltip: 'Close',
                        // maybePop goes through PopScope, so a running session
                        // asks before it is thrown away.
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_rounded, size: 24),
                      ),
                      Expanded(
                        child: Column(
                          children: [
                            Text(
                              widget.exercise.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyles.title,
                            ),
                            Text(
                              _stepLabel(s),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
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
                            reason:
                                _startError ??
                                (_lost ? 'connection' : s?.failure ?? 'lost'),
                            muscle: widget.exercise.muscle,
                            onRetry: _start,
                          )
                        : _Live(
                            state: s,
                            exercise: widget.exercise,
                            levelMax: _levelMax,
                            traceTop: _traceTop,
                          ),
                  ),
                ],
              ),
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
    required this.traceTop,
  });

  final EmgLiveState? state;
  final EmgExercise exercise;
  final double levelMax;
  final double traceTop;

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
    // Smaller ring on short phones so the chart and stats still fit.
    final ringSize = math.min(260.0, MediaQuery.sizeOf(context).height * 0.38);

    return _FillScroll(
      child: Column(
        children: [
          const Spacer(),
          const SizedBox(height: 8),
          EffortRing(
            progress: progress,
            color: ring,
            size: ringSize,
            child: Padding(
              padding: EdgeInsets.all(ringSize * 0.12),
              child: FittedBox(fit: BoxFit.scaleDown, child: center),
            ),
          ),
          const SizedBox(height: 16),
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
                      maxY: traceTop,
                      height: 120,
                      liveDot: true,
                      windowLength: s.traceWindowPoints,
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
                          label: exercise.kind == EmgKind.hold
                              ? 'Held'
                              : 'Reps',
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
      ),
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
      'connection' => (
        Icons.wifi_off_rounded,
        'Lost connection to the sensor',
        'Fitify stopped hearing from the sensor. Check its power and Wi-Fi, '
            'then try again.',
      ),
      _ => (
        Icons.sensors_off_rounded,
        'Sensor disconnected',
        'The signal stopped mid-session. Check power and Wi-Fi.',
      ),
    };
    return _FillScroll(
      child: Column(
        children: [
          const Spacer(),
          const SizedBox(height: 16),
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
          const SizedBox(height: 16),
          const Spacer(),
          PrimaryButton(
            label: 'Try Again',
            icon: Icons.refresh_rounded,
            onPressed: onRetry,
          ),
        ],
      ),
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

    return _FillScroll(
      child: Column(
        children: [
          const Spacer(),
          const SizedBox(height: 16),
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
            style: AppTextStyles.caption.copyWith(
              color: AppColors.textTertiary,
            ),
          ),
          const SizedBox(height: 16),
          const Spacer(),
          PrimaryButton(
            label: 'Begin',
            icon: Icons.play_arrow_rounded,
            onPressed: onBegin,
          ),
        ],
      ),
    );
  }
}

/// Fills the available height (so Spacers can centre things on tall phones)
/// but scrolls instead of overflowing on short phones or with large text.
class _FillScroll extends StatelessWidget {
  const _FillScroll({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) => SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: c.maxHeight),
          child: IntrinsicHeight(child: child),
        ),
      ),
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
