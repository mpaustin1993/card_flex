import 'package:card_flex/services/cardmarket_client.dart';
import 'package:card_flex/services/cardmarket_response_parser.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';
import 'package:card_flex/services/logger.dart';

class _PriceEntry {
  final String price;
  final DateTime timestamp;

  _PriceEntry(this.price) : timestamp = DateTime.now();
}

class PriceCache {
  PriceCache._internal();

  static final PriceCache instance = PriceCache._internal();

  final Duration ttl = const Duration(hours: 24);
  final Map<String, _PriceEntry> _cache = {};
  final Map<String, Future<String>> _inFlight = {};

  bool _isFresh(_PriceEntry e) => DateTime.now().difference(e.timestamp) < ttl;

  Future<String> getPrice(String cardId, CardmarketClient? client) async {
    if (cardId.isEmpty) return 'N/A';

    final existing = _cache[cardId];
    if (existing != null && _isFresh(existing)) return existing.price;

    // If a fetch is already in-flight for this id, await it
    if (_inFlight.containsKey(cardId)) {
      try {
        final p = await _inFlight[cardId]!;
        return p;
      } catch (_) {
        // fallthrough to fetch anew
      }
    }

    if (client == null) {
      return 'N/A';
    }

    final fetch = _fetchAndCache(cardId, client);
    _inFlight[cardId] = fetch;
    try {
      final result = await fetch;
      return result;
    } finally {
      _inFlight.remove(cardId);
    }
  }

  Future<String> _fetchAndCache(String cardId, CardmarketClient client) async {
    try {
      Logger.info('PriceCache: fetching price for $cardId');
      final resp = await client.searchCardsById(cardId);
      final first = CardmarketResponseParser.extractFirstCard(resp);
      final price = CardmarketPriceExtractor.extractUsdPrice(first as Map<String, dynamic>?);
      final resolved = price ?? 'Unavailable';
      _cache[cardId] = _PriceEntry(resolved);
      return resolved;
    } catch (e, st) {
      Logger.error('PriceCache fetch failed for $cardId: $e\n$st');
      _cache[cardId] = _PriceEntry('Unavailable');
      return 'Unavailable';
    }
  }

  /// Prefetch a list of card ids. This launches background fetches but does not
  /// wait for completion.
  void prefetch(List<String> cardIds, CardmarketClient? client) {
    if (client == null) return;
    for (final id in cardIds) {
      if (id.isEmpty) continue;
      final existing = _cache[id];
      if (existing != null && _isFresh(existing)) continue;
      // start fetch but don't await
      getPrice(id, client);
    }
  }

  /// Clear cache (useful for debugging)
  void clear() => _cache.clear();
}
