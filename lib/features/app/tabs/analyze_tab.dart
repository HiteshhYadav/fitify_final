import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_text_styles.dart';
import '../../../core/theme/score_colors.dart';
import '../../../core/widgets/glass.dart';
import '../../../data/models/analysis.dart';
import '../providers/analysis_provider.dart';
import '../screens/analysis_report_screen.dart';
import '../screens/emg_screen.dart';
import '../widgets/app_widgets.dart';

class AnalyzeTab extends StatefulWidget {
  const AnalyzeTab({super.key});

  @override
  State<AnalyzeTab> createState() => _AnalyzeTabState();
}

class _AnalyzeTabState extends State<AnalyzeTab> {
  String? _fileName;
  String? _videoPath; // real file path, sent to the analysis backend later

  void _setPicked(String? path) {
    if (path == null) return;
    setState(() {
      _videoPath = path;
      _fileName = path.split(RegExp(r'[/\\]')).last;
    });
  }

  Future<void> _showUploadOptions({String? hint}) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _UploadSheet(hint: hint),
    );
    if (choice == null || !mounted) return;
    try {
      switch (choice) {
        case 'photos':
          final x = await ImagePicker().pickVideo(source: ImageSource.gallery);
          _setPicked(x?.path);
        case 'record':
          final x = await ImagePicker().pickVideo(
              source: ImageSource.camera,
              maxDuration: const Duration(seconds: 60));
          _setPicked(x?.path);
        case 'files':
          final res = await FilePicker.pickFiles(type: FileType.video);
          _setPicked(res?.files.single.path);
      }
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Couldn't open that. Check that Fitify can use your "
            'photos and camera in Settings, then try again.'),
        behavior: SnackBarBehavior.floating,
      ));
    }
  }

  Future<void> _runAnalysis() async {
    final provider = context.read<AnalysisProvider>();
    final navigator = Navigator.of(context);
    // Keep a handle on this exact route so closing it can never pop anything
    // else, and block Android back while the analysis runs.
    final processing = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (_) => PopScope(
        canPop: false,
        child: _ProcessingDialog(stage: provider.stage),
      ),
    );
    navigator.push(processing);
    final report = await provider.submit(
      fileName: _fileName ?? 'clip.mp4',
      videoPath: _videoPath,
    );
    if (processing.isActive) navigator.removeRoute(processing);
    if (!mounted) return;

    if (report == null) {
      // No fake numbers: tell the user what happened and how to fix it.
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              Icon(Icons.cloud_off_rounded, color: AppColors.warning),
              const SizedBox(width: 10),
              Expanded(
                  child: Text('Analysis unavailable',
                      style: AppTextStyles.title.copyWith(fontSize: 17))),
            ],
          ),
          content: Text(
            provider.failure ??
                "Can't reach the Fitify analysis server. Make sure it is "
                    'running, then try again.',
            style: AppTextStyles.body.copyWith(fontSize: 14),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text('OK',
                  style:
                      AppTextStyles.label.copyWith(color: AppColors.accent)),
            ),
          ],
        ),
      );
      return; // keep the picked video so the user can just retry
    }

    setState(() {
      _fileName = null;
      _videoPath = null;
    });
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => AnalysisReportScreen(report: report)));
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AnalysisProvider>();
    final history = provider.reports;

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 120),
        children: [
          Text('Analyze', style: AppTextStyles.display.copyWith(fontSize: 28)),
          const SizedBox(height: 4),
          Text('Upload a recorded set for an AI form breakdown.',
              style:
                  AppTextStyles.body.copyWith(color: AppColors.textSecondary)),
          const SizedBox(height: 18),

          // Upload + Analyze (primary action, top)
          GestureDetector(
            onTap: _showUploadOptions,
            child: DottedUploadBox(hasVideo: _videoPath != null),
          ),
          const SizedBox(height: 14),
          GradientButton(
            label: 'Analyze Video',
            icon: Icons.auto_awesome_rounded,
            onPressed: _videoPath == null ? null : _runAnalysis,
          ),
          const SizedBox(height: 8),
          Center(
            child: Text('AI auto-detects the exercise and counts your reps.',
                style: AppTextStyles.caption
                    .copyWith(color: AppColors.textTertiary, fontSize: 12)),
          ),
          const SizedBox(height: 26),

          // Supported exercises (compact horizontal strip)
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text('Supported Exercises', style: AppTextStyles.heading),
              const Spacer(),
              Text('${AnalyzableExercise.values.length}',
                  style: AppTextStyles.label
                      .copyWith(color: AppColors.textTertiary)),
            ],
          ),
          const SizedBox(height: 12),
          // The model detects the exercise itself, so a tap does not "select"
          // one: it opens the picker and says so plainly.
          _ExerciseStrip(
            onTap: (ex) => _showUploadOptions(
              hint: 'Fitify detects the exercise from your clip, so just '
                  'upload your ${ex.label.toLowerCase()} set.',
            ),
          ),
          const SizedBox(height: 26),

          // EMG muscle monitoring (live sensor sessions).
          Text('Muscle Monitoring', style: AppTextStyles.heading),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () => Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => const EmgScreen())),
            child: const _EmgTeaser(),
          ),
          const SizedBox(height: 28),

          // History.
          Row(
            children: [
              Text('Previous Reports', style: AppTextStyles.heading),
              const Spacer(),
              Text('${provider.completed.length}',
                  style: AppTextStyles.label
                      .copyWith(color: AppColors.textTertiary)),
            ],
          ),
          const SizedBox(height: 12),
          if (history.isEmpty)
            Text('No analyses yet. Upload your first clip above.',
                style: AppTextStyles.body
                    .copyWith(color: AppColors.textTertiary))
          else
            for (final r in history)
              _HistoryRow(
                report: r,
                personalBest: r.status != AnalysisStatus.processing &&
                    provider.isPersonalBest(r),
              ),
        ],
      ),
    );
  }
}

