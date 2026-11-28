import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/score_colors.dart';
import '../../../data/models/analysis.dart';
import '../providers/analysis_provider.dart';
import '../widgets/app_widgets.dart';
import '../widgets/charts.dart';

class AnalysisReportScreen extends StatelessWidget {
  const AnalysisReportScreen({super.key, required this.report});
  final AnalysisReport report;

  Future<void> _share(BuildContext context) async {
    final score = report.overallScore;
    final grade = _grade(score);
    final ex = report.exercise.label;
    final reps = report.repCount != null
        ? '${report.repCount} reps · '
        : (report.holdSeconds != null ? '${report.holdSeconds}s hold · ' : '');
    final text =
        'My Fitify form analysis: $ex, $score/100 ($grade)\n$reps'
        'Analyzed with the Fitify AI Coach.';
    try {
      final files = <XFile>[];
      final vp = report.videoPath;
      if (vp != null && File(vp).existsSync()) files.add(XFile(vp));
      await SharePlus.instance.share(
        ShareParams(
          text: text,
          subject: 'Fitify: $ex form analysis',
          files: files.isEmpty ? null : files,
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const Text(
              'Sharing is not available right now. Please try again.'),
          behavior: SnackBarBehavior.floating,
        ));
      }
    }
  }

  List<Widget> get _statBadges => [
        if (report.repCount != null)
          _StatBadge(icon: Icons.repeat_rounded, label: '${report.repCount} Reps'),
        if (report.holdSeconds != null)
          _StatBadge(
              icon: Icons.timer_outlined, label: '${report.holdSeconds}s Hold'),
        if (report.avgRom != null && report.avgRom! > 0)
          _StatBadge(
              icon: Icons.straighten_rounded,
              label: '${(report.avgRom! * 100).clamp(0, 100).round()}% ROM'),
        if (report.avgTempo != null && report.avgTempo! > 0)
          _StatBadge(
              icon: Icons.speed_rounded,
              label: '${report.avgTempo!.toStringAsFixed(1)}s tempo'),
        if (report.symmetry != null)
          _StatBadge(
              icon: Icons.compare_arrows_rounded,
              label: report.symmetry! <= 8
                  ? 'Balanced L/R'
                  : '${report.symmetry!.round()}° off L/R'),
      ];

  @override
  Widget build(BuildContext context) {
    final tone = scoreColor(report.overallScore);
    final analysis = context.watch<AnalysisProvider>();
    final isBest = analysis.isPersonalBest(report);
    final prevBest = isBest ? analysis.bestScoreBefore(report) : null;
    final hasSignal = report.angleSignal.length >= 2;
    final hasReps = report.romPerRep.isNotEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 60),
          children: [
            // ── HEADER ─────────────────────────────────────────────────────
            Row(
              children: [
                _RoundIconButton(
                  icon: Icons.arrow_back_ios_new_rounded,
                  color: AppColors.textSecondary,
                  onTap: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text('Analysis Report', style: AppTextStyles.heading),
                ),
                _RoundIconButton(
                  icon: Icons.ios_share_rounded,
                  color: AppColors.accent,
                  onTap: () => _share(context),
                ),
              ],
            ),
            const SizedBox(height: 20),

            // ── OVERLAY VIDEO (skeleton + reps + angle HUD) ────────────────
            if (report.overlayVideoPath != null || report.videoPath != null) ...[
              _VideoSection(
                overlayPath: report.overlayVideoPath,
                originalPath: report.videoPath,
                isNetwork: report.overlayIsNetwork &&
                    report.overlayVideoPath != null,
                repCount: report.repCount,
              ),
              const SizedBox(height: 22),
            ],

            // ── SCORE HERO ─────────────────────────────────────────────────
            DarkCard(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _DetectedBadge(
                    exercise: report.exercise,
                    confidence: report.confidence,
                  ),
                  const SizedBox(height: 6),
                  Text(_date(report.createdAt),
                      textAlign: TextAlign.center,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textTertiary)),
                  const SizedBox(height: 22),
                  RingProgress(
                    value: report.overallScore / 100,
                    size: 156,
                    stroke: 14,
                    color: tone,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text('${report.overallScore}',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.display.copyWith(
                                fontSize: 50,
                                height: 1.0,
                                color: tone)),
                        Text('/ 100',
                            textAlign: TextAlign.center,
                            style: AppTextStyles.caption.copyWith(
                                color: AppColors.textTertiary, fontSize: 12)),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                    decoration: BoxDecoration(
                      color: tone.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: tone.withValues(alpha: 0.25)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_gradeIcon(report.overallScore),
                            size: 14, color: tone),
                        const SizedBox(width: 6),
                        Text(_grade(report.overallScore),
                            style: AppTextStyles.label
                                .copyWith(color: tone, fontSize: 13)),
                      ],
                    ),
                  ),
                  // Only when there is a real earlier score to beat.
                  if (isBest && prevBest != null) ...[
                    const SizedBox(height: 10),
                    _PersonalBestChip(gain: report.overallScore - prevBest),
                  ],
                  if (_statBadges.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    // Equal-width 2-column grid so the left/right edges align and
                    // the block reads as cleanly centered (no ragged wrap).
                    LayoutBuilder(
                      builder: (context, c) {
                        const gap = 10.0;
                        final w = (c.maxWidth - gap) / 2;
                        return Wrap(
                          alignment: WrapAlignment.center,
                          spacing: gap,
                          runSpacing: gap,
                          children: [
                            for (final b in _statBadges)
                              SizedBox(width: w, child: b),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),

            // ── PERFORMANCE BREAKDOWN ──────────────────────────────────────
            if (report.metrics.isNotEmpty) ...[
              _SectionLabel(
                title: 'Performance Breakdown',
                subtitle: 'Scored across ${report.metrics.length} form dimensions',
                icon: Icons.analytics_rounded,
              ),
              const SizedBox(height: 14),
              _ChartCard(
                title: 'Form Radar',
                icon: Icons.radar_rounded,
                onExpand: () => _zoom(
                  context,
                  'Form Radar',
                  (w) => RadarChart(
                    labels: report.metrics.map((m) => m.label).toList(),
                    values: report.metrics.map((m) => m.score).toList(),
                    size: w,
                  ),
                ),
                child: LayoutBuilder(
                  builder: (context, c) => Center(
                    child: RadarChart(
                      labels: report.metrics.map((m) => m.label).toList(),
                      values: report.metrics.map((m) => m.score).toList(),
                      size: c.maxWidth - 36,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DarkCard(
                child: Column(
                  children: [
                    for (var i = 0; i < report.metrics.length; i++) ...[
                      _MetricBar(metric: report.metrics[i]),
                      if (i < report.metrics.length - 1)
                        Divider(
                            height: 24,
                            color: AppColors.border,
                            thickness: 0.5),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 24),
            ],

            // ── MOTION ANALYSIS (real per-clip data) ───────────────────────
            if (hasSignal || hasReps) ...[
              _SectionLabel(
                title: 'Motion Analysis',
                subtitle: 'Measured frame-by-frame from your clip',
                icon: Icons.show_chart_rounded,
              ),
              const SizedBox(height: 14),
              if (hasSignal)
                _ChartCard(
                  title: report.signalUnit == null
                      ? 'Joint Angle Over Time'
                      : '${_titleCase(report.signalUnit!)} Over Time',
                  icon: Icons.timeline_rounded,
                  onExpand: () => _zoom(
                    context,
                    'Angle Over Time',
                    (_) => SignalLineChart(
                        values: report.angleSignal, height: 240),
                  ),
                  child: SignalLineChart(
                      values: report.angleSignal, height: 150),
                ),
              if (hasSignal && hasReps) const SizedBox(height: 12),
              if (hasReps)
                _ChartCard(
                  title: 'Range of Motion per Rep',
                  icon: Icons.bar_chart_rounded,
                  onExpand: () => _zoom(
                    context,
                    'Range of Motion per Rep',
                    (_) => RepBarChart(
                        values: report.romPerRep,
                        suffix: '%',
                        thresholdColored: true,
                        height: 240),
                  ),
                  child: RepBarChart(
                      values: report.romPerRep,
                      suffix: '%',
                      thresholdColored: true,
                      height: 140),
                ),
              if (hasReps && report.tempoPerRep.isNotEmpty)
                const SizedBox(height: 12),
              if (report.tempoPerRep.isNotEmpty)
                _ChartCard(
                  title: 'Tempo per Rep',
                  icon: Icons.speed_rounded,
                  onExpand: () => _zoom(
                    context,
                    'Tempo per Rep (seconds)',
                    (_) => RepBarChart(
                        values: report.tempoPerRep,
                        suffix: 's',
                        color: AppColors.accent,
                        height: 240),
                  ),
                  child: RepBarChart(
                      values: report.tempoPerRep,
                      suffix: 's',
                      color: AppColors.accent,
                      height: 140),
                ),
              const SizedBox(height: 24),
            ],
          ],
        ),
      ),
    );
  }

  // Opens a chart at a larger size in a dialog.
  void _zoom(BuildContext context, String title,
      Widget Function(double width) builder) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.72),
      builder: (ctx) {
        final w = MediaQuery.of(ctx).size.width - 72;
        return Dialog(
          backgroundColor: AppColors.surface,
          insetPadding: const EdgeInsets.all(16),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: AppTextStyles.title.copyWith(fontSize: 16)),
                    ),
                    _RoundIconButton(
                      icon: Icons.close_rounded,
                      color: AppColors.textSecondary,
                      onTap: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SizedBox(width: w, child: Center(child: builder(w))),
              ],
            ),
          ),
        );
      },
    );
  }

  String _date(DateTime d) {
    const m = [
      'Jan','Feb','Mar','Apr','May','Jun',
      'Jul','Aug','Sep','Oct','Nov','Dec'
    ];
    return '${m[d.month - 1]} ${d.day}, ${d.year}';
  }

  // Bands line up with the colour rule: 60+ is green, so nothing green is
  // ever labelled "Needs work".
  String _grade(int s) {
    if (s >= 85) return 'Excellent form';
    if (s >= 70) return 'Good, minor tweaks';
    if (s >= 60) return 'Fair, room to improve';
    return 'Needs work';
  }

  IconData _gradeIcon(int s) {
    if (s >= 85) return Icons.emoji_events_rounded;
    if (s >= 70) return Icons.thumb_up_rounded;
    if (s >= 60) return Icons.trending_up_rounded;
    return Icons.fitness_center_rounded;
  }
}

