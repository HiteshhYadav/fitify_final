import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import 'emg_setup_screen.dart';

/// Muscle Monitoring home: the sensor (with a live signal line), then either a
/// short how-it-works guide (no sessions yet) or progress + session history.
class EmgScreen extends StatefulWidget {
  const EmgScreen({super.key});

  @override
  State<EmgScreen> createState() => _EmgScreenState();
}

const _axisFloor = 100.0; // counts: a relaxed muscle stays flat, not magnified
const _liveSeconds = 4;

class _EmgScreenState extends State<EmgScreen> {
  final _api = const EmgApi();
  Timer? _statusTimer;
  Timer? _signalTimer;
  EmgStatusCheck? _status; // null until the first answer
  // The live line updates every 250 ms; only the chart listens to it, so the
  // rest of the screen does not rebuild with it.
  final _signal = ValueNotifier<List<double>>(const []);
  bool _fetchingSignal = false;
  // The y-axis top (ADC counts). It only grows, in round steps, and shrinks
  // only when the signal has been far smaller for a whole window, so the line
  // does not rescale on every frame.
  final _axisTop = ValueNotifier<double>(_axisFloor);

  @override
  void initState() {
    super.initState();
    _refreshStatus();
    _statusTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => _refreshStatus(),
    );
    _signalTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _refreshSignal(),
    );
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _signalTimer?.cancel();
    _signal.dispose();
    _axisTop.dispose();
    super.dispose();
  }

  Future<void> _refreshStatus() async {
    final s = await _api.status();
    if (!mounted || s.sameAs(_status)) return;
    setState(() => _status = s);
    if (!s.connected) {
      _signal.value = const [];
      _axisTop.value = _axisFloor;
    }
  }

  Future<void> _refreshSignal() async {
    if (_fetchingSignal || !(_status?.connected ?? false)) return;
    _fetchingSignal = true;
    final env = await _api.liveSignal(seconds: _liveSeconds.toDouble());
    _fetchingSignal = false;
    if (!mounted) return;
    if (env.isNotEmpty) {
      final want = niceCeil(env.reduce(math.max) * 1.15, floor: _axisFloor);
      final top = _axisTop.value;
      if (want > top || want < top / 2) _axisTop.value = want;
    }
    _signal.value = env;
  }

  void _openSetup([EmgExercise? exercise]) => Navigator.of(
    context,
  ).push(slideFadeRoute(EmgSetupScreen(initial: exercise)));

  /// Exercise tiles only open setup when a session could actually start.
  void _onExerciseTap(EmgExercise exercise) {
    if (_status?.connected ?? false) {
      _openSetup(exercise);
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(
            _status?.link == EmgLink.serverUnreachable
                ? "Can't reach the Fitify server yet. Sessions start once it "
                      'is back.'
                : 'Connect your sensor first, then pick an exercise.',
          ),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final sessions = context.watch<EmgProvider>().sessions;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: AmbientBackground(
        child: SafeArea(
          bottom: false,
          child: ScrollConfiguration(
            behavior: const EmgScrollBehavior(),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 20,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text('Muscle Monitoring', style: AppTextStyles.display),
                const SizedBox(height: 6),
                Text(
                  'See how hard your muscle works, rep by rep.',
                  style: AppTextStyles.body.copyWith(
                    color: AppColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 22),
                _SensorHero(
                  status: _status,
                  signal: _signal,
                  axisTop: _axisTop,
                  onStart: _openSetup,
                ),
                const SizedBox(height: 28),
                if (sessions.isEmpty) ...[
                  const _HowItWorks(),
                  const SizedBox(height: 28),
                  _ExerciseStrip(onTap: _onExerciseTap),
                ] else ...[
                  _Progress(sessions: sessions),
                  const SizedBox(height: 28),
                  Row(
                    children: [
                      Text('Sessions', style: AppTextStyles.heading),
                      const Spacer(),
                      Text(
                        '${sessions.length}',
                        style: AppTextStyles.label.copyWith(
                          color: AppColors.textTertiary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (final s in sessions) _SessionRow(session: s),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SensorHero extends StatelessWidget {
  const _SensorHero({
    required this.status,
    required this.signal,
    required this.axisTop,
    required this.onStart,
  });

  final EmgStatusCheck? status;
  final ValueListenable<List<double>> signal;
  final ValueListenable<double> axisTop;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final connected = status?.connected ?? false;
    final checking = status == null;
    final unreachable = status?.link == EmgLink.serverUnreachable;
    final dot = checking
        ? AppColors.textTertiary
        : (connected ? AppColors.success : AppColors.warning);
    final title = checking
        ? 'Looking for your sensor'
        : connected
        ? 'Sensor connected'
        : (unreachable ? 'Server offline' : 'Sensor offline');
    final hint = checking
        ? 'Checking the connection'
        : unreachable
        ? "Can't reach the Fitify server"
        : 'Sensor not streaming: power it on and join the same Wi-Fi';
    final whyDisabled = checking
        ? 'Start unlocks once the sensor is found.'
        : unreachable
        ? 'Start unlocks once Fitify can reach its server.'
        : 'Start unlocks once the sensor is streaming.';

    return GlassSurface(
      radius: 28,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _PulseDot(color: dot, pulsing: connected),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: AppTextStyles.title)),
              if (connected && status?.device != null)
                Text(
                  status!.device!,
                  style: AppTextStyles.caption.copyWith(
                    color: AppColors.textTertiary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 72,
            child: ValueListenableBuilder<List<double>>(
              valueListenable: signal,
              builder: (context, values, offline) {
                if (!connected || values.length <= 1) return offline!;
                // Envelope counts: rest sits around 10-20, a flex in the
                // hundreds. The axis top is held steady by the screen (it
                // only steps in round numbers), so the line never rescales
                // under the user's hand.
                return Stack(
                  children: [
                    Positioned.fill(
                      child: ValueListenableBuilder<double>(
                        valueListenable: axisTop,
                        builder: (context, top, _) => EmgLineChart(
                          values: values,
                          minY: 0,
                          maxY: top,
                          height: 72,
                          liveDot: true,
                          windowLength: _liveSeconds * kEmgLiveEnvHz,
                        ),
                      ),
                    ),
                    Text(
                      'Live signal  ·  flex to test',
                      style: AppTextStyles.caption.copyWith(
                        fontSize: 11.5,
                        color: AppColors.textTertiary,
                      ),
                    ),
                  ],
                );
              },
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      checking
                          ? Icons.sensors_rounded
                          : Icons.sensors_off_rounded,
                      size: 18,
                      color: AppColors.textTertiary,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        hint,
                        style: AppTextStyles.caption.copyWith(
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          PrimaryButton(
            label: 'Start Session',
            icon: Icons.play_arrow_rounded,
            enabled: connected,
            onPressed: onStart,
          ),
          if (!connected) ...[
            const SizedBox(height: 8),
            Center(
              child: Text(
                whyDisabled,
                textAlign: TextAlign.center,
                style: AppTextStyles.caption.copyWith(
                  fontSize: 12,
                  color: AppColors.textTertiary,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// First-run guide: the three steps of a session, one line each.
class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  static const _steps = [
    (
      Icons.sensors_rounded,
      'Place the sensor',
      'On the muscle you train, reference on a bone.',
    ),
    (
      Icons.tune_rounded,
      'Calibrate in 10 s',
      'Relax for 5 s, then squeeze as hard as you can.',
    ),
    (
      Icons.insights_rounded,
      'Train and review',
      'Do your set for 30 to 90 s, then see your report.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('How it works', style: AppTextStyles.heading),
        const SizedBox(height: 12),
        GlassSurface(
          radius: 22,
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: Column(
            children: [
              for (var i = 0; i < _steps.length; i++) ...[
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: AppColors.accentSoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        _steps[i].$1,
                        size: 20,
                        color: AppColors.accent,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _steps[i].$2,
                            style: AppTextStyles.label.copyWith(
                              color: AppColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _steps[i].$3,
                            style: AppTextStyles.caption.copyWith(
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                if (i < _steps.length - 1)
                  Padding(
                    padding: const EdgeInsets.only(left: 52),
                    child: Divider(height: 22, color: AppColors.border),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// The 8 supported exercises; tapping one starts setup with it selected
/// (only while the sensor is connected).
class _ExerciseStrip extends StatelessWidget {
  const _ExerciseStrip({required this.onTap});
  final ValueChanged<EmgExercise> onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text('Works with', style: AppTextStyles.heading),
            const Spacer(),
            Text(
              '${EmgExercise.values.length}',
              style: AppTextStyles.label.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          height: 118,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            itemCount: EmgExercise.values.length,
            separatorBuilder: (_, _) => const SizedBox(width: 10),
            itemBuilder: (_, i) {
              final e = EmgExercise.values[i];
              return GestureDetector(
                onTap: () => onTap(e),
                child: GlassSurface(
                  radius: 20,
                  padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
                  child: SizedBox(
                    width: 84,
                    child: Column(
                      children: [
                        ClipOval(
                          child: Container(
                            width: 50,
                            height: 50,
                            color: Colors.white,
                            child: Image.asset(e.imagePath, fit: BoxFit.cover),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          e.shortLabel,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            color: AppColors.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          e.muscle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption.copyWith(
                            fontSize: 11,
                            color: AppColors.textTertiary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Totals across sessions, plus average effort per session over time.
class _Progress extends StatelessWidget {
  const _Progress({required this.sessions});
  final List<EmgSessionReport> sessions; // newest first

  @override
  Widget build(BuildContext context) {
    final best = sessions.map((s) => s.peak).reduce(math.max);
    final seconds = sessions.fold<int>(0, (a, s) => a + s.durationS);
    final trained = seconds >= 60
        ? '${(seconds / 60).toStringAsFixed(seconds % 60 == 0 ? 0 : 1)} min'
        : '$seconds s';
    final trend = [
      for (final s in sessions.take(10).toList().reversed) s.avgWorking,
    ];
    return GlassSurface(
      radius: 24,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: _MiniStat(
                  value: '${sessions.length}',
                  label: 'Sessions',
                ),
              ),
              Expanded(
                child: _MiniStat(
                  value: '${best.round()}%',
                  label: 'Best peak',
                  color: AppColors.accent,
                ),
              ),
              Expanded(
                child: _MiniStat(value: trained, label: 'Trained'),
              ),
            ],
          ),
          if (trend.length >= 2) ...[
            const SizedBox(height: 14),
            Text(
              'Average effort per session',
              style: AppTextStyles.caption.copyWith(
                color: AppColors.textTertiary,
              ),
            ),
            const SizedBox(height: 6),
            EmgLineChart(
              values: trend,
              minY: 0,
              maxY: 100,
              height: 64,
              liveDot: true,
            ),
          ],
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.value, required this.label, this.color});
  final String value;
  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: AppTextStyles.statValue.copyWith(
            fontSize: 28,
            height: 1.1,
            color: color,
          ),
        ),
        Text(
          label,
          style: AppTextStyles.caption.copyWith(color: AppColors.textTertiary),
        ),
      ],
    );
  }
}

/// Status dot that breathes while the sensor is streaming.
class _PulseDot extends StatefulWidget {
  const _PulseDot({required this.color, required this.pulsing});
  final Color color;
  final bool pulsing;

  @override
  State<_PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<_PulseDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 18,
      height: 18,
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Stack(
          alignment: Alignment.center,
          children: [
            if (widget.pulsing)
              Container(
                width: 10 + 8 * _c.value,
                height: 10 + 8 * _c.value,
                decoration: BoxDecoration(
                  color: widget.color.withValues(alpha: 0.25 * (1 - _c.value)),
                  shape: BoxShape.circle,
                ),
              ),
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: widget.color,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SessionRow extends StatelessWidget {
  const _SessionRow({required this.session});
  final EmgSessionReport session;

  @override
  Widget build(BuildContext context) {
    final ex = session.exercise;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GestureDetector(
        onTap: () => Navigator.of(
          context,
        ).push(slideFadeRoute(EmgReportScreen(sessionId: session.id))),
        child: GlassSurface(
          radius: 20,
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  width: 48,
                  height: 48,
                  color: Colors.white,
                  child: ex == null
                      ? Icon(Icons.sensors_rounded, color: AppColors.accent)
                      : Image.asset(ex.imagePath, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ex?.label ?? session.exerciseSlug,
                      style: AppTextStyles.title.copyWith(fontSize: 16),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${ex?.muscle ?? ''}  ·  ${formatSessionDate(session.createdAt)}',
                      style: AppTextStyles.caption.copyWith(
                        color: AppColors.textTertiary,
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${session.avgWorking.round()}%',
                    style: AppTextStyles.statValue.copyWith(fontSize: 26),
                  ),
                  Text(
                    'avg effort',
                    style: AppTextStyles.caption.copyWith(
                      color: AppColors.textTertiary,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
              const SizedBox(width: 4),
              Icon(
                Icons.chevron_right_rounded,
                color: AppColors.textTertiary,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
