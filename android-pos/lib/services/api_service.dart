import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class PosApi {
  static const _urlKey = 'gas_web_app_url';
  static const _tokenKey = 'android_api_token';

  Future<String> get url async =>
      (await SharedPreferences.getInstance()).getString(_urlKey) ?? '';

  Future<String> get token async =>
      (await SharedPreferences.getInstance()).getString(_tokenKey) ?? '';

  Future<void> saveConfig({required String url, required String token}) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_urlKey, url.trim());
    await p.setString(_tokenKey, token.trim());
  }

  Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic>? payload,
  ]) async {
    final endpoint = await url;
    final secret = await token;
    if (endpoint.isEmpty || !endpoint.startsWith('https://script.google.com/')) {
      throw Exception('URL Web App Google Apps Script belum diatur.');
    }
    if (secret.isEmpty) throw Exception('Token API Android belum diatur.');

    final response = await http
        .post(
          Uri.parse(endpoint),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'token': secret,
            'action': action,
            'payload': payload ?? <String, dynamic>{},
          }),
        )
        .timeout(const Duration(seconds: 35));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Server merespons HTTP ${response.statusCode}.');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw Exception('Format respons server tidak dikenali.');
    }
    if (decoded['ok'] != true) {
      throw Exception(decoded['error']?.toString() ?? 'Permintaan gagal.');
    }
    final data = decoded['data'];
    return data is Map<String, dynamic>
        ? data
        : {'value': data};
  }
}
