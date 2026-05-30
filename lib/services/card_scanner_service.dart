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
    // - Return the first short line that looks like a card name
    final nonEmpty = ocrText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final skipKeywords = RegExp(
        r"\b(stage|evolves|evolves from|hp|illus|put|attack|attacks|retreat|weakness|resistance|pokemon|pokémon|lv\.|#|copyright|©|flip|coin|damage|energy|power|ability)\b",
        caseSensitive: false);

    // Known Pokemon card name suffixes that are ALL-UPPERCASE and should not
    // be discarded by the uppercase filter.
    final knownSuffixes = RegExp(
        r"\b(V|VMAX|VSTAR|VStar|GX|EX|ex|TAG TEAM|BREAK|LEGEND|LV\.?\s*X|Prism Star|Radiant|Prime)\b",
        caseSensitive: false);

    // Allow alphanumeric names (e.g. "Porygon2", "Mr. Mime", "Ho-Oh", "Farfetch'd")
    // Also allow ♀♂☆ for Nidoran♀, Nidoran♂, etc.
    // Lookahead requires at least one letter so pure-number lines (e.g. "30") are skipped.
    final namePattern = RegExp(r"^(?=.*[A-Za-zÀ-ÖØ-öø-ÿ])[A-Za-zÀ-ÖØ-öø-ÿ0-9♀♂☆'\-\. ]{2,45}$");

    // Only search the first portion of lines — card names are always near the
    // top of the card. Searching further risks matching illustrator names,
    // attack descriptions, etc.
    final searchLimit = nonEmpty.length < 8 ? nonEmpty.length : 8;

    for (var i = 0; i < searchLimit; i++) {
      final line = nonEmpty[i];
      if (line.length > 45) continue; // likely descriptive
      if (skipKeywords.hasMatch(line)) continue;
      final trimmed = line.trim();

      // Skip lines that are purely numeric (HP values, damage, etc.)
      if (RegExp(r'^\d+[x]?$').hasMatch(trimmed)) continue;

      // Skip lines that are ALL UPPERCASE — often headers or labels —
      // UNLESS the line matches a known card suffix pattern (VMAX, GX, etc.)
      if (trimmed.toUpperCase() == trimmed &&
          trimmed.contains(RegExp(r'[A-Z]')) &&
          !knownSuffixes.hasMatch(trimmed)) {
        continue;
      }

      if (namePattern.hasMatch(trimmed)) return _cleanCardName(trimmed);
    }

    // Fallback to previous behavior
    if (nonEmpty.length >= 2) return _cleanCardName(nonEmpty[1]);
    if (nonEmpty.isNotEmpty) return _cleanCardName(nonEmpty[0]);
    return '';
  }

  /// Post-process an extracted card name:
  /// - Strip trailing non-ASCII characters that OCR commonly produces from
  ///   garbled gender symbols (♀/♂) or other diacritics appended to the name.
  static String _cleanCardName(String name) {
    var cleaned = name.trim();

    // Remove any trailing non-ASCII characters (and optional leading whitespace
    // before them). These are almost always OCR artifacts from symbols like ♀♂.
    cleaned = cleaned.replaceFirst(RegExp(r'\s*[^\x00-\x7E]+$'), '');

    return cleaned.trim();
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

  String _capitalizeFirstLetter(String s) {
    final t = s.trim();
    if (t.isEmpty) return t;
    return t[0].toUpperCase() + t.substring(1).toLowerCase();
  }

  String? _extractReleaseYearFromLines(List<String> lines) {
    String? releaseYear;
    // Match standard years (1999, 2024, etc.)
    final yearReg = RegExp(r"(19|20)\d{2}");
    // Match OCR-garbled years where leading digits are misread as letters
    // e.g. "I999" → 1999, "O2024" → 2024, "l999" → 1999, "I9I5" won't match (not >= 1999)
    final garbledYearReg = RegExp(r"[IlO|](9\d{2}|0\d{2})");
    for (var line in lines) {
      // Try standard match first
      for (final ym in yearReg.allMatches(line)) {
        final y = int.tryParse(ym.group(0) ?? '0');
        if (y != null && y >= 1999) {
          releaseYear = y.toString();
          break;
        }
      }
      if (releaseYear != null) break;

      // Try garbled match: replace leading letter with the likely digit
      for (final gm in garbledYearReg.allMatches(line)) {
        final matched = gm.group(0) ?? '';
        if (matched.isEmpty) continue;
        // Replace leading I/l/| with 1, O with 0
        final firstChar = matched[0];
        final digit = (firstChar == 'O') ? '0' : '1';
        final corrected = digit + matched.substring(1);
        final y = int.tryParse(corrected);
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
    final fracReg = RegExp(r"(\d{1,4})\s*/\s*(\d{1,4})");
    for (var line in lines) {
      final fm = fracReg.firstMatch(line);
      if (fm != null && fm.groupCount >= 2) {
        expansionAmount = fm.group(2);
        break;
      }
    }
    return expansionAmount;
  }

  String? _extractCardNumberFromLines(List<String> lines) {
    String? cardNumber;
    // First try the fraction format (e.g., "46/102" or "46 / 102")
    final fracReg = RegExp(r"(\d{1,4})\s*/\s*(\d{1,4})");
    for (var line in lines) {
      final fm = fracReg.firstMatch(line);
      if (fm != null && fm.groupCount >= 1) {
        cardNumber = fm.group(1);
        break;
      }
    }

    // If not found, try Japanese format (e.g., "No 120" or "No. 120")
    if (cardNumber == null) {
      final noReg = RegExp(r"\bNo\.?\s*(\d{1,4})\b", caseSensitive: false);
      for (var line in lines) {
        final nm = noReg.firstMatch(line);
        if (nm != null && nm.groupCount >= 1) {
          cardNumber = nm.group(1);
          break;
        }
      }
    }

    return cardNumber;
  }

  String? _extractIllustratorFromLines(List<String> lines) {
    String? illustrator;
    final illustratorReg = RegExp(r"\b(?:Illus|Ilus|llus|lus)\.?\s*(.+)", caseSensitive: false);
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

      // Parse and extract details from OCR text using helpers
      final nonEmpty = _parseNonEmptyLines(ocrText);

      // Extract card number (number before the slash, e.g. "123" from "123/456")
      final cardNumber = _extractCardNumberFromLines(nonEmpty);
      Logger.debug('Extracted card number: $cardNumber');

      // If we couldn't extract a card number, return partial result
      if (cardNumber == null || cardNumber.trim().isEmpty) {
        Logger.info('No card number extracted from OCR; returning partial result');
        return {
          'partialResult': true,
          'name': null,
          'rawText': ocrText,
          'message': 'Could not read the card number. Try a clearer photo.',
        };
      }

      // Also extract card name for fallback display purposes
      final cardName = extractCardName(ocrText);
      final displayName = _capitalizeFirstLetter(cardName);

      final releaseYear = _extractReleaseYearFromLines(nonEmpty);
      // Temporary debug: log extracted release year to validate OCR parsing
      Logger.info('extracted releaseYear=$releaseYear');
      final expansionAmount = _extractExpansionAmountFromLines(nonEmpty);
      Logger.info('extracted expansionAmount=$expansionAmount');
      final illustrator = _extractIllustratorFromLines(nonEmpty);
      Logger.info('extracted illustrator=$illustrator');

      final result = <String, dynamic>{
        'name': displayName,
        'cardNumber': cardNumber,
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
                    final res = await _cardmarketClient!.get('/pokemon/cards',
                        queryParameters: {'card_number': cardNumber, 'episode_id': episodeId});
                    result['cardmarketCards'] = res;
                    Logger.info('Cardmarket search returned: $res');

                    // Normalize candidates from response (could be List, or Map with 'data'/'cards').
                    final List<Map<String, dynamic>> candidates = [];
                    if (res is List) {
                      for (final r in res) {
                        if (r is Map<String, dynamic>) candidates.add(Map<String, dynamic>.from(r));
                      }
                    } else if (res is Map) {
                      if (res['data'] is List) {
                        for (final r in (res['data'] as List)) {
                          if (r is Map<String, dynamic>) candidates.add(Map<String, dynamic>.from(r));
                        }
                      } else if (res['cards'] is List) {
                        for (final r in (res['cards'] as List)) {
                          if (r is Map<String, dynamic>) candidates.add(Map<String, dynamic>.from(r));
                        }
                      } else {
                        candidates.add(Map<String, dynamic>.from(res));
                      }
                    }

                    if (candidates.length == 1) {
                      final candidate = candidates[0];
                      final cardData = <String, dynamic>{};
                      cardData['id'] = candidate['id']?.toString() ?? '${episodeId}_$cardNumber';
                      cardData['name'] = candidate['name'] ?? displayName;
                      final imageUrl = candidate['image'] ?? candidate['image_url'] ?? candidate['imageUrl'];
                      cardData['images'] = {'small': imageUrl, 'large': imageUrl};
                      cardData['set'] = {'name': candidate['episode']?['name'] ?? episodeId, 'id': candidate['episode']?['id'] ?? episodeId};
                      cardData['rarity'] = candidate['rarity'];
                      cardData['types'] = candidate['types'];
                      cardData['hp'] = candidate['hp'];
                      cardData['supertype'] = candidate['supertype'];
                      cardData['subtypes'] = candidate['subtypes'];
                      result['cardToAdd'] = cardData;
                      result['canAddToCollection'] = true;
                      result['name'] = cardData['name']; // Update result name to match API response
                      Logger.info('Card candidate ready to add: ${cardData['id']}');
                    } else if (candidates.length > 1) {
                      // Map each raw candidate into the shape the UI/collector expects
                      final mapped = <Map<String, dynamic>>[];
                      for (final c in candidates) {
                        final m = <String, dynamic>{};
                        m['id'] = c['id']?.toString() ?? '${episodeId}_$cardNumber';
                        m['name'] = c['name'] ?? displayName;
                        final img = c['image'] ?? c['image_url'] ?? c['imageUrl'];
                        m['images'] = {'small': img, 'large': img};
                        m['set'] = {'name': c['episode']?['name'] ?? episodeId, 'id': c['episode']?['id'] ?? episodeId};
                        m['rarity'] = c['rarity'];
                        m['types'] = c['types'];
                        m['hp'] = c['hp'];
                        m['supertype'] = c['supertype'];
                        m['subtypes'] = c['subtypes'];
                        m['prices'] = c['prices'];
                        mapped.add(m);
                      }
                      result['multipleCandidates'] = true;
                      result['candidateCount'] = candidates.length;
                      result['candidates'] = mapped;
                      result['name'] = mapped.isNotEmpty ? mapped[0]['name'] : displayName; // Use first candidate's name
                      Logger.info('Multiple cardmarket candidates found: ${candidates.length}');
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

        // If expansion wasn't resolved, try resolving the illustrator to an
        // artist id in Firestore. If neither expansion nor artist id can be
        // resolved, ask the user to rescan.
        final hasExpansion = result.containsKey('expansion') && result['expansion'] != null;
        String? artistId;
        if (!hasExpansion) {
          if (illustrator != null && illustrator.trim().isNotEmpty) {
            try {
              final firestore = FirestoreService();
              artistId = await firestore.getArtistIdByName(illustrator);
              result['artistId'] = artistId;
              Logger.info('Artist lookup: illustrator=$illustrator artistId=$artistId');
            } catch (e) {
              Logger.debug('Artist lookup failed: $e');
            }
          }
        }

        // If we found an artist id and have a Cardmarket client, try
        // searching Cardmarket by card number + artist id to surface a candidate.
        if (!hasExpansion && artistId != null && _cardmarketClient != null) {
          try {
            final res = await _cardmarketClient!.get('/pokemon/cards',
                queryParameters: {'card_number': cardNumber, 'artist_id': artistId});
            result['cardmarketCards'] = res;
            Logger.info('Cardmarket search by artist returned: $res');

            final List<Map<String, dynamic>> candidates = [];
            if (res is List) {
              for (final r in res) {
                if (r is Map<String, dynamic>) candidates.add(Map<String, dynamic>.from(r));
              }
            } else if (res is Map) {
              if (res['data'] is List) {
                for (final r in (res['data'] as List)) {
                  if (r is Map<String, dynamic>) candidates.add(Map<String, dynamic>.from(r));
                }
              } else if (res['cards'] is List) {
                for (final r in (res['cards'] as List)) {
                  if (r is Map<String, dynamic>) candidates.add(Map<String, dynamic>.from(r));
                }
              } else {
                candidates.add(Map<String, dynamic>.from(res));
              }
            }

            if (candidates.length == 1) {
              final candidate = candidates[0];
              final cardData = <String, dynamic>{};
              final episodeId = candidate['episode']?['id']?.toString() ?? 'artist_${artistId}';
              cardData['id'] = candidate['id']?.toString() ?? '${episodeId}_$cardNumber';
              cardData['name'] = candidate['name'] ?? displayName;

              final imageUrl = candidate['image'] ?? candidate['image_url'] ?? candidate['imageUrl'];
              cardData['images'] = {
                'small': imageUrl,
                'large': imageUrl,
              };

              cardData['set'] = {
                'name': candidate['episode']?['name'] ?? episodeId,
                'id': candidate['episode']?['id'] ?? episodeId,
              };

              cardData['rarity'] = candidate['rarity'];
              cardData['types'] = candidate['types'];
              cardData['hp'] = candidate['hp'];
              cardData['supertype'] = candidate['supertype'];
              cardData['subtypes'] = candidate['subtypes'];
              cardData['artistId'] = artistId;

              result['cardToAdd'] = cardData;
              result['canAddToCollection'] = true;
              result['name'] = cardData['name']; // Update result name to match API response
              Logger.info('Card candidate ready to add (artist search): ${cardData['id']}');
            } else if (candidates.length > 1) {
              final mapped = <Map<String, dynamic>>[];
              for (final c in candidates) {
                final m = <String, dynamic>{};
                final epId = c['episode']?['id']?.toString() ?? 'artist_${artistId}';
                m['id'] = c['id']?.toString() ?? '${epId}_$cardNumber';
                m['name'] = c['name'] ?? displayName;
                final img = c['image'] ?? c['image_url'] ?? c['imageUrl'];
                m['images'] = {'small': img, 'large': img};
                m['set'] = {'name': c['episode']?['name'] ?? epId, 'id': c['episode']?['id'] ?? epId};
                m['rarity'] = c['rarity'];
                m['types'] = c['types'];
                m['hp'] = c['hp'];
                m['supertype'] = c['supertype'];
                m['subtypes'] = c['subtypes'];
                m['prices'] = c['prices'];
                m['artistId'] = artistId;
                mapped.add(m);
              }
              result['multipleCandidates'] = true;
              result['candidateCount'] = candidates.length;
              result['candidates'] = mapped;
              result['name'] = mapped.isNotEmpty ? mapped[0]['name'] : displayName; // Use first candidate's name
              Logger.info('Multiple cardmarket candidates found (artist search): ${candidates.length}');
            }
          } catch (e) {
            Logger.debug('Cardmarket artist search failed: $e');
          }
        }

        if (!hasExpansion && (artistId == null)) {
          Logger.info('Neither expansion nor artist found; returning partial result');
          result['partialResult'] = true;
          result['message'] = 'Could not match this card to a known set. You can search manually.';
        }

        // If we have a card candidate and an artist id, attach it and prefer
        // the displayName when mapping the candidate's name.
        if (result.containsKey('cardToAdd') && result['cardToAdd'] is Map<String, dynamic>) {
          final cardData = result['cardToAdd'] as Map<String, dynamic>;
          if (cardData['name'] == null || (cardData['name'] as String).trim().isEmpty) {
            cardData['name'] = displayName;
          }
          if (result.containsKey('artistId') && result['artistId'] != null) {
            cardData['artistId'] = result['artistId'];
            Logger.info('Attaching artistId to cardToAdd: ${result['artistId']}');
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
