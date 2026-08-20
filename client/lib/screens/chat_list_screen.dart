import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/theme.dart';
import '../models/chat.dart';
import '../models/user.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/ws_service.dart';
import '../widgets/pixel_app_bar.dart';
import 'chat_screen.dart';
import 'settings_screen.dart';

class ChatListScreen extends StatefulWidget {
  const ChatListScreen({super.key});

  @override
  State<ChatListScreen> createState() => _ChatListScreenState();
}

class _ChatListScreenState extends State<ChatListScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final auth = context.read<AuthService>();
    final chatService = context.read<ChatService>();
    final token = auth.token;
    if (token == null) return;

    await Future.wait([
      chatService.loadChats(token),
      chatService.loadUsers(token),
    ]);
  }

  Future<void> _openNewChat(User user) async {
    final auth = context.read<AuthService>();
    final chatService = context.read<ChatService>();
    final token = auth.token;
    if (token == null) return;

    final chat = await chatService.createChat(user.id, token);
    if (!mounted) return;

    if (chat == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(chatService.lastError ?? 'Не удалось создать чат'),
          backgroundColor: AtlantisColors.red,
        ),
      );
      return;
    }

    Navigator.pushNamed(context, ChatScreen.route, arguments: chat);
  }

  void _showNewChatSheet() {
    final chatService = context.read<ChatService>();
    final auth = context.read<AuthService>();
    final candidates =
        chatService.users.where((u) => u.id != auth.user?.id).toList();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AtlantisColors.bgDark,
      isScrollControlled: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'НОВЫЙ ЧАТ',
                  style: TextStyle(
                    color: AtlantisColors.accentGold,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 2,
                  ),
                ),
              ),
              if (candidates.isEmpty)
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Text(
                    'Других пользователей пока нет.\nПусть коллеги зарегистрируются — и они появятся здесь.',
                    style: TextStyle(color: AtlantisColors.textSecondary),
                  ),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (listContext, index) {
                      final user = candidates[index];
                      return ListTile(
                        leading: CircleAvatar(
                          backgroundColor: AtlantisColors.accentBlue,
                          child: Text(
                            user.initial,
                            style: const TextStyle(color: AtlantisColors.textPrimary),
                          ),
                        ),
                        title: Text(
                          user.username,
                          style: const TextStyle(color: AtlantisColors.textPrimary),
                        ),
                        onTap: () {
                          Navigator.pop(sheetContext);
                          _openNewChat(user);
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final chatService = context.watch<ChatService>();
    final ws = context.watch<WsService>();
    final auth = context.watch<AuthService>();

    return Scaffold(
      appBar: PixelAppBar(
        title: 'ЧАТЫ',
        subtitle: ws.connected ? 'в сети' : 'подключение…',
        subtitleColor:
            ws.connected ? AtlantisColors.onlineGreen : AtlantisColors.textSecondary,
        actions: [
          IconButton(
            icon: const Icon(Icons.settings, color: AtlantisColors.accentGold),
            tooltip: 'Настройки',
            onPressed: () => Navigator.pushNamed(context, SettingsScreen.route),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        color: AtlantisColors.accentGold,
        backgroundColor: AtlantisColors.bgDark,
        child: chatService.chats.isEmpty
            ? ListView(
                children: [
                  SizedBox(height: MediaQuery.of(context).size.height * 0.3),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: Text(
                        chatService.loadingChats
                            ? 'Загружаем чаты…'
                            : 'Чатов пока нет.\nНажмите «+», чтобы начать переписку.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AtlantisColors.textSecondary),
                      ),
                    ),
                  ),
                ],
              )
            : ListView.builder(
                itemCount: chatService.chats.length,
                itemBuilder: (context, index) {
                  final chat = chatService.chats[index];
                  return _ChatTile(
                    chat: chat,
                    online: ws.isOnline(chat.otherUser.id),
                    currentUserId: auth.user?.id,
                    onTap: () => Navigator.pushNamed(
                      context,
                      ChatScreen.route,
                      arguments: chat,
                    ),
                  );
                },
              ),
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: AtlantisColors.accentBlue,
        tooltip: 'Новый чат',
        onPressed: _showNewChatSheet,
        child: const Icon(Icons.add, color: AtlantisColors.textPrimary),
      ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  final Chat chat;
  final bool online;
  final int? currentUserId;
  final VoidCallback onTap;

  const _ChatTile({
    required this.chat,
    required this.online,
    required this.currentUserId,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final last = chat.lastMessage;
    final prefix = last != null && last.senderId == currentUserId ? 'Вы: ' : '';

    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: Stack(
        children: [
          CircleAvatar(
            backgroundColor: AtlantisColors.accentBlue,
            radius: 24,
            child: Text(
              chat.otherUser.initial,
              style: const TextStyle(
                color: AtlantisColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          if (online)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: AtlantisColors.onlineGreen,
                  shape: BoxShape.circle,
                  border: Border.all(color: AtlantisColors.bgDarkest, width: 2),
                ),
              ),
            ),
        ],
      ),
      title: Text(
        chat.otherUser.username,
        style: const TextStyle(
          color: AtlantisColors.textPrimary,
          fontWeight: FontWeight.bold,
        ),
      ),
      subtitle: Text(
        last == null ? 'Сообщений пока нет' : '$prefix${last.preview}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: AtlantisColors.textSecondary),
      ),
      trailing: last == null
          ? null
          : Text(
              _formatTime(last.createdAt),
              style: const TextStyle(color: AtlantisColors.textSecondary, fontSize: 12),
            ),
    );
  }

  String _formatTime(DateTime time) {
    final now = DateTime.now();
    if (time.year == now.year && time.month == now.month && time.day == now.day) {
      return '${time.hour.toString().padLeft(2, '0')}:'
          '${time.minute.toString().padLeft(2, '0')}';
    }
    return '${time.day.toString().padLeft(2, '0')}.'
        '${time.month.toString().padLeft(2, '0')}';
  }
}
