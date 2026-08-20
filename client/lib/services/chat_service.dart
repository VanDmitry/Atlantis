import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../config/api.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../models/user.dart';

/// Чаты, контакты и сообщения.
///
/// Сообщения хранятся отдельно по каждому чату — общий список приводил к тому,
/// что при переходе между чатами показывалась чужая переписка.
class ChatService extends ChangeNotifier {
  final ApiConfig api;

  List<Chat> _chats = <Chat>[];
  List<User> _users = <User>[];
  final Map<int, List<Message>> _messages = <int, List<Message>>{};
  final Set<int> _loadingMessages = <int>{};

  bool _loadingChats = false;
  String? _lastError;
  int _clientSeq = 0;

  ChatService(this.api);

  List<Chat> get chats => List.unmodifiable(_chats);
  List<User> get users => List.unmodifiable(_users);
  bool get loadingChats => _loadingChats;
  String? get lastError => _lastError;

  List<Message> messagesOf(int chatId) => _messages[chatId] ?? const <Message>[];
  bool isLoadingMessages(int chatId) => _loadingMessages.contains(chatId);

  /// Идентификатор для оптимистично отправленного сообщения.
  String nextClientId() {
    _clientSeq++;
    return '${DateTime.now().microsecondsSinceEpoch}-$_clientSeq';
  }

  // ------------------------------------------------------------- загрузка

  Future<void> loadChats(String token) async {
    _loadingChats = true;
    notifyListeners();
    try {
      final data = await api.get('/api/chats', token: token);
      if (data is List) {
        _chats = data
            .whereType<Map<String, dynamic>>()
            .map(Chat.fromJson)
            .toList(growable: true);
      }
      _lastError = null;
    } on ApiException catch (e) {
      _lastError = e.message;
    } catch (e) {
      debugPrint('loadChats error: $e');
      _lastError = 'Не удалось загрузить чаты';
    } finally {
      _loadingChats = false;
      notifyListeners();
    }
  }

  Future<void> loadUsers(String token) async {
    try {
      final data = await api.get('/api/users', token: token);
      if (data is List) {
        _users = data.whereType<Map<String, dynamic>>().map(User.fromJson).toList();
      }
      _lastError = null;
      notifyListeners();
    } on ApiException catch (e) {
      _lastError = e.message;
      notifyListeners();
    } catch (e) {
      debugPrint('loadUsers error: $e');
    }
  }

  Future<void> loadMessages(int chatId, String token) async {
    _loadingMessages.add(chatId);
    notifyListeners();
    try {
      final data = await api.get('/api/chats/$chatId/messages', token: token);
      if (data is List) {
        final loaded = data
            .whereType<Map<String, dynamic>>()
            .map(Message.fromJson)
            .toList();

        // Неподтверждённые сообщения переживают перезагрузку истории.
        final pending = messagesOf(chatId).where((m) => m.pending).toList();
        _messages[chatId] = [...loaded, ...pending];
      }
      _lastError = null;
    } on ApiException catch (e) {
      _lastError = e.message;
    } catch (e) {
      debugPrint('loadMessages error: $e');
      _lastError = 'Не удалось загрузить сообщения';
    } finally {
      _loadingMessages.remove(chatId);
      notifyListeners();
    }
  }

  /// Подгрузка более старых сообщений (пагинация «вверх»).
  Future<int> loadOlderMessages(int chatId, String token) async {
    final current = messagesOf(chatId);
    final oldest = current.where((m) => !m.pending).fold<int?>(
      null,
      (acc, m) => acc == null || m.id < acc ? m.id : acc,
    );
    if (oldest == null) return 0;

    try {
      final data = await api.get(
        '/api/chats/$chatId/messages?before=$oldest&limit=50',
        token: token,
      );
      if (data is! List || data.isEmpty) return 0;

      final older = data
          .whereType<Map<String, dynamic>>()
          .map(Message.fromJson)
          .toList();
      _messages[chatId] = [...older, ...current];
      notifyListeners();
      return older.length;
    } catch (e) {
      debugPrint('loadOlderMessages error: $e');
      return 0;
    }
  }

  Future<Chat?> createChat(int otherUserId, String token) async {
    try {
      final data = await api.post('/api/chats', body: {'user_id': otherUserId}, token: token);
      if (data is! Map<String, dynamic>) return null;

      final chat = Chat.fromJson(data);
      final index = _chats.indexWhere((c) => c.id == chat.id);
      if (index >= 0) {
        _chats[index] = chat;
      } else {
        _chats.insert(0, chat);
      }
      _lastError = null;
      notifyListeners();
      return chat;
    } on ApiException catch (e) {
      _lastError = e.message;
      notifyListeners();
      return null;
    } catch (e) {
      debugPrint('createChat error: $e');
      _lastError = 'Не удалось создать чат';
      notifyListeners();
      return null;
    }
  }

