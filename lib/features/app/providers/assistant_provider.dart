import 'package:flutter/foundation.dart';

import '../../../data/models/chat_message.dart';
import '../../../data/repositories/assistant_repository.dart';
import '../../../data/services/firestore_service.dart';

/// Holds the assistant conversation. Calls the repository for replies, so a
/// real LLM can be dropped in by swapping the repository binding.
class AssistantProvider extends ChangeNotifier {
  AssistantProvider(this._repo, {FirestoreService? firestore})
      : _firestore = firestore {
    _messages.add(_greeting());
  }

  final AssistantRepository _repo;
  final FirestoreService? _firestore;
  static const _threadId = 'main';
  final List<ChatMessage> _messages = [];
  bool _typing = false;
  String _context = '';
  // Bumped on every reset (sign-out / user switch). A reply or restored
  // thread that comes back after the bump belongs to the previous account
  // and is dropped.
  int _generation = 0;

  ChatMessage _greeting() => ChatMessage(
        role: ChatRole.assistant,
        text:
            "Hi! I'm your Fitify coach 💪 Ask me about workouts, nutrition, recovery "
            "or goals, or upload a clip in Analyze for a form breakdown.",
        time: DateTime.now(),
      );

  /// Clear the conversation for a new user (sign-out / user switch). The
  /// personalization context is re-applied by the provider tree via [setContext].
  void reset() {
    _generation++;
    _messages
      ..clear()
      ..add(_greeting());
    _typing = false;
    _context = '';
    notifyListeners();
  }

  /// Restore this uid's saved conversation (most recent thread) on sign-in.
  Future<void> loadForCurrentUser() async {
    // Keep the context: the provider tree already set it for this user, and
    // it only runs again on the next profile or plan change.
    final context = _context;
    reset();
    _context = context;
    final gen = _generation;
    final threads = await _firestore?.loadChatThreads() ?? const [];
    if (gen != _generation || threads.isEmpty) return;
    final raw = (threads.first['messages'] as List?) ?? const [];
    final restored = <ChatMessage>[];
    for (final m in raw) {
      try {
        restored.add(ChatMessage.fromJson(Map<String, dynamic>.from(m as Map)));
      } catch (_) {
        // Skip a malformed message rather than dropping the thread.
      }
    }
    if (restored.isEmpty) return;
    _messages
      ..clear()
      ..addAll(restored);
    notifyListeners();
  }

  Future<void> _persistThread() async {
    try {
      await _firestore?.saveChatThread(
          _threadId, [for (final m in _messages) m.toJson()]);
    } catch (e) {
      debugPrint('Saving chat thread failed: $e');
    }
  }

  List<ChatMessage> get messages => List.unmodifiable(_messages);
  bool get typing => _typing;

  /// Personalization brief (profile + plan) injected from the widget tree.
  /// Also upgrades the opening greeting with the user's name once known.
  void setContext(String context, {String? name}) {
    _context = context;
    if (name != null && name.trim().isNotEmpty && _messages.length == 1) {
      _messages[0] = ChatMessage(
        role: ChatRole.assistant,
        text:
            "Hey ${name.trim()} 👋 I'm your Fitify coach. Ask me anything about "
            "your plan, training, food or recovery, or upload a clip in Analyze "
            "for a form check.",
        time: _messages[0].time,
      );
    }
  }

  Future<void> send(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || _typing) return;
    _messages.add(ChatMessage(
        role: ChatRole.user, text: trimmed, time: DateTime.now()));
    _typing = true;
    notifyListeners();

    final gen = _generation;
    final answer = await _repo.reply(trimmed, _messages, context: _context);
    // Signed out or switched account while waiting: this reply belongs to
    // the previous user, so it is neither shown nor saved.
    if (gen != _generation) return;
    _messages.add(ChatMessage(
        role: ChatRole.assistant, text: answer, time: DateTime.now()));
    _typing = false;
    notifyListeners();
    await _persistThread(); // keep the thread durable per uid
  }

  static const List<String> suggestions = [
    'How do I lose fat?',
    'Best protein sources?',
    'How much rest between workouts?',
    'Plan my week',
  ];
}
