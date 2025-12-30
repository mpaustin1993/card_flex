/// Extracts and formats pricing information from a Cardmarket card object.
import 'package:card_flex/services/logger.dart';

class CardmarketPriceExtractor {
  /// Extracts the USD market price from a card and formats it.
  /// 
  /// Looks for `prices.tcg_player.market_price` in the card data.
  /// Handles both num and String types for market_price.
  /// 
  /// Returns formatted price string (e.g., "$1.40") or "Unavailable" if not found.
  static String extractUsdPrice(Map<String, dynamic>? card) {
    if (card == null) return 'Unavailable';
    
    try {
      final mp = card['prices']?['tcg_player']?['market_price'];
      double? usd;
      
      if (mp is num) {
        usd = mp.toDouble();
      } else if (mp is String) {
        usd = double.tryParse(mp);
      }
      
      if (usd != null) {
        final price = '\$${usd.toStringAsFixed(2)}';
        Logger.info('Cardmarket extracted mp=$mp usd=$usd price=$price');
        return price;
      } else {
        Logger.info('Cardmarket extracted mp=$mp usd=$usd price=Unavailable');
        return 'Unavailable';
      }
    } catch (e) {
      Logger.error('Failed to extract price: $e');
      return 'Unavailable';
    }
  }
}
