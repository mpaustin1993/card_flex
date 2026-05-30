/// Extracts and formats pricing information from a Cardmarket card object.
import 'package:card_flex/services/logger.dart';

class CardmarketPriceExtractor {
  /// Extracts all available eBay graded prices from a card, keyed by grading company.
  /// Only companies and grades that have actual data are included.
  /// Grades within each company are sorted descending (10 → 1).
  /// Example: { 'psa': { '10': {'median_price': 490.85, 'sample_size': 5}, ... }, 'bgs': {...} }
  static Map<String, Map<String, Map<String, dynamic>>> extractGradedPrices(Map<String, dynamic>? card) {
    if (card == null) return {};
    try {
      final graded = card['prices']?['ebay']?['graded'];
      if (graded is! Map) return {};
      final result = <String, Map<String, Map<String, dynamic>>>{};
      for (final companyEntry in (graded as Map).entries) {
        final company = companyEntry.key.toString();
        final grades = companyEntry.value;
        if (grades is! Map) continue;
        final gradeMap = <String, Map<String, dynamic>>{};
        for (final gradeEntry in (grades as Map).entries) {
          final grade = gradeEntry.key.toString();
          final data = gradeEntry.value;
          if (data is! Map) continue;
          final raw = data['median_price'];
          double? price;
          if (raw is num) price = raw.toDouble();
          else if (raw is String) price = double.tryParse(raw);
          if (price == null) continue;
          final size = data['sample_size'];
          gradeMap[grade] = {
            'median_price': price,
            'sample_size': size is num ? size.toInt() : 0,
          };
        }
        if (gradeMap.isNotEmpty) {
          result[company] = Map.fromEntries(
            gradeMap.entries.toList()
              ..sort((a, b) => (int.tryParse(b.key) ?? 0).compareTo(int.tryParse(a.key) ?? 0)),
          );
        }
      }
      return result;
    } catch (_) {
      return {};
    }
  }

  /// Formats a graded price entry for display, e.g. "$490.85".
  static String formatGradePrice(Map<String, dynamic> gradeData) {
    final price = gradeData['median_price'];
    if (price is double) return '\$${price.toStringAsFixed(2)}';
    return 'Unavailable';
  }

  // Approximate EUR → USD conversion rate.
  static const double _eurToUsd = 1.08;

  /// Extracts the raw (ungraded) market price from a card, converting EUR to USD where needed.
  /// Reads `prices.tcg_player.market_price` and checks the currency field.
  /// Returns formatted price string (e.g., "$456.20") or "Unavailable" if not found.
  static String extractUsdPrice(Map<String, dynamic>? card) {
    if (card == null) return 'Unavailable';
    try {
      final tcg = card['prices']?['tcg_player'];
      final mp = tcg?['market_price'];
      final currency = tcg?['currency']?.toString().toUpperCase();
      double? value;
      if (mp is num) value = mp.toDouble();
      else if (mp is String) value = double.tryParse(mp);
      if (value != null) {
        if (currency == 'EUR') value *= _eurToUsd;
        final price = '\$${value.toStringAsFixed(2)}';
        Logger.info('Cardmarket extracted mp=$mp currency=$currency usd=$value price=$price');
        return price;
      }
      Logger.info('Cardmarket extracted mp=$mp price=Unavailable');
      return 'Unavailable';
    } catch (e) {
      Logger.error('Failed to extract price: $e');
      return 'Unavailable';
    }
  }
}
