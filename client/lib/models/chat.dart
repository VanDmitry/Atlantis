import 'message.dart';
import 'user.dart';

/// Личный чат: собеседник + последнее сообщение.
///
/// Соответствует `ChatInfo` сервера — структуре с вложенными
/// `chat`, `other_user` и `last_message`.
class Chat {
  final int id;
  final DateTime? createdAt;
  final User otherUser;
  final Message? lastMessage;

  const Chat({
    required this.id,
    this.createdAt,
    required this.otherUser,
    this.lastMessage,
  });

  factory Chat.fromJson(Map<String, dynamic> json) {
    final chatPart = (json['chat'] as Map<String, dynamic>?) ?? const {};
    final lastMessage = json['last_message'];

    return Chat(
      id: chatPart['id'] as int,
      createdAt: chatPart['created_at'] == null
          ? null
          : Message.parseTimestamp(chatPart['created_at'] as String?),
      otherUser: User.fromJson(json['other_user'] as Map<String, dynamic>),
      lastMessage: lastMessage == null
          ? null
          : Message.fromJson(lastMessage as Map<String, dynamic>),
    );
  }

  Chat copyWith({Message? lastMessage}) => Chat(
        id: id,
        createdAt: createdAt,
        otherUser: otherUser,
        lastMessage: lastMessage ?? this.lastMessage,
      );
}
