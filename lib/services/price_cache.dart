import 'package:card_flex/services/cardmarket_client.dart';
import 'package:card_flex/services/cardmarket_response_parser.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';
import 'package:card_flex/services/logger.dart';

class _PriceEntry {
  final String price;
  final Map<String, Map<String, Map<String, dynamic>>> gradedPrices;
  final DateTime timestamp;

  _PriceEntry(this.price, this.gradedPrices) : timestamp = DateTime.now();
}

class PriceCache {
  PriceCache._internal();

  static final PriceCache instance = PriceCache._internal();

  final Duration ttl = const Duration(hours: 24);
  final Map<String, _PriceEntry> _cache = {};
  final Map<String, Future<String>> _inFlight = {};
  
  // Rate limiting: max 2 concurrent requests, 600ms delay between requests
  final int _maxConcurrent = 2;
  int _activeRequests = 0;
  DateTime? _lastRequestTime;

  bool _isFresh(_PriceEntry e) => DateTime.now().difference(e.timestamp) < ttl;

  /// Rate-limited delay: waits until we can make a request
  Future<void> _waitForRateLimit() async {
    // Wait for concurrent limit
    while (_activeRequests >= _maxConcurrent) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
    
    // Ensure minimum delay between requests
    if (_lastRequestTime != null) {
      final elapsed = DateTime.now().difference(_lastRequestTime!);
      const minDelay = Duration(milliseconds: 600);
      if (elapsed < minDelay) {
        await Future.delayed(minDelay - elapsed);
      }
    }
  }

  Map<String, Map<String, Map<String, dynamic>>> getGradedPrices(String cardId) {
    final entry = _cache[cardId];
    if (entry != null && _isFresh(entry)) return entry.gradedPrices;
    return {};
  }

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
    await _waitForRateLimit();
    
    _activeRequests++;
    _lastRequestTime = DateTime.now();
    
    try {
      Logger.info('PriceCache: fetching price for $cardId (active: $_activeRequests)');
      final resp = await client.searchCardsById(cardId);
      final first = CardmarketResponseParser.extractFirstCard(resp);
      final price = CardmarketPriceExtractor.extractUsdPrice(first as Map<String, dynamic>?);
      final gradedPrices = CardmarketPriceExtractor.extractGradedPrices(first);
      final resolved = price ?? 'Unavailable';
      _cache[cardId] = _PriceEntry(resolved, gradedPrices);
      return resolved;
    } catch (e, st) {
      Logger.error('PriceCache fetch failed for $cardId: $e\n$st');
      _cache[cardId] = _PriceEntry('Unavailable', {});
      return 'Unavailable';
    } finally {
      _activeRequests--;
    }
  }

  /// Prefetch a list of card ids. This launches background fetches in batches
  /// to avoid overwhelming the API with too many concurrent requests.
  void prefetch(List<String> cardIds, CardmarketClient? client) {
    if (client == null) return;
    
    final needFetch = <String>[];
    for (final id in cardIds) {
      if (id.isEmpty) continue;
      final existing = _cache[id];
      if (existing != null && _isFresh(existing)) continue;
      if (_inFlight.containsKey(id)) continue; // already fetching
      needFetch.add(id);
    }
    
    if (needFetch.isEmpty) return;
    
    Logger.info('PriceCache: prefetching ${needFetch.length} cards');
    
    // Process in small batches to avoid rate limiting
    // Fire and forget - errors are logged in _fetchAndCache
    Future.microtask(() async {
      for (final id in needFetch) {
        getPrice(id, client).catchError((e) {
          // Already logged in _fetchAndCache
        });
      }
    });
  }

  /// Clear cache (useful for debugging)
  void clear() => _cache.clear();
}
