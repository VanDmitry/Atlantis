import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/api.dart';
import '../models/user.dart';

/// Авторизация и сохранение сессии между запусками приложения.
class AuthService extends ChangeNotifier {
  static const _tokenKey = 'auth_token';
  static const _userKey = 'auth_user';

  final ApiConfig api;

  String? _token;
  User? _user;
  bool _loading = false;
  bool _restoring = true;
  String? _error;

  AuthService(this.api);

  String? get token => _token;
  User? get user => _user;
  bool get isLoggedIn => _token != null;
  bool get loading => _loading;

  /// Пока true — идёт восстановление сохранённой сессии, показываем заставку.
  bool get restoring => _restoring;
  String? get error => _error;

  /// Восстанавливает сессию при старте.
  ///
  /// Если сервер недоступен, сохранённый токен остаётся в силе: офлайн —
  /// не повод разлогинивать человека.
  Future<void> restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedToken = prefs.getString(_tokenKey);
      final savedUser = prefs.getString(_userKey);

      if (savedToken != null && savedUser != null) {
        _token = savedToken;
        _user = User.fromJson(json.decode(savedUser) as Map<String, dynamic>);

        try {
          final data = await api.get('/api/auth/me', token: savedToken);
          if (data is Map<String, dynamic>) {
            _user = User.fromJson(data);
            await _persist();
          }
        } on ApiException catch (e) {
          if (e.statusCode == 401) {
            await _clear();
          }
        } catch (_) {
          // Сервер недоступен — работаем с сохранённой сессией.
        }
      }
    } catch (e) {
      debugPrint('restore session error: $e');
    } finally {
      _restoring = false;
      notifyListeners();
    }
  }

  Future<bool> login(String username, String password) {
    return _authenticate('/api/auth/login', username, password);
  }

  Future<bool> register(String username, String password) {
    return _authenticate('/api/auth/register', username, password);
  }

  Future<bool> _authenticate(String path, String username, String password) async {
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final data = await api.post(path, body: {
        'username': username.trim(),
        'password': password,
      });

      if (data is! Map<String, dynamic>) {
        _error = 'Неожиданный ответ сервера';
        return false;
      }

      _token = data['token'] as String;
      _user = User.fromJson(data['user'] as Map<String, dynamic>);
      await _persist();
      return true;
    } on ApiException catch (e) {
      _error = e.message;
      return false;
    } catch (e) {
      debugPrint('auth error: $e');
      _error = 'Не удалось выполнить вход';
      return false;
    } finally {
      _loading = false;
      notifyListeners();
    }
  }

  /// Сбрасывает текст ошибки — например, при переходе между входом
  /// и регистрацией, чтобы не показывать чужое сообщение.
  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  Future<void> logout() async {
    await _clear();
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    if (_token != null) await prefs.setString(_tokenKey, _token!);
    if (_user != null) {
      await prefs.setString(_userKey, json.encode(_user!.toJson()));
    }
  }

  Future<void> _clear() async {
    _token = null;
    _user = null;
    _error = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_userKey);
  }
}
