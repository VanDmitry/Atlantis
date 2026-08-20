import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import 'config/api.dart';
import 'config/theme.dart';
import 'models/message.dart';
import 'screens/chat_list_screen.dart';
import 'screens/chat_screen.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/settings_screen.dart';
import 'services/auth_service.dart';
import 'services/chat_service.dart';
import 'services/ws_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final api = ApiConfig();
  await api.load();

  final auth = AuthService(api);
  await auth.restore();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<ApiConfig>.value(value: api),
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<ChatService>(create: (_) => ChatService(api)),
        ChangeNotifierProvider<WsService>(create: (_) => WsService(api)),
      ],
      child: const AtlantisApp(),
    ),
  );
}

class AtlantisApp extends StatelessWidget {
  const AtlantisApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Atlantis',
      theme: atlantisTheme(),
      debugShowCheckedModeBanner: false,
      home: const AuthGate(),
      routes: {
        RegisterScreen.route: (_) => const RegisterScreen(),
        SettingsScreen.route: (_) => const SettingsScreen(),
        ChatScreen.route: (_) => const ChatScreen(),
      },
    );
  }
}

/// Решает, что показывать — вход или список чатов, и держит одно
/// WebSocket-соединение на всё приложение.
///
/// Подключение живёт здесь, а не в `build`: побочные эффекты во время
/// построения дерева приводили к бесконечному циклу переподключений.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  AuthService? _auth;
  WsService? _ws;
  ChatService? _chats;

  StreamSubscription<Message>? _messageSub;
  StreamSubscription<AckEvent>? _ackSub;
  bool _wired = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_wired) return;
    _wired = true;

    _auth = context.read<AuthService>();
    _ws = context.read<WsService>();
    _chats = context.read<ChatService>();

    _auth!.addListener(_syncConnection);
    _messageSub = _ws!.messageStream.listen(_onMessage);
    _ackSub = _ws!.ackStream.listen(_onAck);

    WidgetsBinding.instance.addPostFrameCallback((_) => _syncConnection());
  }

  void _syncConnection() {
    final auth = _auth;
    final ws = _ws;
    if (auth == null || ws == null) return;

    final token = auth.token;
    if (token != null) {
      ws.connect(token);
    } else {
      ws.disconnect();
      _chats?.clear();
    }
  }

  void _onMessage(Message message) {
    _chats?.addIncoming(message);
    // Звук уведомления — только на чужие сообщения.
    if (message.senderId != _auth?.user?.id) {
      SystemSound.play(SystemSoundType.alert);
    }
  }

  void _onAck(AckEvent ack) {
    _chats?.confirm(
      chatId: ack.chatId,
      clientId: ack.clientId,
      id: ack.id,
      createdAt: ack.createdAt,
    );
  }

  @override
  void dispose() {
    _auth?.removeListener(_syncConnection);
    _messageSub?.cancel();
    _ackSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();

    if (auth.restoring) {
      return const Scaffold(
        body: Center(
          child: Text(
            'ATLANTIS',
            style: TextStyle(
              color: AtlantisColors.accentGold,
              fontSize: 28,
              fontWeight: FontWeight.bold,
              letterSpacing: 8,
            ),
          ),
        ),
      );
    }

    return auth.isLoggedIn ? const ChatListScreen() : const LoginScreen();
  }
}
