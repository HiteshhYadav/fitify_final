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

/// Server-relative form of a URL the analysis server handed out (for example
/// `/video/abc`). Stored instead of the full URL so a saved report still plays
/// on another device or after the server moves. Anything that is not an
/// http(s) URL is returned unchanged.
String serverRelativePath(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme || !uri.scheme.startsWith('http')) {
    return url;
  }
  return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
}

/// Full URL for a server path against the CURRENT server base. Old reports
/// saved with a full host (for example `http://10.0.2.2:8000/video/abc`) are
/// re-pointed at today's server; relative paths are joined onto it.
String resolveServerUrl(String pathOrUrl, {String? base}) {
  final root = base ?? kAnalysisServer;
  final relative = serverRelativePath(pathOrUrl);
  if (!relative.startsWith('/')) return pathOrUrl;
  final trimmed =
      root.endsWith('/') ? root.substring(0, root.length - 1) : root;
  return '$trimmed$relative';
}
