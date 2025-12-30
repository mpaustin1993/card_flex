import 'package:flutter_test/flutter_test.dart';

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

    dynamic firstCard;
    if (resp is List && resp.isNotEmpty) {
      firstCard = resp[0];
    } else if (resp is Map) {
      if (resp['data'] is List && (resp['data'] as List).isNotEmpty) {
        firstCard = (resp['data'] as List)[0];
      } else if (resp['data'] is Map && (resp['data'] as Map).isNotEmpty) {
        firstCard = resp['data'];
      } else if (resp['cards'] is List && (resp['cards'] as List).isNotEmpty) {
        firstCard = (resp['cards'] as List)[0];
      } else if (resp['cards'] is Map && (resp['cards'] as Map).isNotEmpty) {
        firstCard = resp['cards'];
      } else {
        firstCard = resp;
      }
    }

    double? usd;
    final mp = firstCard?['prices']?['tcg_player']?['market_price'];
    if (mp is num) usd = mp.toDouble();
    else if (mp is String) usd = double.tryParse(mp);

    final price = usd != null ? '\$${usd.toStringAsFixed(2)}' : 'Unavailable';

    expect(price, '\$1.40');
  });
}
