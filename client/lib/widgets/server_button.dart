import 'package:flutter/material.dart';

import '../config/theme.dart';
import '../screens/settings_screen.dart';

/// Кнопка настройки адреса сервера. Доступна и до входа в аккаунт.
class ServerSettingsButton extends StatelessWidget {
  const ServerSettingsButton({super.key});

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.dns, color: AtlantisColors.accentGold),
      tooltip: 'Адрес сервера',
      onPressed: () => Navigator.pushNamed(context, SettingsScreen.route),
    );
  }
}

/// Строка с текущим адресом сервера — нажатие открывает настройки.
class ServerAddressLine extends StatelessWidget {
  final String url;

  const ServerAddressLine({super.key, required this.url});

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      onPressed: () => Navigator.pushNamed(context, SettingsScreen.route),
      icon: const Icon(Icons.dns, size: 14, color: AtlantisColors.textSecondary),
      label: Text(
        'Сервер: $url',
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: AtlantisColors.textSecondary,
          fontSize: 12,
        ),
      ),
    );
  }
}
