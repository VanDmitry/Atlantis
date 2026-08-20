import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config/api.dart';
import '../models/message.dart';

/// Подтверждение сохранения отправленного сообщения.
class AckEvent {
  final String? clientId;
  final int id;
  final int chatId;
  final DateTime createdAt;

  const AckEvent({
    required this.clientId,
    required this.id,
    required this.chatId,
    required this.createdAt,
  });
}

class TypingEvent {
  final int chatId;
  final int userId;

  const TypingEvent({required this.chatId, required this.userId});
}

/// WebSocket-соединение с сервером: реальное время, статусы, keepalive.
class WsService extends ChangeNotifier {
  /// Задержки переподключения — растущие, чтобы не жечь батарею,
  /// когда сервер недоступен.
  static const List<int> _backoffSeconds = [1, 2, 4, 8, 15, 30];
  static const Duration _pingInterval = Duration(seconds: 25);

  final ApiConfig api;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _subscription;
  Timer? _pingTimer;
  Timer? _reconnectTimer;

  String? _token;
  bool _connected = false;
  bool _connecting = false;
  int _attempt = 0;
  int? _currentUserId;
  bool _disposed = false;

  final Set<int> _online = <int>{};

  final StreamController<Message> _messages = StreamController<Message>.broadcast();
  final StreamController<AckEvent> _acks = StreamController<AckEvent>.broadcast();
  final StreamController<TypingEvent> _typing = StreamController<TypingEvent>.broadcast();
  final StreamController<String> _errors = StreamController<String>.broadcast();

  WsService(this.api);

  Stream<Message> get messageStream => _messages.stream;
  Stream<AckEvent> get ackStream => _acks.stream;
  Stream<TypingEvent> get typingStream => _typing.stream;
  Stream<String> get errorStream => _errors.stream;

  bool get connected => _connected;
  int? get currentUserId => _currentUserId;
  bool isOnline(int userId) => _online.contains(userId);

  /// Подключение. Повторные вызовы с тем же токеном ничего не делают,
  /// поэтому метод безопасно дёргать из слушателей состояния.
  void connect(String token) {
    if (_disposed) return;
    if (_token == token && (_connected || _connecting)) return;
    _token = token;
    _attempt = 0;
    _openSocket();
  }

  void disconnect() {
    _token = null;
    _attempt = 0;
    _reconnectTimer?.cancel();
    _closeSocket();
    _online.clear();
    _currentUserId = null;
    if (_connected) {
      _connected = false;
      notifyListeners();
    }
  }

  void _openSocket() {
    if (_disposed || _token == null) return;

    _closeSocket();
    _connecting = true;

    try {
      final channel = WebSocketChannel.connect(Uri.parse(api.wsUrl));
      _channel = channel;

      // Первым сообщением сервер ждёт аутентификацию.
      channel.sink.add(json.encode({'type': 'auth', 'token': _token}));

      _subscription = channel.stream.listen(
        _onData,
        onDone: _onDone,
        onError: _onError,
        cancelOnError: true,
      );

      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(_pingInterval, (_) {
        _send({'type': 'ping'});
      });
    } catch (e) {
      debugPrint('ws connect error: $e');
      _connecting = false;
      _scheduleReconnect();
    }
  }

  /// Закрывает сокет, не трогая токен и планировщик переподключения.
  void _closeSocket() {
    _pingTimer?.cancel();
    _pingTimer = null;
    // Подписку снимаем первой: иначе закрытие вызовет onDone и мы попадём
    // в лишний цикл переподключения.
    _subscription?.cancel();
    _subscription = null;
    try {
      _channel?.sink.close();
    } catch (_) {}
    _channel = null;
  }

  void _onDone() {
    _connected = false;
    _connecting = false;
    notifyListeners();
    _scheduleReconnect();
  }

  void _onError(Object error) {
    debugPrint('ws error: $error');
    _connected = false;
    _connecting = false;
    notifyListeners();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _token == null) return;
    _reconnectTimer?.cancel();
    final index = _attempt < _backoffSeconds.length ? _attempt : _backoffSeconds.length - 1;
    final delay = Duration(seconds: _backoffSeconds[index]);
    _attempt++;
    _reconnectTimer = Timer(delay, _openSocket);
  }

  void _onData(dynamic raw) {
    if (raw is! String) return;

    Map<String, dynamic> msg;
    try {
      final decoded = json.decode(raw);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (e) {
      debugPrint('ws: не удалось разобрать сообщение: $e');
      return;
    }

    try {
      switch (msg['type'] as String?) {
        case 'auth_ok':
          _connected = true;
          _connecting = false;
          _attempt = 0;
          _currentUserId = msg['user_id'] as int?;
          notifyListeners();
          break;

        case 'auth_error':
          _emitError(msg['message'] as String? ?? 'Сессия недействительна');
          _token = null;
          _closeSocket();
          _connected = false;
          notifyListeners();
          break;

        case 'text':
        case 'file':
          _emitMessage(Message.fromJson(msg));
          break;

        case 'ack':
          _emitAck(AckEvent(
            clientId: msg['client_id'] as String?,
            id: msg['id'] as int,
            chatId: msg['chat_id'] as int,
            createdAt: Message.parseTimestamp(msg['created_at'] as String?),
          ));
          break;

        case 'typing':
          _emitTyping(TypingEvent(
            chatId: msg['chat_id'] as int,
            userId: msg['user_id'] as int,
          ));
          break;

        case 'online':
          final userId = msg['user_id'] as int;
          if (msg['is_online'] == true) {
            _online.add(userId);
          } else {
            _online.remove(userId);
          }
          notifyListeners();
          break;

        case 'online_list':
          _online
            ..clear()
            ..addAll((msg['users'] as List<dynamic>).whereType<int>());
          notifyListeners();
          break;

        case 'error':
          _emitError(msg['message'] as String? ?? 'Ошибка сервера');
          break;

        case 'ping':
          _send({'type': 'pong'});
          break;

        case 'pong':
          break;
      }
    } catch (e) {
      debugPrint('ws: ошибка обработки сообщения: $e');
    }
  }

  bool sendText(int chatId, String content, String clientId) {
    return _send({
      'type': 'text',
      'chat_id': chatId,
      'content': content,
      'client_id': clientId,
    });
  }

  bool sendFile(
    int chatId,
    String fileId,
    String fileType,
    String clientId, {
    String? name,
  }) {
    return _send({
      'type': 'file',
      'chat_id': chatId,
      'file_id': fileId,
      'file_type': fileType,
      'content': name,
      'client_id': clientId,
    });
  }

  void sendTyping(int chatId) {
    _send({'type': 'typing', 'chat_id': chatId});
  }

  bool _send(Map<String, dynamic> payload) {
    final channel = _channel;
    if (channel == null || !_connected) return false;
    try {
      channel.sink.add(json.encode(payload));
      return true;
    } catch (e) {
      debugPrint('ws send error: $e');
      return false;
    }
  }

  void _emitMessage(Message message) {
    if (!_messages.isClosed) _messages.add(message);
  }

  void _emitAck(AckEvent ack) {
    if (!_acks.isClosed) _acks.add(ack);
  }

  void _emitTyping(TypingEvent event) {
    if (!_typing.isClosed) _typing.add(event);
  }

  void _emitError(String message) {
    if (!_errors.isClosed) _errors.add(message);
  }

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _closeSocket();
    _messages.close();
    _acks.close();
    _typing.close();
    _errors.close();
    super.dispose();
  }
}
