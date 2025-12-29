import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:card_flex/services/firestore_service.dart';
import 'package:card_flex/services/cardmarket_client.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

class CardScannerService {
  final TextRecognizer _textRecognizer = TextRecognizer();
  final CardmarketClient? _cardmarketClient;

  CardScannerService({CardmarketClient? cardmarketClient}) : _cardmarketClient = cardmarketClient ?? (() {
        final dotKey = dotenv.env['RAPIDAPI_KEY'];
        const defineKey = String.fromEnvironment('RAPIDAPI_KEY');
        final key = (dotKey != null && dotKey.isNotEmpty) ? dotKey : (defineKey.isNotEmpty ? defineKey : null);
        return key != null ? CardmarketClient(apiKey: key) : null;
      })();

  /// Extract text from image using ML Kit
  Future<String> extractTextFromImage(String imagePath) async {
    final inputImage = InputImage.fromFilePath(imagePath);
    final RecognizedText recognizedText =
        await _textRecognizer.processImage(inputImage);

    return recognizedText.text;
  }

  /// Search for Pokemon card using Pokemon TCG API
  Future<Map<String, dynamic>?> searchPokemonCard(String cardName) async {
    try {
      // Pokemon TCG API endpoint
      final url = Uri.parse(
          'https://api.pokemontcg.io/v2/cards?q=name:"$cardName"&pageSize=1');

      final response = await http.get(url);

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['data'] != null && (data['data'] as List).isNotEmpty) {
          return data['data'][0] as Map<String, dynamic>;
        }
      }
    } catch (e) {
      print('Error searching for card: $e');
    }
    return null;
  }

  /// Clean and extract likely card name from OCR text
  static String extractCardNameFromText(String ocrText) {
    // Heuristic extraction:
    // - Split into non-empty lines
    // - Skip lines that are clearly headers/labels (STAGE, Evolves from, HP, Illus, etc.)
    // - Return the first short alphabetic-ish line (typical card name like "Beedrill")
    final nonEmpty = ocrText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final skipKeywords = RegExp(r"\b(stage|evolves|evolves from|hp|illus|put|attack|attacks|retreat|weakness|resistance|pokemon|pokémon|lv\.|#|copyright|©)\b",
        caseSensitive: false);

    final namePattern = RegExp(r"^[A-Za-zÀ-ÖØ-öø-ÿ'\- ]{2,40}$");

    for (var line in nonEmpty) {
      if (line.length > 40) continue; // likely descriptive
      if (skipKeywords.hasMatch(line)) continue;
      final trimmed = line.trim();

      // Skip lines that are ALL UPPERCASE — often headers or labels (e.g. "HEADER", "STAGE 1")
      if (trimmed.toUpperCase() == trimmed && trimmed.contains(RegExp(r'[A-Z]'))) continue;

      if (namePattern.hasMatch(trimmed)) return trimmed;
    }

    // Fallback to previous behavior
    if (nonEmpty.length >= 2) return nonEmpty[1];
    if (nonEmpty.isNotEmpty) return nonEmpty[0];
    return '';
  }

  // Instance wrapper for backwards compatibility
  String extractCardName(String ocrText) => CardScannerService.extractCardNameFromText(ocrText);

  // Helpers to break out parsing logic from `processCardImage`.
  List<String> _parseNonEmptyLines(String ocrText) {
    return ocrText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
  }

  String? _extractReleaseYearFromLines(List<String> lines) {
    String? releaseYear;
    final yearReg = RegExp(r"(19|20)\d{2}");
    for (var line in lines) {
      for (final ym in yearReg.allMatches(line)) {
        final y = int.tryParse(ym.group(0) ?? '0');
        if (y != null && y >= 1999) {
          releaseYear = y.toString();
          break;
        }
      }
      if (releaseYear != null) break;
    }
    return releaseYear;
  }

  String? _extractExpansionAmountFromLines(List<String> lines) {
    String? expansionAmount;
    final fracReg = RegExp(r"(\d{1,4})/(\d{1,4})");
    for (var line in lines) {
      final fm = fracReg.firstMatch(line);
      if (fm != null && fm.groupCount >= 2) {
        expansionAmount = fm.group(2);
        break;
      }
    }
    return expansionAmount;
  }

  Future<Map<String, dynamic>?> _lookupExpansion(int ry, int ea) async {
    // First try Firestore lookup as before
    final firestore = FirestoreService();
    final doc = await firestore.getExpansionByYearAndAmount(ry, ea);
    if (doc != null) {
      final data = doc.data() as Map<String, dynamic>?;
      return {'id': doc.id, 'data': data};
    }

    // If not found and Cardmarket client is available, consider using it
    if (_cardmarketClient != null) {
      try {
        final res = await _cardmarketClient!.searchCards('year:$ry AND amount:$ea', limit: 1);
        if (res != null) return {'id': 'cardmarket', 'data': res};
      } catch (_) {
        // ignore cardmarket errors for now
      }
    }

    return null;
  }

  /// Process scanned card image
  Future<Map<String, dynamic>?> processCardImage(String imagePath) async {
    try {
      // Extract text from image
      final ocrText = await extractTextFromImage(imagePath);
      print('OCR Text: $ocrText');

      // Extract card name
      final cardName = extractCardName(ocrText);
      print('Extracted card name: $cardName');

      // Parse and extract details from OCR text using helpers
      final nonEmpty = _parseNonEmptyLines(ocrText);
      final releaseYear = _extractReleaseYearFromLines(nonEmpty);
      // Temporary debug: log extracted release year to validate OCR parsing
      print('INFO extracted releaseYear=$releaseYear');
      final expansionAmount = _extractExpansionAmountFromLines(nonEmpty);
      print('INFO extracted expansionAmount=$expansionAmount');

      final result = <String, dynamic>{
        'name': cardName,
        'releaseYear': releaseYear,
        'expansionAmount': expansionAmount,
        'rawText': ocrText,
      };

        // If we have both a release year and expansion amount, try to look up
        // the matching expansion document and attach it to the result.
        if (releaseYear != null && expansionAmount != null) {
          final ry = int.tryParse(releaseYear);
          final ea = int.tryParse(expansionAmount);
          if (ry != null && ea != null) {
            final expansion = await _lookupExpansion(ry, ea);
            if (expansion != null) {
              result['expansion'] = expansion;
              print('INFO Expansion found id=${expansion['id']} data=${expansion['data']}');

              // If a Cardmarket client is configured, query the Cardmarket
              // API for matching cards in the found expansion (episode).
              if (_cardmarketClient != null) {
                try {
                  // Use the expansion document id as the Cardmarket episode id
                  final episodeId = expansion['id']?.toString();

                  if (episodeId != null && episodeId.isNotEmpty) {
                    final lowerName = (cardName ?? '').toLowerCase();
                    final res = await _cardmarketClient!.get('/pokemon/cards',
                        queryParameters: {'search': lowerName, 'episode_id': episodeId});
                    result['cardmarketCards'] = res;
                    print('INFO Cardmarket search returned: $res');
                  }
                } catch (e) {
                  print('DEBUG Cardmarket query failed: $e');
                }
              }
            } else {
              print('DEBUG No expansion found for $ry / $ea');
              result['expansion'] = null;
            }
          }
        }

      return result;
    } catch (e) {
      print('Error processing card: $e');
      return null;
    }
  }

  void dispose() {
    _textRecognizer.close();
  }
}
