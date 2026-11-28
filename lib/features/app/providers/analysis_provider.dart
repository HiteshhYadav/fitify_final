import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../data/models/analysis.dart';
import '../../../data/services/analysis_server_config.dart';
import '../../../data/services/firestore_service.dart';

/// Holds analysis reports + the upload->processing->report flow. UI awaits
/// [submit]: the clip is uploaded to the analysis server as a background job,
/// then polled until the score is ready. The skeleton overlay video finishes
/// after that; the report's player waits for it.
/// If the server is unreachable, [submit] returns null and the UI shows
/// "Analysis unavailable" with [failure]. There is no mock fallback.
class AnalysisProvider extends ChangeNotifier {
  AnalysisProvider({
    FirestoreService? firestore,
    http.Client? client,
    Duration pollEvery = const Duration(seconds: 1),
  })  : _firestore = firestore,
        _client = client,
        _pollEvery = pollEvery;

  /// Longest the app waits for a result, upload included.
  static const _maxWait = Duration(minutes: 4);

  /// Consecutive failed polls before giving up (about 15 s of no answer).
  static const maxPollErrors = 15;

  // Friendly reasons shown in the "Analysis unavailable" dialog.
  static const msgUnreachable = "Can't reach the Fitify analysis server. "
      'Make sure it is running, then try again.';
  static const msgBusy = 'The analysis server is busy. Try again in a minute.';
  static const msgNoPerson = "We couldn't see you in that clip. Film your "
      'whole body in good light and try again.';
  static const msgNoReps = "We couldn't count any reps. Try a clip with a few "
      'full, steady reps.';
  static const msgUnreadable =
      'That clip could not be read. Try a different video.';
  static const msgGeneric =
      'Something went wrong while analysing this clip. Please try again.';

  final FirestoreService? _firestore;
  final http.Client? _client;
  final Duration _pollEvery;
  final List<AnalysisReport> _reports = [];

  // Bumped on every sign-in load and sign-out, so a result that arrives for
  // the previous account is dropped instead of landing on the new one.
  int _generation = 0;

  /// What the running analysis is doing, for the processing dialog.
  final ValueNotifier<String> stage = ValueNotifier('Uploading your clip');

  /// Why the last [submit] returned null, in words the user can act on.
  String? failure;

  @override
  void dispose() {
    stage.dispose();
    super.dispose();
  }

  List<AnalysisReport> get reports => List.unmodifiable(_reports);
  List<AnalysisReport> get completed =>
      _reports.where((r) => r.status == AnalysisStatus.complete).toList();

  /// Highest score among this user's completed reports of the same exercise
  /// made strictly before [r]. Null when there is no earlier one to compare.
  int? bestScoreBefore(AnalysisReport r) {
    int? best;
    for (final o in _reports) {
      if (o.id == r.id ||
          o.status != AnalysisStatus.complete ||
          o.exercise != r.exercise ||
          !o.createdAt.isBefore(r.createdAt)) {
        continue;
      }
      if (best == null || o.overallScore > best) best = o.overallScore;
    }
    return best;
  }

  /// True only when [r] beats every earlier score for its exercise. A first
  /// ever attempt is not a personal best: there is nothing to beat yet.
  bool isPersonalBest(AnalysisReport r) {
    final before = bestScoreBefore(r);
    return before != null && r.overallScore > before;
  }

  /// Load this uid's saved reports (metrics + overlay-video reference).
  /// Called by AuthGate on sign-in so history follows the account.
  Future<void> loadForCurrentUser() async {
    final gen = ++_generation;
    _reports.clear();
    notifyListeners();
    final raw = await _firestore?.loadAnalysisReports() ?? const [];
    if (gen != _generation) return; // a newer sign-in / sign-out took over
    for (final j in raw) {
      try {
        _reports.add(AnalysisReport.fromJson(j));
      } catch (_) {
        // Skip a malformed doc rather than losing the whole history.
      }
    }
    notifyListeners();
  }

  /// Drop in-memory reports (sign-out). The account keeps its cloud copy.
  void reset() {
    _generation++;
    _reports.clear();
    failure = null;
    notifyListeners();
  }

  /// Uploads [videoPath] to the analysis server for a real form breakdown.
  /// Returns null when the analysis fails or the server is unreachable, with
  /// [failure] set: the UI shows an honest error instead of made-up numbers.
  Future<AnalysisReport?> submit({
    String fileName = 'workout.mp4',
    String? videoPath,
  }) async {
    if (videoPath == null) return null;
    failure = null;
    final gen = _generation;
    AnalysisReport? report;
    try {
      report = await _analyzeOnServer(videoPath);
    } catch (e, s) {
      debugPrint('Analysis server call failed: $e\n$s');
      failure ??= (e is TimeoutException || e is http.ClientException)
          ? msgUnreachable
          : msgGeneric;
    }
    if (gen != _generation) {
      // Signed out or switched account while this ran: never show or save
      // one user's result on another user's account.
      failure = null;
      return null;
    }
    if (report == null) return null;
    _reports.insert(0, report);
    notifyListeners();
    // Persist the finished report (metrics + overlay-video reference) before
    // returning, so a completed analysis always has its stored record.
    try {
      await _firestore?.saveAnalysisReport(report.id, report.toJson());
    } catch (e) {
      debugPrint('Saving analysis report failed: $e');
    }
    return report;
  }

