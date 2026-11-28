import 'dart:async';

import 'package:fitify/data/models/chat_message.dart';
import 'package:fitify/data/repositories/assistant_repository.dart';
import 'package:fitify/features/app/providers/assistant_provider.dart';
import 'package:flutter_test/flutter_test.dart';

/// A coach whose reply arrives only when the test says so.
class _SlowRepo implements AssistantRepository {
  final gate = Completer<String>();
  @override
  Future<String> reply(String prompt, List<ChatMessage> history,
          {String context = ''}) =>
      gate.future;
}

void main() {
  test('a reply that arrives after sign-out is dropped', () async {
    final repo = _SlowRepo();
    final assistant = AssistantProvider(repo);
    final pending = assistant.send('Plan my week');
    expect(assistant.typing, isTrue);

    assistant.reset(); // signed out (or switched account) mid-reply
    repo.gate.complete('Here is your week...');
    await pending;

    expect(assistant.messages, hasLength(1), reason: 'only the new greeting');
    expect(assistant.messages.single.role, ChatRole.assistant);
    expect(assistant.messages.any((m) => m.text.contains('your week')),
        isFalse);
    expect(assistant.typing, isFalse);
  });

  test('a normal reply is still appended', () async {
    final repo = _SlowRepo();
    final assistant = AssistantProvider(repo);
    final pending = assistant.send('hi');
    repo.gate.complete('Hello!');
    await pending;
    expect(assistant.messages.map((m) => m.text), contains('Hello!'));
  });
}
