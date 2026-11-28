import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/emg.dart';
import 'analysis_server_config.dart';

/// Talks to the EMG endpoints on the analysis server (scripts/emg_receiver.py).
/// Every call fails soft: callers get null / offline instead of an exception,
/// and the UI says so. Nothing is ever made up when the server is away.
/// Where the sensor link breaks, if it does.
enum EmgLink {
  /// Server reachable and the sensor is sending data.
  streaming,

  /// Server reachable, but no sensor data is arriving.
  noSensorData,

  /// The Fitify server itself could not be reached (or answered an error).
  serverUnreachable,
}

/// One answer from `GET /emg/status`, with the reason it is offline.
class EmgStatusCheck {
  const EmgStatusCheck({required this.sensor, required this.link});

  static const unreachable = EmgStatusCheck(
    sensor: EmgSensorStatus.offline,
    link: EmgLink.serverUnreachable,
  );

  final EmgSensorStatus sensor;
  final EmgLink link;

  bool get connected => link == EmgLink.streaming;
  String? get device => sensor.device;

  bool sameAs(EmgStatusCheck? o) =>
      o != null && o.link == link && o.device == device;
}

/// Points per second of the live envelope the server sends.
const kEmgLiveEnvHz = 25;

class EmgApi {
  const EmgApi();

  static const _timeout = Duration(seconds: 3);

  /// The sensor status plus WHY it is offline, so the UI can tell "the
  /// server is away" apart from "the server is up but no sensor is streaming".
  Future<EmgStatusCheck> status() async {
    try {
      final res = await http
          .get(
            Uri.parse('$kAnalysisServer/emg/status'),
            headers: await serverHeaders(),
          )
          .timeout(_timeout);
      if (res.statusCode != 200) return EmgStatusCheck.unreachable;
      final sensor = EmgSensorStatus.fromJson(
        jsonDecode(res.body) as Map<String, dynamic>,
      );
      return EmgStatusCheck(
        sensor: sensor,
        link: sensor.connected ? EmgLink.streaming : EmgLink.noSensorData,
      );
    } catch (_) {
      return EmgStatusCheck.unreachable;
    }
  }

  /// The last few seconds of the signal envelope for the home screen's live
  /// line: band-passed, mains-notched, rectified and smoothed on the server at
  /// [kEmgLiveEnvHz] points a second (ADC counts, oldest first). Clipped or
  /// lost stretches are already bridged out. Empty when there is no data.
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