String _titleCase(String s) => s
    .split(' ')
    .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
    .join(' ');

// ─────────────────────────────────────────────────────────────────────────────
// Small round icon button (header + dialogs)
// ─────────────────────────────────────────────────────────────────────────────
class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton(
      {required this.icon, required this.color, required this.onTap});
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // 44x44 tap target (Apple HIG minimum) around the 36px visual chip.
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 44,
        height: 44,
        child: Center(
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.surfaceElevated,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 16, color: color),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// AI-detected badge with confidence
// ─────────────────────────────────────────────────────────────────────────────
class _DetectedBadge extends StatelessWidget {
  const _DetectedBadge({required this.exercise, this.confidence});
  final AnalyzableExercise exercise;
  final double? confidence;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.auto_awesome_rounded, size: 13, color: AppColors.accent),
          const SizedBox(width: 5),
          Text('AI Detected · ',
              style: AppTextStyles.caption.copyWith(
                color: AppColors.accent,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              )),
          Icon(exercise.icon, size: 13, color: AppColors.accent),
          const SizedBox(width: 4),
          Flexible(
            child: Text(exercise.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.label
                    .copyWith(color: AppColors.accent, fontSize: 13)),
          ),
          if (confidence != null) ...[
            const SizedBox(width: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text('${(confidence! * 100).round()}%',
                  style: AppTextStyles.caption.copyWith(
                      color: AppColors.accent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700)),
            ),
          ],
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Chart card with a tap-to-expand affordance
// ─────────────────────────────────────────────────────────────────────────────
class _ChartCard extends StatelessWidget {
  const _ChartCard({
    required this.title,
    required this.icon,
    required this.child,
    this.onExpand,
  });
  final String title;
  final IconData icon;
  final Widget child;
  final VoidCallback? onExpand;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onExpand,
      child: DarkCard(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: AppColors.accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 14, color: AppColors.accent),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(title,
                      style: AppTextStyles.label.copyWith(
                          color: AppColors.textSecondary, fontSize: 13)),
                ),
                if (onExpand != null)
                  Icon(Icons.open_in_full_rounded,
                      size: 14,
                      color: AppColors.textTertiary.withValues(alpha: 0.8)),
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Video section: overlay (skeleton+reps+angle HUD) or original
// ─────────────────────────────────────────────────────────────────────────────
class _VideoSection extends StatelessWidget {
  const _VideoSection({
    this.overlayPath,
    this.originalPath,
    this.isNetwork = false,
    this.repCount,
  });
  final String? overlayPath;
  final String? originalPath;
  final bool isNetwork;
  final int? repCount;

