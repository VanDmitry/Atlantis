/// Сообщение чата.
///
/// Пока сообщение не подтверждено сервером, оно живёт с [pending] = true
/// и отрицательным [id]; после `ack` заменяется подтверждённой версией.
class Message {
  final int id;
  final int chatId;
  final int senderId;

  /// Для текста — сам текст, для файла — исходное имя файла.
  final String? content;
  final String? fileId;

  /// `text` | `image` | `voice` | `file`
  final String fileType;
  final DateTime createdAt;

  /// Локальный идентификатор оптимистично отправленного сообщения.
  final String? clientId;
  final bool pending;
  final bool failed;

  const Message({
    required this.id,
    required this.chatId,
    required this.senderId,
    this.content,
    this.fileId,
    required this.fileType,
    required this.createdAt,
    this.clientId,
    this.pending = false,
    this.failed = false,
  });

  bool get isText => fileType == 'text';
  bool get isImage => fileType == 'image';
  bool get isVoice => fileType == 'voice';
  bool get hasFile => fileId != null && fileType != 'text';

  factory Message.fromJson(Map<String, dynamic> json) {
    return Message(
      id: json['id'] as int,
      chatId: json['chat_id'] as int,
      senderId: json['sender_id'] as int,
      content: json['content'] as String?,
      fileId: json['file_id'] as String?,
      fileType: (json['file_type'] as String?) ?? 'text',
      createdAt: parseTimestamp(json['created_at'] as String?),
    );
  }

  Message copyWith({
    int? id,
    DateTime? createdAt,
    bool? pending,
    bool? failed,
  }) {
    return Message(
      id: id ?? this.id,
      chatId: chatId,
      senderId: senderId,
      content: content,
      fileId: fileId,
      fileType: fileType,
      createdAt: createdAt ?? this.createdAt,
      clientId: clientId,
      pending: pending ?? this.pending,
      failed: failed ?? this.failed,
    );
  }

  /// Сервер присылает время в ISO-8601 UTC (`...Z`), поэтому разбор
  /// однозначен, а `toLocal` даёт корректное местное время.
  static DateTime parseTimestamp(String? raw) {
    if (raw == null || raw.isEmpty) return DateTime.now();
    try {
      return DateTime.parse(raw).toLocal();
    } catch (_) {
      return DateTime.now();
    }
  }

  /// Короткое описание для превью в списке чатов.
  String get preview {
    switch (fileType) {
      case 'image':
        return '[фото]';
      case 'voice':
        return '[голосовое]';
      case 'file':
        return content == null || content!.isEmpty ? '[файл]' : '[файл] ${content!}';
      default:
        return content ?? '';
    }
  }
}
