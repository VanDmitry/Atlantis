import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../config/api.dart';
import '../config/theme.dart';
import '../models/chat.dart';
import '../models/message.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/ws_service.dart';
import '../widgets/message_bubble.dart';
import '../widgets/pixel_app_bar.dart';

const Set<String> _imageExtensions = {'.jpg', '.jpeg', '.png', '.gif', '.webp', '.heic'};
const Set<String> _voiceExtensions = {'.ogg', '.opus', '.m4a', '.aac', '.mp3', '.wav'};

class ChatScreen extends StatefulWidget {
  static const String route = '/chat';

  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  Chat? _chat;
  StreamSubscription<TypingEvent>? _typingSub;
  Timer? _typingResetTimer;
  DateTime? _lastTypingSent;
  bool _peerTyping = false;
  bool _uploading = false;
  int _renderedCount = -1;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_chat != null) return;

    final args = ModalRoute.of(context)?.settings.arguments;
    if (args is! Chat) return;

    _chat = args;
    _typingSub = context.read<WsService>().typingStream.listen(_onTyping);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadMessages());
  }

  @override
  void dispose() {
    _typingSub?.cancel();
    _typingResetTimer?.cancel();
    _msgController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadMessages() async {
    final chat = _chat;
    if (chat == null) return;
    final token = context.read<AuthService>().token;
    if (token == null) return;
    await context.read<ChatService>().loadMessages(chat.id, token);
  }

  void _onTyping(TypingEvent event) {
    if (!mounted) return;
    final chat = _chat;
    if (chat == null || event.chatId != chat.id) return;
    if (event.userId == context.read<AuthService>().user?.id) return;

    setState(() => _peerTyping = true);
    _typingResetTimer?.cancel();
    _typingResetTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _peerTyping = false);
    });
  }

  void _onInputChanged(String _) {
    final chat = _chat;
    if (chat == null) return;

    // Не чаще одного уведомления в две секунды.
    final now = DateTime.now();
    if (_lastTypingSent != null && now.difference(_lastTypingSent!).inSeconds < 2) {
      return;
    }
    _lastTypingSent = now;
    context.read<WsService>().sendTyping(chat.id);
  }

  void _sendMessage() {
    final chat = _chat;
    if (chat == null) return;

    final text = _msgController.text.trim();
    if (text.isEmpty) return;

    final auth = context.read<AuthService>();
    final chatService = context.read<ChatService>();
    final ws = context.read<WsService>();
    final userId = auth.user?.id;
    if (userId == null) return;

    final clientId = chatService.nextClientId();
    chatService.addOptimistic(
      chatId: chat.id,
      senderId: userId,
      clientId: clientId,
      content: text,
    );
    _msgController.clear();

    // Сообщение уже видно в ленте; если отправить не удалось — помечаем его.
    if (!ws.sendText(chat.id, text, clientId)) {
      chatService.markFailed(chat.id, clientId);
      _showError('Нет связи с сервером — сообщение не отправлено');
    }
  }

  Future<void> _attachFile() async {
    final chat = _chat;
    if (chat == null || _uploading) return;

    final result = await FilePicker.platform.pickFiles();
    final path = result?.files.single.path;
    if (path == null) return;

    if (!mounted) return;
    final auth = context.read<AuthService>();
    final chatService = context.read<ChatService>();
    final ws = context.read<WsService>();
    final token = auth.token;
    final userId = auth.user?.id;
    if (token == null || userId == null) return;

    setState(() => _uploading = true);
    try {
      final fileId = await chatService.uploadFile(path, token);
      final name = p.basename(path);
      final extension = p.extension(name).toLowerCase();

      final fileType = _imageExtensions.contains(extension)
          ? 'image'
          : _voiceExtensions.contains(extension)
              ? 'voice'
              : 'file';

      final clientId = chatService.nextClientId();
      chatService.addOptimistic(
        chatId: chat.id,
        senderId: userId,
        clientId: clientId,
        content: name,
        fileId: fileId,
        fileType: fileType,
      );

      if (!ws.sendFile(chat.id, fileId, fileType, clientId, name: name)) {
        chatService.markFailed(chat.id, clientId);
        _showError('Файл загружен, но сообщение не отправлено — нет связи');
      }
    } on ApiException catch (e) {
      _showError(e.message);
    } catch (e) {
      _showError('Не удалось отправить файл');
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _openFile(Message message) async {
    final fileId = message.fileId;
    if (fileId == null) return;

    final auth = context.read<AuthService>();
    final api = context.read<ApiConfig>();
    final token = auth.token;
    if (token == null) return;

    if (message.isImage) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _ImageViewer(
            url: api.fileUri(fileId).toString(),
            headers: api.authHeaders(token),
            title: message.content,
          ),
        ),
      );
      return;
    }

    final chatService = context.read<ChatService>();
    try {
      final saved = await chatService.downloadFile(fileId, message.content, token);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Сохранено: $saved')),
      );
    } catch (e) {
      _showError('Не удалось скачать файл');
    }
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: AtlantisColors.red),
    );
  }

  void _scrollToBottom() {
    if (!_scrollController.hasClients) return;
    _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
  }

  @override
  Widget build(BuildContext context) {
    final chat = _chat;
    if (chat == null) {
      return const Scaffold(
        body: Center(
          child: Text(
            'Чат не найден',
            style: TextStyle(color: AtlantisColors.textSecondary),
          ),
        ),
      );
    }

    final chatService = context.watch<ChatService>();
    final ws = context.watch<WsService>();
    final api = context.watch<ApiConfig>();
    final auth = context.read<AuthService>();

    final messages = chatService.messagesOf(chat.id);
    final online = ws.isOnline(chat.otherUser.id);

    // Новые сообщения — прокручиваем ленту вниз после отрисовки.
    if (messages.length != _renderedCount) {
      _renderedCount = messages.length;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToBottom());
    }

    final subtitle = _peerTyping
        ? 'печатает…'
        : online
            ? 'в сети'
            : 'не в сети';

    return Scaffold(
      appBar: PixelAppBar(
        title: chat.otherUser.username.toUpperCase(),
        subtitle: subtitle,
        subtitleColor: _peerTyping
            ? AtlantisColors.accentGold
            : online
                ? AtlantisColors.onlineGreen
                : AtlantisColors.textSecondary,
      ),
      body: Column(
        children: [
          Expanded(
            child: messages.isEmpty
                ? Center(
                    child: Text(
                      chatService.isLoadingMessages(chat.id)
                          ? 'Загружаем историю…'
                          : 'Сообщений пока нет',
                      style: const TextStyle(color: AtlantisColors.textSecondary),
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    itemCount: messages.length,
                    itemBuilder: (context, index) {
                      final message = messages[index];
                      final fileId = message.fileId;
                      return MessageBubble(
                        message: message,
                        isMine: message.senderId == auth.user?.id,
                        fileUri: fileId == null ? null : api.fileUri(fileId),
                        headers: api.authHeaders(auth.token),
                        onTapFile: () => _openFile(message),
                      );
                    },
                  ),
          ),
          if (_uploading)
            const LinearProgressIndicator(
              minHeight: 2,
              backgroundColor: AtlantisColors.bgDark,
              valueColor: AlwaysStoppedAnimation(AtlantisColors.accentGold),
            ),
          SafeArea(
            top: false,
            child: Container(
              decoration: const BoxDecoration(
                color: AtlantisColors.bgDark,
                border: Border(top: BorderSide(color: AtlantisColors.border)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
              child: Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.attach_file, color: AtlantisColors.accentBlue),
                    tooltip: 'Прикрепить файл',
                    onPressed: _uploading ? null : _attachFile,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _msgController,
                      minLines: 1,
                      maxLines: 4,
                      onChanged: _onInputChanged,
                      decoration: const InputDecoration(
                        hintText: 'Сообщение…',
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                      ),
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.send, color: AtlantisColors.accentBlue),
                    tooltip: 'Отправить',
                    onPressed: _sendMessage,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Просмотр фотографии на весь экран.
class _ImageViewer extends StatelessWidget {
  final String url;
  final Map<String, String> headers;
  final String? title;

  const _ImageViewer({required this.url, required this.headers, this.title});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(title ?? 'Фото'),
      ),
      body: Center(
        child: InteractiveViewer(
          child: Image.network(
            url,
            headers: headers,
            errorBuilder: (context, error, stack) => const Text(
              'Не удалось загрузить изображение',
              style: TextStyle(color: AtlantisColors.textSecondary),
            ),
          ),
        ),
      ),
    );
  }
}
