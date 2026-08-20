import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../data/models/analysis.dart';
import '../../../data/repositories/analysis_repository.dart';
import '../../../data/services/firestore_service.dart';

/// Base URL of the local analysis server (scripts/analysis_server.py).
/// On the iOS simulator, 127.0.0.1 maps to the host Mac running the server.
const String kAnalysisServer = 'http://127.0.0.1:8000';

/// Holds analysis reports + the upload→processing→report flow. UI awaits
/// [submit]; the clip is uploaded to the local ML server which auto-classifies
/// the exercise, counts reps, grades form and renders a skeleton overlay video.
/// If the server is unreachable, it falls back to an offline mock so the app
/// always runs.
class AnalysisProvider extends ChangeNotifier {
  AnalysisProvider(this._repo, {FirestoreService? firestore})
      : _firestore = firestore;

  // ignore: unused_field — kept so the offline repo can be rewired for demos.
  final AnalysisRepository _repo;
  final FirestoreService? _firestore;
  final List<AnalysisReport> _reports = [];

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
    AnalysisReport? report;
    try {
      report = await _analyzeOnServer(videoPath)
          .timeout(const Duration(seconds: 150));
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
    final uri = Uri.parse('$kAnalysisServer/analyze');
    final req = http.MultipartRequest('POST', uri)
      ..files.add(await http.MultipartFile.fromPath('video', videoPath));
    debugPrint('Uploading clip to $uri …');
    final streamed = await req.send();
    if (streamed.statusCode != 200) {
      debugPrint('Server returned ${streamed.statusCode}');
      return null;
    }
    final body = await streamed.stream.bytesToString();
    final json = jsonDecode(body) as Map<String, dynamic>;
    return _reportFromJson(json, videoPath);
  }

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
