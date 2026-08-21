import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api.dart';
import '../config/theme.dart';
import '../services/auth_service.dart';
import '../services/chat_service.dart';
import '../services/ws_service.dart';
import '../widgets/pixel_app_bar.dart';

/// Настройки соединения. Экран открывается и без авторизации —
/// адрес сервера нужно задать до первого входа.
class SettingsScreen extends StatefulWidget {
  static const String route = '/settings';

  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _urlController;
  bool _checking = false;
  bool? _reachable;

  @override
  void initState() {
    super.initState();
    _urlController = TextEditingController(text: context.read<ApiConfig>().baseUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _reachable = null;
    });
    final ok = await ApiConfig.checkServer(_urlController.text);
    if (!mounted) return;
    setState(() {
      _checking = false;
      _reachable = ok;
    });
  }

  Future<void> _save() async {
    final api = context.read<ApiConfig>();
    final auth = context.read<AuthService>();
    final ws = context.read<WsService>();

    await api.setBaseUrl(_urlController.text);
    if (!mounted) return;

    _urlController.text = api.baseUrl;

    // Соединение поднимаем заново — уже к новому адресу.
    final token = auth.token;
    ws.disconnect();
    if (token != null) ws.connect(token);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Адрес сохранён: ${api.baseUrl}')),
    );
  }

  Future<void> _logout() async {
    final auth = context.read<AuthService>();
    final chats = context.read<ChatService>();
    final ws = context.read<WsService>();

    ws.disconnect();
    chats.clear();
    await auth.logout();

    if (!mounted) return;
    // Возврат к корню: AuthGate покажет экран входа.
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final ws = context.watch<WsService>();

    return Scaffold(
      appBar: const PixelAppBar(title: 'НАСТРОЙКИ'),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'АДРЕС СЕРВЕРА',
            style: TextStyle(
              color: AtlantisColors.accentGold,
              fontSize: 12,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _urlController,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            decoration: const InputDecoration(
              hintText: 'http://192.168.1.100:3300',
              helperText: 'Эмулятор: http://10.0.2.2:3300 · телефон: адрес компьютера в сети',
              helperMaxLines: 3,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _checking ? null : _check,
                  icon: _checking
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.network_check, size: 18),
                  label: const Text('ПРОВЕРИТЬ'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: _save,
                  child: const Text('СОХРАНИТЬ'),
                ),
              ),
            ],
          ),
          if (_reachable != null) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Icon(
                  _reachable! ? Icons.check_circle : Icons.error,
                  size: 16,
                  color: _reachable! ? AtlantisColors.onlineGreen : AtlantisColors.red,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _reachable!
                        ? 'Сервер отвечает'
                        : 'Сервер не отвечает. Проверьте адрес, порт и сеть.',
                    style: TextStyle(
                      color: _reachable! ? AtlantisColors.onlineGreen : AtlantisColors.red,
                    ),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 32),
          const Divider(color: AtlantisColors.border),
          const SizedBox(height: 16),
          Row(
            children: [
              Icon(
                ws.connected ? Icons.bolt : Icons.bolt_outlined,
                size: 16,
                color: ws.connected ? AtlantisColors.onlineGreen : AtlantisColors.textSecondary,
              ),
              const SizedBox(width: 8),
              Text(
                ws.connected ? 'Реальное время: подключено' : 'Реальное время: нет связи',
                style: const TextStyle(color: AtlantisColors.textSecondary),
              ),
            ],
          ),
          if (auth.user != null) ...[
            const SizedBox(height: 16),
            Text(
              'Вы вошли как ${auth.user!.username}',
              style: const TextStyle(color: AtlantisColors.textSecondary),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: AtlantisColors.red),
                onPressed: _logout,
                child: const Text('ВЫЙТИ'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
