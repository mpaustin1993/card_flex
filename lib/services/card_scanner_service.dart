import 'dart:io';
import 'package:card_flex/services/logger.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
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

  /// (removed) Pokemon TCG API helper — not used anymore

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

  String? _extractIllustratorFromLines(List<String> lines) {
    String? illustrator;
    final illustratorReg = RegExp(r"Illus\.\s*(.+)", caseSensitive: false);
    for (var line in lines) {
      final im = illustratorReg.firstMatch(line);
      if (im != null && im.groupCount >= 1) {
        illustrator = im.group(1)?.trim();
        break;
      }
    }
    return illustrator;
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
      Logger.debug('OCR Text: $ocrText');

      // Extract card name
      final cardName = extractCardName(ocrText);
      Logger.debug('Extracted card name: $cardName');

      // Parse and extract details from OCR text using helpers
      final nonEmpty = _parseNonEmptyLines(ocrText);
      final releaseYear = _extractReleaseYearFromLines(nonEmpty);
      // Temporary debug: log extracted release year to validate OCR parsing
      Logger.info('extracted releaseYear=$releaseYear');
      final expansionAmount = _extractExpansionAmountFromLines(nonEmpty);
      Logger.info('extracted expansionAmount=$expansionAmount');
      final illustrator = _extractIllustratorFromLines(nonEmpty);
      Logger.info('extracted illustrator=$illustrator');

      final result = <String, dynamic>{
        'name': cardName,
        'releaseYear': releaseYear,
        'expansionAmount': expansionAmount,
        'illustrator': illustrator,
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
              Logger.info('Expansion found id=${expansion['id']} data=${expansion['data']}');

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
                    Logger.info('Cardmarket search returned: $res');

                    // Try to pick the best candidate from the Cardmarket response
                    dynamic candidate;
                    if (res == null) {
                      candidate = null;
                    } else if (res is List && res.isNotEmpty) {
                      candidate = res[0];
                    } else if (res is Map) {
                      if (res['data'] is List && (res['data'] as List).isNotEmpty) {
                        candidate = res['data'][0];
                      } else if (res['cards'] is List && (res['cards'] as List).isNotEmpty) {
                        candidate = res['cards'][0];
                      } else {
                        candidate = res;
                      }
                    }

                    // If we have a candidate map, map it into the shape expected
                    // by FirestoreService.addCardToCollection and attempt to save it.
                    if (candidate is Map<String, dynamic>) {
                      final cardData = <String, dynamic>{};

                      // Map fields from Cardmarket's `data` object shape.
                      cardData['id'] = candidate['id']?.toString() ?? '${episodeId}_$lowerName';
                      cardData['name'] = candidate['name'] ?? cardName;

                      // Cardmarket provides a single `image` URL; use it for both sizes.
                      final imageUrl = candidate['image'] ?? candidate['image_url'] ?? candidate['imageUrl'];
                      cardData['images'] = {
                        'small': imageUrl,
                        'large': imageUrl,
                      };

                      // Episode/expansion info sits under `episode` in the response.
                      cardData['set'] = {
                        'name': candidate['episode']?['name'] ?? episodeId,
                        'id': candidate['episode']?['id'] ?? episodeId,
                      };

                      cardData['rarity'] = candidate['rarity'];
                      cardData['types'] = candidate['types'];
                      cardData['hp'] = candidate['hp'];
                      cardData['supertype'] = candidate['supertype'];
                      cardData['subtypes'] = candidate['subtypes'];

                      // Do NOT automatically add the card to Firestore here.
                      // Instead expose the mapped `cardData` so the UI can add
                      // the card when the user taps the Add Collection button.
                      result['cardToAdd'] = cardData;
                      result['canAddToCollection'] = true;
                      Logger.info('Card candidate ready to add: ${cardData['id']}');
                    }
                  }
                } catch (e) {
                  Logger.debug('Cardmarket query failed: $e');
                }
              }
            } else {
              Logger.debug('No expansion found for $ry / $ea');
              result['expansion'] = null;
            }
          }
            }

        // If expansionAmount couldn't be extracted, try to resolve artist id by illustrator name
        if (expansionAmount == null && illustrator != null && illustrator.isNotEmpty) {
          try {
            final firestore = FirestoreService();
            final artistId = await firestore.getArtistIdByName(illustrator);
            result['artistId'] = artistId;
            Logger.info('Artist lookup: illustrator=$illustrator artistId=$artistId');
          } catch (e) {
            Logger.debug('Artist lookup failed: $e');
          }
        }

      return result;
    } catch (e) {
      Logger.error('Error processing card: $e');
      return null;
    }
  }

  void dispose() {
    _textRecognizer.close();
  }

  /// Helper: Adds a mapped card candidate to the user's collection.
  /// Returns true on success, false on failure.
  Future<bool> addCandidateToCollection(Map<String, dynamic>? cardData) async {
    if (cardData == null) return false;
    try {
      final firestore = FirestoreService();
      await firestore.addCardToCollection(cardData);
      return true;
    } catch (e) {
      Logger.debug('addCandidateToCollection failed: $e');
      return false;
    }
  }
}