  @override
  Widget build(BuildContext context) {
    final showOverlay = overlayPath != null;
    final path = overlayPath ?? originalPath;
    if (path == null) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _SectionLabel(
          title: showOverlay ? 'Skeleton Overlay' : 'Your Video',
          subtitle: showOverlay
              ? 'Live rep counter + joint-angle tracking'
              : 'Review your recorded set',
          icon: Icons.play_circle_outline_rounded,
        ),
        const SizedBox(height: 14),
        OverlayVideoPlayer(
          key: ValueKey(path),
          videoPath: path,
          isNetwork: showOverlay && isNetwork,
          repCount: repCount,
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Section label
// ─────────────────────────────────────────────────────────────────────────────
class _SectionLabel extends StatelessWidget {
  const _SectionLabel({
    required this.title,
    required this.subtitle,
    required this.icon,
  });
  final String title;
  final String subtitle;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, size: 16, color: AppColors.accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: AppTextStyles.title.copyWith(fontSize: 15.5)),
              const SizedBox(height: 1),
              Text(subtitle,
                  style: AppTextStyles.caption.copyWith(
                      color: AppColors.textTertiary, fontSize: 11)),
            ],
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Stat badge
// ─────────────────────────────────────────────────────────────────────────────
class _StatBadge extends StatelessWidget {
  const _StatBadge({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, color: AppColors.accent, size: 15),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.label
                    .copyWith(color: AppColors.accent, fontSize: 13)),
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Video player with rep counter overlay (file OR network URL)
// ─────────────────────────────────────────────────────────────────────────────
class OverlayVideoPlayer extends StatefulWidget {
  final String videoPath;
  final bool isNetwork;
  final int? repCount;
  const OverlayVideoPlayer({
    super.key,
    required this.videoPath,
    this.isNetwork = false,
    this.repCount,
  });

  @override
  State<OverlayVideoPlayer> createState() => _OverlayVideoPlayerState();
}

class _OverlayVideoPlayerState extends State<OverlayVideoPlayer> {
  late VideoPlayerController _controller;
  bool _hasController = false;
  bool _initialized = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (widget.isNetwork && !await _overlayReady()) {
      if (mounted) {
        setState(() => _error =
            'The skeleton video is not ready on the analysis server.');
      }
      return;
    }
    if (!mounted) return;
    _controller = widget.isNetwork
        ? VideoPlayerController.networkUrl(Uri.parse(widget.videoPath))
        : VideoPlayerController.file(File(widget.videoPath));
    _hasController = true;
    _controller.initialize().then((_) {
      if (!mounted) return;
      setState(() => _initialized = true);
      _controller.setLooping(true);
    }).catchError((Object error) {
      if (!mounted) return;
      setState(() => _error = error.toString());
    });
  }

  /// The server renders the overlay after the score, so a fresh report can
  /// open first. It answers 202 until the video is there.
  Future<bool> _overlayReady() async {
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (mounted && DateTime.now().isBefore(deadline)) {
      try {
        final res = await http
            .head(Uri.parse(widget.videoPath))
            .timeout(const Duration(seconds: 8));
        if (res.statusCode == 200) return true;
        if (res.statusCode != 202) return false;
      } catch (_) {
        // A network blip: keep waiting until the deadline.
      }
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    return false;
  }

  @override
  void dispose() {
    if (_hasController) _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Container(
        constraints: const BoxConstraints(minHeight: 200),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        decoration: BoxDecoration(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(20),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                color: AppColors.danger, size: 32),
            const SizedBox(height: 8),
            Text('Could not load video',
                style: AppTextStyles.label.copyWith(color: AppColors.danger)),
            const SizedBox(height: 6),
            Text(_error!,
                textAlign: TextAlign.center,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.textTertiary, fontSize: 12)),
          ],
        ),
      );
    }