  /// Friendly text for a failed upload or job. [status] is the HTTP code,
  /// [errorCode] / [reason] / [error] come from the server's JSON.
  @visibleForTesting
  static String failureMessage({
    int? status,
    String? errorCode,
    String? reason,
    String? error,
  }) {
    if (status == 429 || errorCode == 'busy') return msgBusy;
    switch (errorCode ?? reason) {
      case 'no_person':
        return msgNoPerson;
      case 'no_reps':
        return msgNoReps;
      case 'unreadable':
        return msgUnreadable;
    }
    // Unknown codes: the server's own sentence is written for users.
    final text = error?.trim();
    return (text != null && text.isNotEmpty) ? text : msgGeneric;
  }

  static Map<String, dynamic> _jsonOrEmpty(String body) {
    try {
      final v = jsonDecode(body);
      return v is Map<String, dynamic> ? v : const {};
    } catch (_) {
      return const {};
    }
  }

  // -- server call ---------------------------------------------------------
  Future<AnalysisReport?> _analyzeOnServer(String videoPath) async {
    final deadline = DateTime.now().add(_maxWait);
    stage.value = 'Uploading your clip';
    final uri = Uri.parse('$kAnalysisServer/analyze');
    final req = http.MultipartRequest('POST', uri)
      ..headers.addAll(await serverHeaders())
      ..files.add(await http.MultipartFile.fromPath('video', videoPath));
    debugPrint('Uploading clip to $uri ...');
    final streamed = await (_client?.send(req) ?? req.send()).timeout(_maxWait);
    final body = await streamed.stream.bytesToString();
    if (streamed.statusCode != 202) {
      debugPrint('Server returned ${streamed.statusCode}');
      final j = _jsonOrEmpty(body);
      failure = failureMessage(
        status: streamed.statusCode,
        errorCode: j['error_code'] as String?,
        reason: j['reason'] as String?,
        error: j['error'] as String?,
      );
      return null;
    }
    final jobId = (jsonDecode(body) as Map<String, dynamic>)['job_id'] as String;

    final jobUri = Uri.parse('$kAnalysisServer/analyze/$jobId');
    var errors = 0; // consecutive polls without an answer
    while (DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(_pollEvery);
      final http.Response res;
      try {
        final headers = await serverHeaders();
        res = await (_client?.get(jobUri, headers: headers) ??
                http.get(jobUri, headers: headers))
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        // A network blip: the job keeps running, so ask again, but not
        // forever if the server has gone away.
        if (++errors >= maxPollErrors) {
          failure = msgUnreachable;
          return null;
        }
        continue;
      }
      if (res.statusCode == 429 || res.statusCode >= 500) {
        if (++errors >= maxPollErrors) {
          failure = res.statusCode == 429 ? msgBusy : msgUnreachable;
          return null;
        }
        continue;
      }
      if (res.statusCode != 200) {
        final j = _jsonOrEmpty(res.body);
        failure = failureMessage(
          status: res.statusCode,
          errorCode: j['error_code'] as String?,
          reason: j['reason'] as String?,
          error: j['error'] as String?,
        );
        return null;
      }
      errors = 0;
      final job = jsonDecode(res.body) as Map<String, dynamic>;
      switch (job['status']) {
        case 'done':
          final result = job['result'] as Map<String, dynamic>;
          // Never relabel an exercise we do not know (for example a newer
          // server model): a wrong exercise is a made-up result.
          if (_matchExercise(result['exercise'] as String?) == null) {
            failure = msgUnreadable;
            return null;
          }
          return _reportFromJson(result, videoPath);
        case 'failed':
          failure = failureMessage(
            errorCode: job['error_code'] as String?,
            reason: job['reason'] as String?,
            error: job['error'] as String?,
          );
          return null;
        default:
          stage.value = _stageLabel(job);
      }
    }
    failure = msgUnreachable; // timed out waiting for a result
    return null;
  }

  String _stageLabel(Map<String, dynamic> job) => switch (job['stage']) {
        'queued' => 'Waiting for a free slot',
        'pose' =>
          'Tracking your movement ${(((job['progress'] as num?) ?? 0) * 100).round()}%',
        _ => 'Scoring your form',
      };

  AnalysisReport _reportFromJson(Map<String, dynamic> j, String videoPath) {
    final exercise = _matchExercise(j['exercise'] as String?)!;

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

    // The server hands out `/video/<id>`; resolve it against the current
    // server for playback. toJson() stores the path again, not the host.
    final overlayUrl = j['overlay_url'] as String?;
    final overlayFull = overlayUrl == null ? null : resolveServerUrl(overlayUrl);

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

  AnalyzableExercise? _matchExercise(String? slug) {
    if (slug == null) return null;
    final norm = slug.toLowerCase().replaceAll(RegExp(r'[\s\-_]'), '');
    for (final v in AnalyzableExercise.values) {
      if (v.slug.replaceAll(RegExp(r'[\s\-_]'), '') == norm) return v;
    }
    return null;
  }
}
