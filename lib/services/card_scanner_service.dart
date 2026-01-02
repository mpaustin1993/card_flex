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

  String _capitalizeFirstLetter(String s) {
    final t = s.trim();
    if (t.isEmpty) return t;
    return t[0].toUpperCase() + t.substring(1).toLowerCase();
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

      // Extract card name
      final cardName = extractCardName(ocrText);
      Logger.debug('Extracted card name: $cardName');
      // If we couldn't extract a plausible card name, prompt a rescan
      if (cardName.trim().isEmpty) {
        Logger.info('No card name extracted from OCR; requesting rescan');
        return null;
      }

      // Display name: only first letter uppercased, rest lowercase
      final displayName = _capitalizeFirstLetter(cardName);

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
        'name': displayName,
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
                      cardData['id'] = candidate['id']?.toString() ?? '${episodeId}_$lowerName';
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
                      Logger.info('Card candidate ready to add: ${cardData['id']}');
                    } else if (candidates.length > 1) {
                      // Map each raw candidate into the shape the UI/collector expects
                      final mapped = <Map<String, dynamic>>[];
                      for (final c in candidates) {
                        final m = <String, dynamic>{};
                        m['id'] = c['id']?.toString() ?? '${episodeId}_${(c['name'] ?? '').toString().toLowerCase()}';
                        m['name'] = c['name'] ?? displayName;
                        final img = c['image'] ?? c['image_url'] ?? c['imageUrl'];
                        m['images'] = {'small': img, 'large': img};
                        m['set'] = {'name': c['episode']?['name'] ?? episodeId, 'id': c['episode']?['id'] ?? episodeId};
                        m['rarity'] = c['rarity'];
                        m['types'] = c['types'];
                        m['hp'] = c['hp'];
                        m['supertype'] = c['supertype'];
                        m['subtypes'] = c['subtypes'];
                        mapped.add(m);
                      }
                      result['multipleCandidates'] = true;
                      result['candidateCount'] = candidates.length;
                      result['candidates'] = mapped;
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
        // searching Cardmarket by card name + artist id to surface a candidate.
        if (!hasExpansion && artistId != null && _cardmarketClient != null) {
          try {
            final lowerName = displayName.toLowerCase();
            final res = await _cardmarketClient!.get('/pokemon/cards',
                queryParameters: {'search': lowerName, 'artist_id': artistId});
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
              cardData['id'] = candidate['id']?.toString() ?? '${episodeId}_$lowerName';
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
              Logger.info('Card candidate ready to add (artist search): ${cardData['id']}');
            } else if (candidates.length > 1) {
              final mapped = <Map<String, dynamic>>[];
              for (final c in candidates) {
                final m = <String, dynamic>{};
                final epId = c['episode']?['id']?.toString() ?? 'artist_${artistId}';
                m['id'] = c['id']?.toString() ?? '${epId}_${(c['name'] ?? '').toString().toLowerCase()}';
                m['name'] = c['name'] ?? displayName;
                final img = c['image'] ?? c['image_url'] ?? c['imageUrl'];
                m['images'] = {'small': img, 'large': img};
                m['set'] = {'name': c['episode']?['name'] ?? epId, 'id': c['episode']?['id'] ?? epId};
                m['rarity'] = c['rarity'];
                m['types'] = c['types'];
                m['hp'] = c['hp'];
                m['supertype'] = c['supertype'];
                m['subtypes'] = c['subtypes'];
                m['artistId'] = artistId;
                mapped.add(m);
              }
              result['multipleCandidates'] = true;
              result['candidateCount'] = candidates.length;
              result['candidates'] = mapped;
              Logger.info('Multiple cardmarket candidates found (artist search): ${candidates.length}');
            }
          } catch (e) {
            Logger.debug('Cardmarket artist search failed: $e');
          }
        }

        if (!hasExpansion && (artistId == null)) {
          Logger.info('Neither expansion nor artist found; requesting rescan');
          return null;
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
