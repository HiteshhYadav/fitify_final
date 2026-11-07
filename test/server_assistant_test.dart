import 'dart:convert';

import 'package:fitify/data/models/chat_message.dart';
import 'package:fitify/data/repositories/server_assistant_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ChatMessage msg(ChatRole role, String text) =>
    ChatMessage(role: role, text: text, time: DateTime(2026));

void main() {
  test('sends the question, brief and earlier turns to the server', () async {
    late Map<String, dynamic> sent;
    final repo = ServerAssistantRepository(
      client: MockClient((req) async {
        expect(req.url.path, '/coach/chat');
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'reply': ' Eat more eggs. '}), 200);
      }),
    );

    final history = [
      msg(ChatRole.assistant, 'Hi!'),
      msg(ChatRole.user, 'Best protein?'),
    ];
    final answer =
        await repo.reply('Best protein?', history, context: 'Goal: muscle');

    expect(answer, 'Eat more eggs.');
    expect(sent['message'], 'Best protein?');
    expect(sent['context'], 'Goal: muscle');
    // The question itself must not be sent twice.
    expect(sent['history'], [
      {'role': 'assistant', 'text': 'Hi!'},
    ]);
  });

  test('falls back to the offline coach when the server cannot answer',
      () async {
    final down = ServerAssistantRepository(
        client: MockClient((_) async => http.Response('{}', 503)));
    expect(await down.reply('protein', const []), isNotEmpty);

    final offline = ServerAssistantRepository(
        client: MockClient((_) async => throw Exception('no network')));
    expect(await offline.reply('protein', const []), isNotEmpty);
  });
}
