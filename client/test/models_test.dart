import 'package:atlantis/config/api.dart';
import 'package:atlantis/models/chat.dart';
import 'package:atlantis/models/message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Chat.fromJson', () {
    test('разбирает ответ сервера со вложенными chat/other_user/last_message', () {
      // Ровно та структура, которую отдаёт GET /api/chats.
      final chat = Chat.fromJson({
        'chat': {'id': 3, 'created_at': '2026-08-20T18:30:00.000Z'},
        'other_user': {
          'id': 7,
          'username': 'bob',
          'created_at': '2026-08-20T10:00:00.000Z',
        },
        'last_message': {
          'id': 42,
          'chat_id': 3,
          'sender_id': 7,
          'content': 'привет',
          'file_id': null,
          'file_type': 'text',
          'created_at': '2026-08-20T18:31:00.000Z',
        },
      });

      expect(chat.id, 3);
      expect(chat.otherUser.username, 'bob');
      expect(chat.otherUser.initial, 'B');
      expect(chat.lastMessage?.id, 42);
      expect(chat.lastMessage?.preview, 'привет');
    });

    test('чат без сообщений разбирается без ошибок', () {
      final chat = Chat.fromJson({
        'chat': {'id': 1, 'created_at': '2026-08-20T18:30:00.000Z'},
        'other_user': {'id': 2, 'username': 'alice', 'created_at': null},
        'last_message': null,
      });

      expect(chat.lastMessage, isNull);
      expect(chat.otherUser.username, 'alice');
    });
  });

  group('Message', () {
    test('время сервера трактуется как UTC, а не как местное', () {
      final message = Message.fromJson({
        'id': 1,
        'chat_id': 1,
        'sender_id': 1,
        'content': 'привет',
        'file_id': null,
        'file_type': 'text',
        'created_at': '2026-08-20T18:30:00.000Z',
      });

      expect(
        message.createdAt.toUtc(),
        DateTime.utc(2026, 8, 20, 18, 30),
      );
    });

    test('превью файлов и фото', () {
      final photo = Message.fromJson({
        'id': 2,
        'chat_id': 1,
        'sender_id': 1,
        'content': 'photo.jpg',
        'file_id': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee.jpg',
        'file_type': 'image',
        'created_at': '2026-08-20T18:30:00.000Z',
      });

      expect(photo.isImage, isTrue);
      expect(photo.hasFile, isTrue);
      expect(photo.preview, '[фото]');
    });
  });

  group('ApiConfig', () {
    test('нормализует введённый адрес', () {
      expect(ApiConfig.normalizeUrl('192.168.1.10:3300'), 'http://192.168.1.10:3300');
      expect(ApiConfig.normalizeUrl('  http://host:3300/  '), 'http://host:3300');
      expect(ApiConfig.normalizeUrl('https://host'), 'https://host');
      expect(ApiConfig.normalizeUrl(''), ApiConfig.defaultBaseUrl);
    });

    test('адрес WebSocket выводится из адреса сервера', () {
      final api = ApiConfig();
      expect(api.wsUrl, 'ws://10.0.2.2:3300/ws');
    });
  });
}
