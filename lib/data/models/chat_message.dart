// AI assistant chat domain model.

enum ChatRole { user, assistant }

class ChatMessage {
  final ChatRole role;
  final String text;
  final DateTime time;

  const ChatMessage({
    required this.role,
    required this.text,
    required this.time,
  });

  bool get isUser => role == ChatRole.user;

  Map<String, dynamic> toJson() => {
        'role': role.name,
        'text': text,
        'time': time.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> j) => ChatMessage(
        role: j['role'] == 'user' ? ChatRole.user : ChatRole.assistant,
        text: (j['text'] as String?) ?? '',
        time: DateTime.tryParse((j['time'] as String?) ?? '') ?? DateTime.now(),
      );
}
