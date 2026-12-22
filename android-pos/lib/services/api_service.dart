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

  Future<http.Response> _postFollowingGoogleRedirects(
    Uri endpoint,
    String body,
  ) async {
    final client = http.Client();
    try {
      var request = http.Request('POST', endpoint)
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/json'
        ..body = body;

      for (var attempt = 0; attempt < 6; attempt++) {
        final streamed = await client.send(request).timeout(
          const Duration(seconds: 35),
        );
        final response = await http.Response.fromStream(streamed);

        final isRedirect = response.statusCode == 301 ||
            response.statusCode == 302 ||
            response.statusCode == 303 ||
            response.statusCode == 307 ||
            response.statusCode == 308;
        if (!isRedirect) return response;

        final location = response.headers['location'];
        if (location == null || location.isEmpty) {
          throw Exception('Google Apps Script mengirim redirect tanpa alamat tujuan.');
        }

        final nextUri = endpoint.resolve(location);
        if (attempt == 5) {
          throw Exception('Terlalu banyak pengalihan dari Google Apps Script.');
        }

        // ContentService normally redirects a POST response (302) to a
        // one-time googleusercontent.com URL. Fetch that response with GET.
        if (response.statusCode == 301 ||
            response.statusCode == 302 ||
            response.statusCode == 303) {
          request = http.Request('GET', nextUri)..followRedirects = false;
        } else {
          request = http.Request('POST', nextUri)
            ..followRedirects = false
            ..headers['Content-Type'] = 'application/json'
            ..body = body;
        }
      }
      throw Exception('Tidak dapat menyelesaikan pengalihan Google Apps Script.');
    } finally {
      client.close();
    }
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

    final response = await _postFollowingGoogleRedirects(
      Uri.parse(endpoint),
      jsonEncode({
        'token': secret,
        'action': action,
        'payload': payload ?? <String, dynamic>{},
      }),
    ).timeout(const Duration(seconds: 45));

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
