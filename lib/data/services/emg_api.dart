import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/emg.dart';
import 'analysis_server_config.dart';

/// Talks to the EMG endpoints on the analysis server (scripts/emg_receiver.py).
/// Every call fails soft: callers get null / offline instead of an exception,
/// and the UI says so. Nothing is ever made up when the server is away.
class EmgApi {
  const EmgApi();

  static const _timeout = Duration(seconds: 3);

  Future<EmgSensorStatus> status() async {
    try {
      final res = await http
          .get(
            Uri.parse('$kAnalysisServer/emg/status'),
            headers: await serverHeaders(),
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return EmgSensorStatus.offline;
      return EmgSensorStatus.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } catch (_) {
      return EmgSensorStatus.offline;
    }
  }

  /// The last few seconds of the raw signal envelope (ADC counts, oldest
  /// first) for the home screen's live line. Empty when there is no data.
  Future<List<double>> liveSignal({double seconds = 4}) async {
    try {
      final res = await http
          .get(
            Uri.parse('$kAnalysisServer/emg/latest?seconds=$seconds'),
            headers: await serverHeaders(),
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return const [];
      final env = (jsonDecode(res.body) as Map<String, dynamic>)['envelope'];
      return [
        for (final v in (env as List? ?? const []))
          if (v is num && v.toDouble().isFinite) v.toDouble(),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Starts a session; returns its id, or null when the sensor is offline or
  /// the server can't be reached.
  Future<String?> start(EmgExercise exercise, int durationS) async {
    try {
      final res = await http
          .post(
            Uri.parse('$kAnalysisServer/emg/session'),
            headers: {
              'Content-Type': 'application/json',
              ...await serverHeaders(),
            },
            body: jsonEncode({
              'exercise': exercise.slug,
              'kind': exercise.kind.name,
              'duration_s': durationS,
            }),
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return null;
      return (jsonDecode(res.body) as Map<String, dynamic>)['id'] as String?;
    } catch (_) {
      return null;
    }
  }

  /// Current phase / live effort / final report. Null on a network hiccup
  /// (the caller just polls again).
  Future<EmgLiveState?> poll(String id) async {
    try {
      final res = await http
          .get(
            Uri.parse('$kAnalysisServer/emg/session/$id'),
            headers: await serverHeaders(),
          )
          .timeout(_timeout);
      if (res.statusCode == 404) {
        return const EmgLiveState(phase: EmgPhase.failed, failure: 'lost');
      }
      if (res.statusCode != 200) return null;
      return EmgLiveState.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> cancel(String id) async {
    try {
      await http
          .delete(
            Uri.parse('$kAnalysisServer/emg/session/$id'),
            headers: await serverHeaders(),
          )
          .timeout(_timeout);
    } catch (_) {
      // Best effort: the server replaces it on the next start anyway.
    }
  }
}
