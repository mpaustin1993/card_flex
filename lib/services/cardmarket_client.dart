import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:card_flex/services/logger.dart';

/// Simple client for the Cardmarket RapidAPI (cardmarket-api-tcg.p.rapidapi.com).
///
/// Provide your RapidAPI key to the constructor and use `get`/`searchCards`.
class CardmarketClient {
  final String apiKey;
  final String host;

  CardmarketClient({required this.apiKey, this.host = 'cardmarket-api-tcg.p.rapidapi.com'});

  /// Creates a [CardmarketClient] from environment variables.
  ///
  /// Checks `dotenv.env['RAPIDAPI_KEY']` first, then `String.fromEnvironment('RAPIDAPI_KEY')`.
  /// Returns `null` if no key is found.
  static CardmarketClient? fromEnv({String? host}) {
    final dotKey = dotenv.env['RAPIDAPI_KEY'];
    const defineKey = String.fromEnvironment('RAPIDAPI_KEY');
    final key = (dotKey != null && dotKey.isNotEmpty) ? dotKey : (defineKey.isNotEmpty ? defineKey : null);
    if (key == null) return null;
    return CardmarketClient(apiKey: key, host: host ?? 'cardmarket-api-tcg.p.rapidapi.com');
  }

  Uri _buildUri(String path, [Map<String, String>? queryParameters]) {
    final p = path.startsWith('/') ? path.substring(1) : path;
    return Uri.https(host, p, queryParameters);
  }

  Future<dynamic> get(String path, {Map<String, String>? queryParameters}) async {
    final uri = _buildUri(path, queryParameters);
    Logger.info('CardmarketClient GET ${uri.toString()}');
    final headers = {
      'X-RapidAPI-Key': apiKey,
      'X-RapidAPI-Host': host,
      'Content-Type': 'application/json',
    };

    const maxRetries = 3;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      final resp = await http.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        if (resp.body.isEmpty) return null;
        return json.decode(resp.body);
      }

      // Retry on 429 (rate limit) or 5xx (server error), but not on other errors
      if ((resp.statusCode == 429 || resp.statusCode >= 500) && attempt < maxRetries) {
        final delay = Duration(milliseconds: 1000 * (1 << attempt)); // 1s, 2s, 4s
        Logger.info('CardmarketClient retrying in ${delay.inMilliseconds}ms (attempt ${attempt + 1}/$maxRetries, status=${resp.statusCode})');
        await Future.delayed(delay);
        continue;
      }

      throw Exception('Cardmarket API error: ${resp.statusCode} ${resp.body}');
    }

    // Should not reach here, but just in case
    throw Exception('Cardmarket API error: max retries exceeded for $path');
  }

  /// Convenience search wrapper. Adjust query format to match the API.
  Future<dynamic> searchCards(String query, {int limit = 10}) async {
    return await get('/pokemon/cards', queryParameters: {'q': query, 'limit': '$limit'});
  }

  /// Fetch a card by an ID embedded in the route. Tries several common
  /// id-based endpoint patterns and returns the first successful response.
  Future<dynamic> searchCardsById(String id) async {
    final path = '/pokemon/cards/$id';
    try {
      Logger.debug('CardmarketClient requesting $path for id="$id"');
      final resp = await get(path);
      Logger.debug('CardmarketClient success for $path; response type=${resp.runtimeType}');
      return resp;
    } catch (e) {
      Logger.error('CardmarketClient request failed for $path: $e');
      rethrow;
    }
  }
}
