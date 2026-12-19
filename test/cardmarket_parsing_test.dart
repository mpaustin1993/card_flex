import 'package:flutter_test/flutter_test.dart';
import 'package:card_flex/services/cardmarket_response_parser.dart';
import 'package:card_flex/services/cardmarket_price_extractor.dart';

void main() {
  test('parsing resp.data Map extracts tcg_player market_price', () {
    final resp = {
      'data': {
        'id': 19437,
        'name': 'Charmander',
        'prices': {
          'cardmarket': {
            'currency': 'EUR',
            'lowest_near_mint': 11.99,
          },
          'tcg_player': {
            'currency': 'USD',
            'market_price': 1.4017094017094,
            'mid_price': 0.85470085470085,
          }
        }
      }
    };

    final firstCard = CardmarketResponseParser.extractFirstCard(resp);
    final price = CardmarketPriceExtractor.extractUsdPrice(firstCard as Map<String, dynamic>?);

    expect(price, '\$1.40');
  });
}
