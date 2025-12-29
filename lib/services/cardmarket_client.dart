import 'dart:convert';
import 'package:http/http.dart' as http;

/// Simple client for the Cardmarket RapidAPI (cardmarket-api-tcg.p.rapidapi.com).
///
/// Provide your RapidAPI key to the constructor and use `get`/`searchCards`.
class CardmarketClient {
  final String apiKey;
  final String host;

  CardmarketClient({required this.apiKey, this.host = 'cardmarket-api-tcg.p.rapidapi.com'});

  Uri _buildUri(String path, [Map<String, String>? queryParameters]) {
    final p = path.startsWith('/') ? path.substring(1) : path;
    return Uri.https(host, p, queryParameters);
  }

  Future<dynamic> get(String path, {Map<String, String>? queryParameters}) async {
    final uri = _buildUri(path, queryParameters);
    final headers = {
      'X-RapidAPI-Key': apiKey,
      'X-RapidAPI-Host': host,
      'Content-Type': 'application/json',
    };

    final resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 10));
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      if (resp.body.isEmpty) return null;
      return json.decode(resp.body);
    }

    throw Exception('Cardmarket API error: ${resp.statusCode} ${resp.body}');
  }

  /// Convenience search wrapper. Adjust query format to match the API.
  Future<dynamic> searchCards(String query, {int limit = 10}) async {
    return await get('/cards', queryParameters: {'q': query, 'limit': '$limit'});
  }
}