  // ------------------------------------------------------------ сообщения

  /// Входящее (или пришедшее с другого устройства) сообщение.
  void addIncoming(Message message) {
    final list = _messages.putIfAbsent(message.chatId, () => <Message>[]);
    if (list.any((m) => !m.pending && m.id == message.id)) return;
    list.add(message);
    _sort(list);
    _updatePreview(message);
    notifyListeners();
  }

  /// Сообщение показывается сразу, ещё до подтверждения сервером.
  Message addOptimistic({
    required int chatId,
    required int senderId,
    required String clientId,
    String? content,
    String? fileId,
    String fileType = 'text',
  }) {
    final message = Message(
      // Отрицательные id не конфликтуют с серверными.
      id: -DateTime.now().microsecondsSinceEpoch,
      chatId: chatId,
      senderId: senderId,
      content: content,
      fileId: fileId,
      fileType: fileType,
      createdAt: DateTime.now(),
      clientId: clientId,
      pending: true,
    );

    final list = _messages.putIfAbsent(chatId, () => <Message>[]);
    list.add(message);
    _updatePreview(message);
    notifyListeners();
    return message;
  }

  /// Подтверждение от сервера: подменяем временное сообщение постоянным.
  void confirm({
    required int chatId,
    required String? clientId,
    required int id,
    required DateTime createdAt,
  }) {
    final list = _messages[chatId];
    if (list == null || clientId == null) return;

    final index = list.indexWhere((m) => m.clientId == clientId);
    if (index < 0) return;

    list[index] = list[index].copyWith(id: id, createdAt: createdAt, pending: false);
    _sort(list);
    _updatePreview(list[index]);
    notifyListeners();
  }

  void markFailed(int chatId, String clientId) {
    final list = _messages[chatId];
    if (list == null) return;
    final index = list.indexWhere((m) => m.clientId == clientId);
    if (index < 0) return;
    list[index] = list[index].copyWith(pending: false, failed: true);
    notifyListeners();
  }

  void _sort(List<Message> list) {
    list.sort((a, b) {
      if (a.pending != b.pending) return a.pending ? 1 : -1;
      if (a.pending && b.pending) return a.createdAt.compareTo(b.createdAt);
      return a.id.compareTo(b.id);
    });
  }

  void _updatePreview(Message message) {
    final index = _chats.indexWhere((c) => c.id == message.chatId);
    if (index < 0) return;
    final updated = _chats[index].copyWith(lastMessage: message);
    _chats.removeAt(index);
    _chats.insert(0, updated);
  }

  // ---------------------------------------------------------------- файлы

  /// Загружает файл на сервер и возвращает его идентификатор.
  Future<String> uploadFile(String filePath, String token) async {
    final request = http.MultipartRequest('POST', api.uri('/api/upload'));
    request.headers.addAll(api.authHeaders(token));
    request.files.add(await http.MultipartFile.fromPath('file', filePath));

    final streamed = await request.send().timeout(const Duration(minutes: 3));
    final response = await http.Response.fromStream(streamed);

    dynamic decoded;
    try {
      decoded = json.decode(utf8.decode(response.bodyBytes));
    } catch (_) {
      decoded = null;
    }

    if (response.statusCode >= 400) {
      final message = decoded is Map && decoded['error'] is String
          ? decoded['error'] as String
          : 'Не удалось загрузить файл (${response.statusCode})';
      throw ApiException(response.statusCode, message);
    }

    if (decoded is! Map<String, dynamic> || decoded['file_id'] is! String) {
      throw ApiException(0, 'Неожиданный ответ сервера при загрузке');
    }

    return decoded['file_id'] as String;
  }

  /// Скачивает файл в каталог документов приложения и возвращает путь.
  Future<String> downloadFile(String fileId, String? name, String token) async {
    final response = await http
        .get(api.fileUri(fileId), headers: api.authHeaders(token))
        .timeout(const Duration(minutes: 3));

    if (response.statusCode >= 400) {
      throw ApiException(response.statusCode, 'Не удалось скачать файл');
    }

    final directory = await getApplicationDocumentsDirectory();
    final fileName = (name == null || name.trim().isEmpty) ? fileId : p.basename(name);
    final file = File(p.join(directory.path, fileName));
    await file.writeAsBytes(response.bodyBytes);
    return file.path;
  }

  void clear() {
    _chats = <Chat>[];
    _users = <User>[];
    _messages.clear();
    _loadingMessages.clear();
    _lastError = null;
    notifyListeners();
  }
}
