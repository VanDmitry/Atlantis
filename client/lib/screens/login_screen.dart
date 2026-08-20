import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api.dart';
import '../config/theme.dart';
import '../services/auth_service.dart';
import '../widgets/pixel_button.dart';
import '../widgets/server_button.dart';
import 'register_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    FocusScope.of(context).unfocus();
    final auth = context.read<AuthService>();
    // Успех отдельно обрабатывать не нужно: AuthGate сам покажет список чатов,
    // как только появится токен.
    await auth.login(_usernameController.text, _passwordController.text);
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final api = context.watch<ApiConfig>();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        // Настройки сервера доступны до входа: без правильного адреса
        // войти всё равно невозможно.
        actions: const [ServerSettingsButton()],
      ),
      extendBodyBehindAppBar: true,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Text(
                'ATLANTIS',
                style: TextStyle(
                  color: AtlantisColors.accentGold,
                  fontSize: 32,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 8,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'MESSENGER',
                style: TextStyle(
                  color: AtlantisColors.textSecondary,
                  fontSize: 12,
                  letterSpacing: 4,
                ),
              ),
              const SizedBox(height: 48),
              TextField(
                controller: _usernameController,
                decoration: const InputDecoration(labelText: 'Имя пользователя'),
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _passwordController,
                decoration: const InputDecoration(labelText: 'Пароль'),
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _login(),
              ),
              if (auth.error != null) ...[
                const SizedBox(height: 12),
                Text(
                  auth.error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AtlantisColors.red),
                ),
              ],
              const SizedBox(height: 24),
              PixelButton(
                text: 'ВОЙТИ',
                loading: auth.loading,
                onPressed: _login,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.pushNamed(context, RegisterScreen.route),
                child: const Text('СОЗДАТЬ АККАУНТ'),
              ),
              const SizedBox(height: 24),
              // Текущий адрес всегда на виду — это первое, что нужно проверить,
              // если вход не проходит.
              ServerAddressLine(url: api.baseUrl),
            ],
          ),
        ),
      ),
    );
  }
}