// Exercise dropdown removed: ML auto-classifies the exercise from the video.

class _UploadSheet extends StatelessWidget {
  const _UploadSheet({this.hint});
  final String? hint;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: GlassSurface(
          radius: 26,
          opacity: AppColors.isDark ? 0.16 : 0.85,
          padding: const EdgeInsets.fromLTRB(8, 14, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.textTertiary.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Add a video',
                      style: AppTextStyles.title.copyWith(fontSize: 16)),
                ),
              ),
              if (hint != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(hint!,
                        style: AppTextStyles.caption
                            .copyWith(color: AppColors.textSecondary)),
                  ),
                ),
              const SizedBox(height: 8),
              _SheetOption(
                  icon: Icons.photo_library_rounded,
                  title: 'Choose from Photos',
                  subtitle: 'Pick an existing video',
                  onTap: () => Navigator.pop(context, 'photos')),
              _SheetOption(
                  icon: Icons.folder_rounded,
                  title: 'Choose from Files',
                  subtitle: 'Browse the Files app',
                  onTap: () => Navigator.pop(context, 'files')),
              _SheetOption(
                  icon: Icons.videocam_rounded,
                  title: 'Record a set',
                  subtitle: 'Up to 60 seconds',
                  onTap: () => Navigator.pop(context, 'record')),
            ],
          ),
        ),
      ),
    );
  }
}

class _SheetOption extends StatelessWidget {
  const _SheetOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 11),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AppColors.accentMuted,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(icon, color: AppColors.accent),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: AppTextStyles.title.copyWith(fontSize: 15.5)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textTertiary)),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: AppColors.textTertiary),
          ],
        ),
      ),
    );
  }
}

class DottedUploadBox extends StatelessWidget {
  const DottedUploadBox({super.key, required this.hasVideo});
  final bool hasVideo;

