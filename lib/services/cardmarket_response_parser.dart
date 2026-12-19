/// Parses various Cardmarket API response formats to extract a single card.
/// 
/// The API can return responses in different structures:
/// - List<Map> - array of cards
/// - Map with 'data' key containing List or single Map
/// - Map with 'cards' key containing List or single Map
/// - Single card object as Map
class CardmarketResponseParser {
  /// Extracts the first card from a Cardmarket API response.
  /// 
  /// Handles multiple response structures:
  /// - [resp] is List: returns first element
  /// - [resp] is Map with 'data' List: returns first element from data
  /// - [resp] is Map with 'data' Map: returns data directly
  /// - [resp] is Map with 'cards' List: returns first element from cards
  /// - [resp] is Map with 'cards' Map: returns cards directly
  /// - [resp] is Map: returns resp directly as fallback
  static Map<String, dynamic>? extractFirstCard(dynamic resp) {
    if (resp is List && resp.isNotEmpty) {
      return resp[0] as Map<String, dynamic>;
    } else if (resp is Map) {
      if (resp['data'] is List && (resp['data'] as List).isNotEmpty) {
        return (resp['data'] as List)[0] as Map<String, dynamic>;
      } else if (resp['data'] is Map && (resp['data'] as Map).isNotEmpty) {
        return resp['data'] as Map<String, dynamic>;
      } else if (resp['cards'] is List && (resp['cards'] as List).isNotEmpty) {
        return (resp['cards'] as List)[0] as Map<String, dynamic>;
      } else if (resp['cards'] is Map && (resp['cards'] as Map).isNotEmpty) {
        return resp['cards'] as Map<String, dynamic>;
      } else {
        return resp as Map<String, dynamic>;
      }
    }
    return null;
  }
}
