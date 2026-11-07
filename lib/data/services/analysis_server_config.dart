import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

/// Base URL of the local analysis server (scripts/analysis_server.py), which
/// also hosts the EMG sensor endpoints.
/// - iOS simulator, desktop, web: 127.0.0.1 is the host machine itself.
/// - Android emulator: the host machine is 10.0.2.2 (127.0.0.1 would be the
///   emulator itself).
/// - A real phone: pass the laptop's Wi-Fi address at build time, for example
///   `flutter run --dart-define=FITIFY_SERVER=http://192.168.1.50:8000`.
final String kAnalysisServer = _analysisServer();

String _analysisServer() {
  const override = String.fromEnvironment('FITIFY_SERVER');
  if (override.isNotEmpty) return override;
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:8000';
  }
  return 'http://127.0.0.1:8000';
}

/// Headers for server calls: the signed-in user's Firebase token, which the
/// hosted server requires. Empty when signed out (a laptop server ignores it).
Future<Map<String, String>> serverHeaders() async {
  try {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  } catch (_) {
    return const {};
  }
}
