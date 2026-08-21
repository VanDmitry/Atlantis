import 'package:atlantis/config/api.dart';
import 'package:atlantis/config/theme.dart';
import 'package:atlantis/screens/login_screen.dart';
import 'package:atlantis/services/auth_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

void main() {
  testWidgets('экран входа показывает форму и адрес сервера', (tester) async {
    final api = ApiConfig();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<ApiConfig>.value(value: api),
          ChangeNotifierProvider<AuthService>(create: (_) => AuthService(api)),
        ],
        child: MaterialApp(
          theme: atlantisTheme(),
          home: const LoginScreen(),
        ),
      ),
    );

    expect(find.text('ATLANTIS'), findsOneWidget);
    expect(find.text('ВОЙТИ'), findsOneWidget);
    expect(find.text('СОЗДАТЬ АККАУНТ'), findsOneWidget);

    // Кнопка настройки адреса сервера должна быть доступна до входа.
    expect(find.byIcon(Icons.dns), findsWidgets);
    expect(find.textContaining('Сервер: http://10.0.2.2:3300'), findsOneWidget);
  });
}
