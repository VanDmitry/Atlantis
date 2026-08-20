import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/api.dart';
import '../config/theme.dart';
import '../services/auth_service.dart';
import '../widgets/pixel_button.dart';
import '../widgets/server_button.dart';

class RegisterScreen extends StatefulWidget {
  static const String route = '/register';

  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _confirmController = TextEditingController();
  String? _localError;

  @override
  void initState() {
    super.initState();
    // Ошибка предыдущего экрана не должна встречать пользователя здесь.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AuthService>().clearError();
    });
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _confirmController.dispose();
    super.dispose();
  }

  Future<void> _register() async {
    FocusScope.of(context).unfocus();

    if (_passwordController.text != _confirmController.text) {
      setState(() => _localError = 'Пароли не совпадают');
      return;
    }
    setState(() => _localError = null);

    final auth = context.read<AuthService>();
    final ok = await auth.register(_usernameController.text, _passwordController.text);

    // Возвращаемся к корню: AuthGate уже покажет список чатов.
    if (ok && mounted) {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService>();
    final api = context.watch<ApiConfig>();
    final error = _localError ?? auth.error;

    return Scaffold(
      appBar: AppBar(
        title: const Text('РЕГИСТРАЦИЯ'),
        actions: const [ServerSettingsButton()],
      ),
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
                'НОВЫЙ АККАУНТ',
                style: TextStyle(
                  color: AtlantisColors.textSecondary,
                  fontSize: 12,
                  letterSpacing: 4,
                ),
              ),
              const SizedBox(height: 40),
              TextField(
                controller: _usernameController,
                decoration: const InputDecoration(
                  labelText: 'Имя пользователя',
                  helperText: 'от 3 до 32 символов: буквы, цифры, _ - .',
                ),
                textInputAction: TextInputAction.next,
                autocorrect: false,
                enableSuggestions: false,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _passwordController,
                decoration: const InputDecoration(
                  labelText: 'Пароль',
                  helperText: 'не короче 4 символов',
                ),
                obscureText: true,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _confirmController,
                decoration: const InputDecoration(labelText: 'Повторите пароль'),
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _register(),
              ),
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AtlantisColors.red),
                ),
              ],
              const SizedBox(height: 24),
              PixelButton(
                text: 'ЗАРЕГИСТРИРОВАТЬСЯ',
                loading: auth.loading,
                onPressed: _register,
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('НАЗАД КО ВХОДУ'),
              ),
              const SizedBox(height: 24),
              ServerAddressLine(url: api.baseUrl),
            ],
          ),
        ),
      ),
    );
  }
}
