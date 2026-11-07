import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../data/models/analysis.dart';
import '../../../data/services/analysis_server_config.dart';
import '../../../data/services/firestore_service.dart';

/// Holds analysis reports + the upload→processing→report flow. UI awaits
/// [submit]: the clip is uploaded to the analysis server as a background job,
/// then polled until the score is ready. The skeleton overlay video finishes
/// after that; the report's player waits for it.
/// If the server is unreachable, [submit] returns null and the UI shows
/// "Analysis unavailable". There is no mock fallback.
class AnalysisProvider extends ChangeNotifier {
  AnalysisProvider({FirestoreService? firestore}) : _firestore = firestore;

  /// Longest the app waits for a result, upload included.
  static const _maxWait = Duration(minutes: 4);
  static const _pollEvery = Duration(seconds: 1);

  final FirestoreService? _firestore;
  final List<AnalysisReport> _reports = [];

  /// What the running analysis is doing, for the processing dialog.
  final ValueNotifier<String> stage = ValueNotifier('Uploading your clip');

  /// Why the last [submit] returned null, when the server said so.
  String? failure;

  @override
  void dispose() {
    stage.dispose();
    super.dispose();
  }

  List<AnalysisReport> get reports => List.unmodifiable(_reports);
  List<AnalysisReport> get completed =>
      _reports.where((r) => r.status == AnalysisStatus.complete).toList();

  /// Load this uid's saved reports (metrics + overlay-video reference).
  /// Called by AuthGate on sign-in so history follows the account.
  Future<void> loadForCurrentUser() async {
    _reports.clear();
    notifyListeners();
    final raw = await _firestore?.loadAnalysisReports() ?? const [];
    for (final j in raw) {
      try {
        _reports.add(AnalysisReport.fromJson(j));
      } catch (_) {
        // Skip a malformed doc rather than losing the whole history.
      }
    }
    notifyListeners();
  }

  /// Drop in-memory reports (sign-out) — the account keeps its cloud copy.
  void reset() {
    _reports.clear();
    notifyListeners();
  }

  /// Uploads [videoPath] to the analysis server for a real form breakdown.
  /// Returns null when the server is unreachable — the UI shows an honest
  /// error instead of fabricating numbers.
  Future<AnalysisReport?> submit({
    String fileName = 'workout.mp4',
    String? videoPath,
  }) async {
    if (videoPath == null) return null;
    failure = null;
    AnalysisReport? report;
    try {
      report = await _analyzeOnServer(videoPath);
    } catch (e, s) {
      debugPrint('Analysis server call failed: $e\n$s');
      return null;
    }
    if (report != null) {
      _reports.insert(0, report);
      notifyListeners();
      // Persist the finished report (metrics + overlay-video reference) before
      // returning, so a completed analysis always has its stored record.
      try {
        await _firestore?.saveAnalysisReport(report.id, report.toJson());
      } catch (e) {
        debugPrint('Saving analysis report failed: $e');
      }
    }
    return report;
  }

  // ── server call ─────────────────────────────────────────────────────────
  Future<AnalysisReport?> _analyzeOnServer(String videoPath) async {
    final deadline = DateTime.now().add(_maxWait);
    stage.value = 'Uploading your clip';
    final uri = Uri.parse('$kAnalysisServer/analyze');
    final req = http.MultipartRequest('POST', uri)
      ..headers.addAll(await serverHeaders())
      ..files.add(await http.MultipartFile.fromPath('video', videoPath));
    debugPrint('Uploading clip to $uri …');
    final streamed = await req.send().timeout(_maxWait);
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode != 202) {
      debugPrint('Server returned ${streamed.statusCode}');
      return null;
    }
    final jobId = (jsonDecode(body) as Map<String, dynamic>)['job_id'] as String;

    final jobUri = Uri.parse('$kAnalysisServer/analyze/$jobId');
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(_pollEvery);
      final http.Response res;
      try {
        res = await http
            .get(jobUri, headers: await serverHeaders())
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        continue; // a network blip: the job keeps running, just ask again
      }
      if (res.statusCode != 200) return null;
      final job = jsonDecode(res.body) as Map<String, dynamic>;
      switch (job['status']) {
        case 'done':
          return _reportFromJson(
              job['result'] as Map<String, dynamic>, videoPath);
        case 'failed':
          if (job['reason'] == 'unreadable') {
            failure = 'That clip could not be read. Try a different video.';
          }
          return null;
        default:
          stage.value = _stageLabel(job);
      }
    }
    return null;
  }

  String _stageLabel(Map<String, dynamic> job) => switch (job['stage']) {
        'queued' => 'Waiting for a free slot',
        'pose' =>
          'Tracking your movement ${(((job['progress'] as num?) ?? 0) * 100).round()}%',
        _ => 'Scoring your form',
      };

  AnalysisReport _reportFromJson(Map<String, dynamic> j, String videoPath) {
    final exercise = _matchExercise(j['exercise'] as String?);

    final metrics = <MetricScore>[
      for (final m in (j['metrics'] as List? ?? []))
        MetricScore(m['label'] as String, (m['score'] as num).round()),
    ];
    final issues = <DetectedIssue>[
      for (final i in (j['issues'] as List? ?? []))
        DetectedIssue(i['title'] as String, i['severity'] as String),
    ];
    final recommendations = <String>[
      for (final r in (j['recommendations'] as List? ?? [])) r as String,
    ];

    final overlayUrl = j['overlay_url'] as String?;
    final overlayFull =
        overlayUrl == null ? null : '$kAnalysisServer$overlayUrl';

    List<double> toDoubles(dynamic v) => [
          for (final e in (v as List? ?? []))
            if (e is num && e.toDouble().isFinite) e.toDouble(),
        ];
    double? finiteOrNull(num? n) =>
        (n != null && n.toDouble().isFinite) ? n.toDouble() : null;

    final kind = j['kind'] as String?;

    return AnalysisReport(
      id: 'r${DateTime.now().microsecondsSinceEpoch}',
      exercise: exercise,
      createdAt: DateTime.now(),
      status: AnalysisStatus.complete,
      overallScore: (j['form_score'] as num?)?.round() ?? 0,
      metrics: metrics,
      issues: issues,
      recommendations: recommendations,
      repCount: (j['rep_count'] as num?)?.round(),
      holdSeconds: (j['hold_seconds'] as num?)?.round(),
      overlayVideoPath: overlayFull,
      videoPath: videoPath,
      overlayIsNetwork: overlayFull != null,
      confidence: finiteOrNull(j['confidence'] as num?),
      avgRom: finiteOrNull(j['avg_rom'] as num?),
      avgTempo: finiteOrNull(j['avg_tempo'] as num?),
      symmetry: finiteOrNull(j['symmetry'] as num?),
      romPerRep: kind == 'rep' ? toDoubles(j['rom_pcts']) : const [],
      tempoPerRep: kind == 'rep' ? toDoubles(j['tempos']) : const [],
      angleSignal: toDoubles(j['signal']),
      signalUnit: j['unit'] as String?,
    );
  }

  AnalyzableExercise _matchExercise(String? slug) {
    if (slug == null) return AnalyzableExercise.squat;
    final norm = slug.toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
    for (final v in AnalyzableExercise.values) {
      if (v.slug.replaceAll(RegExp(r'[\s\-_]'), '') == norm) return v;
    }
    return AnalyzableExercise.squat;
  }
}
