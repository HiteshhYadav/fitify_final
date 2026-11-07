import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/chat_message.dart';
import '../services/analysis_server_config.dart';
import 'assistant_repository.dart';

/// The AI coach, reached through the analysis server (POST /coach/chat), which
/// holds the Groq key and the system prompt so neither ships inside the app.
/// Falls back to [MockAssistantRepository] on any error, so the chat never
/// hard-fails in a demo.
class ServerAssistantRepository implements AssistantRepository {
  ServerAssistantRepository({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;
  final _fallback = MockAssistantRepository();

  @override
  Future<String> reply(String prompt, List<ChatMessage> history,
      {String context = ''}) async {
    try {
      // The provider has already appended [prompt] to the history.
      final earlier = history.isNotEmpty && history.last.text == prompt
          ? history.sublist(0, history.length - 1)
          : history;
      // Last 10 turns for continuity without burning tokens.
      final recent = earlier.length > 10
          ? earlier.sublist(earlier.length - 10)
          : earlier;
      final res = await _client
          .post(
            Uri.parse('$kAnalysisServer/coach/chat'),
            headers: {
              'Content-Type': 'application/json',
              ...await serverHeaders(),
            },
            body: jsonEncode({
              'message': prompt,
              'context': context,
              'history': [
                for (final m in recent)
                  {'role': m.isUser ? 'user' : 'assistant', 'text': m.text},
              ],
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (res.statusCode == 200) {
        final text = (jsonDecode(res.body) as Map<String, dynamic>)['reply'];
        if (text is String && text.trim().isNotEmpty) return text.trim();
      }
    } catch (_) {
      // Fall through to the offline coach.
    }
    return _fallback.reply(prompt, history, context: context);
  }
}