    if (!_initialized) {
      return Container(
        height: 200,
        decoration: BoxDecoration(
          color: AppColors.surfaceElevated,
          borderRadius: BorderRadius.circular(20),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.2,
                color: AppColors.accent.withValues(alpha: 0.8),
              ),
            ),
            const SizedBox(height: 12),
            Text('Preparing your skeleton video',
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.textTertiary)),
          ],
        ),
      );
    }

    return Column(
      children: [
        GestureDetector(
          onTap: () => setState(() {
            _controller.value.isPlaying
                ? _controller.pause()
                : _controller.play();
          }),
          // Cap the height so a tall portrait clip never fills the screen.
          child: ConstrainedBox(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * 0.55),
            child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Stack(
              alignment: Alignment.center,
              children: [
                AspectRatio(
                  aspectRatio: _controller.value.aspectRatio,
                  child: VideoPlayer(_controller),
                ),
                if (widget.repCount != null)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: AppColors.accent.withValues(alpha: 0.4)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.repeat_rounded,
                              color: AppColors.accent, size: 14),
                          const SizedBox(width: 4),
                          Text('${widget.repCount} reps',
                              style: AppTextStyles.label.copyWith(
                                  color: Colors.white, fontSize: 13)),
                        ],
                      ),
                    ),
                  ),
                ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: _controller,
                  builder: (_, val, _) => AnimatedOpacity(
                    opacity: val.isPlaying ? 0 : 0.85,
                    duration: const Duration(milliseconds: 200),
                    child: Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.play_arrow_rounded,
                          color: Colors.white, size: 32),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ),
        ),
        const SizedBox(height: 10),
        ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: _controller,
          builder: (_, val, _) {
            final pos = val.position.inMilliseconds.toDouble();
            final dur = val.duration.inMilliseconds.toDouble();
            return Column(
              children: [
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                    activeTrackColor: AppColors.accent,
                    inactiveTrackColor: AppColors.surfaceHighlight,
                    thumbColor: AppColors.accent,
                    overlayColor: AppColors.accent.withValues(alpha: 0.15),
                  ),
                  child: Slider(
                    value: dur > 0 ? pos.clamp(0, dur) : 0,
                    min: 0,
                    max: dur > 0 ? dur : 1,
                    onChanged: (v) =>
                        _controller.seekTo(Duration(milliseconds: v.toInt())),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_fmt(val.position),
                          style: AppTextStyles.caption.copyWith(
                              color: AppColors.textTertiary, fontSize: 11)),
                      Text(_fmt(val.duration),
                          style: AppTextStyles.caption.copyWith(
                              color: AppColors.textTertiary, fontSize: 11)),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  String _fmt(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Metric bar row
// ─────────────────────────────────────────────────────────────────────────────
class _MetricBar extends StatelessWidget {
  const _MetricBar({required this.metric});
  final MetricScore metric;

  @override
  Widget build(BuildContext context) {
    final c = scoreColor(metric.score);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(metric.label,
                  style: AppTextStyles.label.copyWith(
                      color: AppColors.textPrimary, fontSize: 13.5)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: c.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text('${metric.score}',
                  style: AppTextStyles.label.copyWith(
                      color: c, fontSize: 12, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: metric.score / 100),
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeOut,
            builder: (_, v, _) => LinearProgressIndicator(
              value: v,
              minHeight: 8,
              backgroundColor: AppColors.surfaceHighlight,
              valueColor: AlwaysStoppedAnimation(c),
            ),
          ),
        ),
      ],
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Personal best chip (shown under the grade when this is the user's top score)
// ─────────────────────────────────────────────────────────────────────────────
class _PersonalBestChip extends StatelessWidget {
  const _PersonalBestChip({required this.gain});

  /// Points over the previous best score for this exercise.
  final int gain;

  @override
  Widget build(BuildContext context) {
    final c = AppColors.accent;
    final detail = gain > 0 ? '+$gain over your previous best' : null;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.emoji_events_rounded, size: 14, color: c),
          const SizedBox(width: 6),
          Flexible(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(
                    text: 'New personal best',
                    style: AppTextStyles.label
                        .copyWith(color: c, fontSize: 13)),
                if (detail != null)
                  TextSpan(
                      text: '  $detail',
                      style: AppTextStyles.caption.copyWith(
                          color: AppColors.textSecondary, fontSize: 12)),
              ]),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }
}