  @override
  Widget build(BuildContext context) {
    return LiquidPanel(
      radius: 20,
      tint: hasVideo ? AppColors.accentSoft : null,
      padding: EdgeInsets.zero,
      child: SizedBox(
        height: 140,
        width: double.infinity,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: hasVideo ? 0.2 : 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                hasVideo ? Icons.check_circle_rounded : Icons.cloud_upload_outlined,
                size: 32,
                color: AppColors.accent,
              ),
            ),
            const SizedBox(height: 10),
            Text(
              hasVideo ? 'Video ready' : 'Tap to upload a video',
              style: AppTextStyles.title.copyWith(fontSize: 15),
            ),
            const SizedBox(height: 3),
            Text(
              hasVideo ? 'Ready to analyze: tap Analyze below' : 'MP4 · up to 60 seconds',
              style: AppTextStyles.caption.copyWith(color: AppColors.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact, horizontally-scrolling strip of the moves the model recognises.
/// Replaces the old boxy grid: no awkward vertical gaps, Apple-Fitness feel.
class _ExerciseStrip extends StatelessWidget {
  const _ExerciseStrip({required this.onTap});
  final void Function(AnalyzableExercise) onTap;

  @override
  Widget build(BuildContext context) {
    const exercises = AnalyzableExercise.values;
    return SizedBox(
      height: 104,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.zero,
        clipBehavior: Clip.none,
        itemCount: exercises.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) {
          final ex = exercises[i];
          return GestureDetector(
            onTap: () => onTap(ex),
            child: Container(
              width: 88,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              decoration: BoxDecoration(
                color: AppColors.surfaceElevated,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: AppColors.surfaceHighlight.withValues(alpha: 0.6),
                ),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                    ),
                    child: Center(
                      child: Image.asset(
                        ex.imagePath,
                        width: 28,
                        height: 28,
                        colorBlendMode: BlendMode.darken,
                        errorBuilder: (c, e, s) => Icon(ex.icon, color: AppColors.accent, size: 22),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    ex.label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption.copyWith(
                      fontSize: 10.5,
                      height: 1.1,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _EmgTeaser extends StatelessWidget {
  const _EmgTeaser();
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 18, 22),
      decoration: BoxDecoration(
        gradient: AppColors.accentGradient,
        borderRadius: BorderRadius.circular(24),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.40), width: 1),
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withValues(alpha: 0.28),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.sensors_rounded,
                color: Colors.white, size: 28),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Start a muscle session',
                    style: AppTextStyles.title
                        .copyWith(color: Colors.white, fontSize: 18)),
                const SizedBox(height: 4),
                Text('Live effort, reps and fatigue from your sensor',
                    style: AppTextStyles.caption
                        .copyWith(color: Colors.white.withValues(alpha: 0.82))),
              ],
            ),
          ),
          const Icon(Icons.chevron_right_rounded, color: Colors.white),
        ],
      ),
    );
  }
}

class _HistoryRow extends StatelessWidget {
  const _HistoryRow({required this.report, this.personalBest = false});
  final AnalysisReport report;
  final bool personalBest;

  @override
  Widget build(BuildContext context) {
    final processing = report.status == AnalysisStatus.processing;
    return GestureDetector(
      onTap: processing
          ? null
          : () => Navigator.of(context).push(MaterialPageRoute(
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
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Center(
                child: Image.asset(
                  report.exercise.imagePath,
                  width: 28,
                  height: 28,
                  colorBlendMode: BlendMode.darken,
                  errorBuilder: (c, e, s) => Icon(report.exercise.icon, color: AppColors.accent),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(report.exercise.label,
                      style: AppTextStyles.title.copyWith(fontSize: 15.5)),
                  const SizedBox(height: 2),
                  Text(processing ? 'Processing…' : _ago(report.createdAt),
                      style: AppTextStyles.caption
                          .copyWith(color: AppColors.textTertiary)),
                ],
              ),
            ),
            if (processing)
              const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2))
            else ...[
              if (personalBest) ...[
                Tooltip(
                  message: 'Personal best',
                  child: Icon(Icons.emoji_events_rounded,
                      size: 18,
                      color: AppColors.accent,
                      semanticLabel: 'Personal best'),
                ),
                const SizedBox(width: 8),
              ],
              Text('${report.overallScore}',
                  style: AppTextStyles.statValue
                      .copyWith(color: scoreColor(report.overallScore))),
            ],
          ],
          ),
        ),
      ),
    );
  }

  String _ago(DateTime d) {
    final diff = DateTime.now().difference(d);
    if (diff.inDays > 0) return '${diff.inDays}d ago';
    if (diff.inHours > 0) return '${diff.inHours}h ago';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
    return 'Just now';
  }
}

class _ProcessingDialog extends StatelessWidget {
  const _ProcessingDialog({required this.stage});
  final ValueListenable<String> stage;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
                width: 46,
                height: 46,
                child: CircularProgressIndicator(strokeWidth: 3)),
            const SizedBox(height: 20),
            Text('Analyzing your form', style: AppTextStyles.title),
            const SizedBox(height: 6),
            ValueListenableBuilder<String>(
              valueListenable: stage,
              builder: (_, text, _) => Text(text,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.caption
                      .copyWith(color: AppColors.textTertiary)),
            ),
          ],
        ),
      ),
    );
  }
}
