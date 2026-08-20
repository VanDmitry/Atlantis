import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

/// Адрес сервера и тонкий HTTP-слой поверх него.
///
/// Адрес задаётся пользователем на экране настроек (доступном ещё до входа)
/// и сохраняется между запусками.
class ApiConfig extends ChangeNotifier {
  /// 10.0.2.2 — это «хост-машина» с точки зрения эмулятора Android.
  static const String defaultBaseUrl = 'http://10.0.2.2:3000';
  static const String _prefsKey = 'server_url';
  static const Duration timeout = Duration(seconds: 15);

  String _baseUrl = defaultBaseUrl;

  String get baseUrl => _baseUrl;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_prefsKey);
    if (saved != null && saved.trim().isNotEmpty) {
      _baseUrl = normalizeUrl(saved);
    }
  }

  Future<void> setBaseUrl(String url) async {
    _baseUrl = normalizeUrl(url);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsKey, _baseUrl);
    notifyListeners();
  }

  /// Приводит введённое пользователем к рабочему виду:
  /// дописывает схему и убирает хвостовые слэши.
  static String normalizeUrl(String raw) {
    var url = raw.trim();
    if (url.isEmpty) return defaultBaseUrl;
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      url = 'http://$url';
    }
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    return url;
  }

  Uri uri(String path) => Uri.parse('$_baseUrl$path');

  Uri fileUri(String fileId) => uri('/api/files/$fileId');

  Map<String, String> authHeaders(String? token) {
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  String get wsUrl {
    final parsed = Uri.parse(_baseUrl);
    final scheme = parsed.scheme == 'https' ? 'wss' : 'ws';
    final port = parsed.hasPort ? ':${parsed.port}' : '';
    return '$scheme://${parsed.host}$port/ws';
  }

  Future<dynamic> get(String path, {String? token}) async {
    return _send(() => http.get(uri(path), headers: authHeaders(token)));
  }

  Future<dynamic> post(
    String path, {
    Map<String, dynamic>? body,
    String? token,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json; charset=utf-8',
      ...authHeaders(token),
    };
    return _send(
      () => http.post(uri(path), headers: headers, body: json.encode(body ?? {})),
    );
  }

  Future<dynamic> _send(Future<http.Response> Function() request) async {
    try {
      final response = await request().timeout(timeout);
      return _decode(response);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException(0, 'Сервер не отвечает. Проверьте адрес в настройках.');
    } catch (e) {
      debugPrint('network error: $e');
      throw ApiException(0, 'Нет связи с сервером. Проверьте адрес в настройках.');
    }
  }

  /// Сервер всегда отвечает JSON-ом, ошибки — в виде `{"error": "..."}`.
  /// Тело читаем как UTF-8 явно: без этого http-пакет разберёт кириллицу
  /// как latin-1 и сообщения превратятся в кракозябры.
  dynamic _decode(http.Response response) {
    dynamic decoded;
    if (response.bodyBytes.isNotEmpty) {
      try {
        decoded = json.decode(utf8.decode(response.bodyBytes));
      } catch (_) {
        decoded = null;
      }
    }

    if (response.statusCode >= 400) {
      final message = decoded is Map && decoded['error'] is String
          ? decoded['error'] as String
          : 'Ошибка сервера (${response.statusCode})';
      throw ApiException(response.statusCode, message);
    }

    return decoded;
  }

  /// Проверка произвольного адреса — нужна экрану настроек, чтобы можно было
  /// убедиться в доступности сервера до сохранения адреса.
  static Future<bool> checkServer(String rawUrl) async {
    final url = normalizeUrl(rawUrl);
    try {
      final response = await http
          .get(Uri.parse('$url/api/health'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return false;
      final decoded = json.decode(utf8.decode(response.bodyBytes));
      return decoded is Map && decoded['status'] == 'ok';
    } catch (e) {
      debugPrint('checkServer($url) failed: $e');
      return false;
    }
  }

  /// Проверка связи с текущим сохранённым адресом.
  Future<bool> ping() async {
    try {
      final data = await get('/api/health');
      return data is Map && data['status'] == 'ok';
    } catch (_) {
      return false;
    }
  }
}

class ApiException implements Exception {
  final int statusCode;
  final String message;

  ApiException(this.statusCode, this.message);

  @override
  String toString() => message;
}
