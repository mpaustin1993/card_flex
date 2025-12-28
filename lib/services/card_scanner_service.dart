import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:card_flex/services/firestore_service.dart';

class CardScannerService {
  final TextRecognizer _textRecognizer = TextRecognizer();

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
  String extractCardName(String ocrText) {
    // Return the second non-empty line from the OCR text when available.
    final nonEmpty = ocrText
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (nonEmpty.length >= 2) return nonEmpty[1];
    if (nonEmpty.isNotEmpty) return nonEmpty[0];
    return '';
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

      // Extract the specific lines requested:
      // - line 2 (second non-empty line) -> name (already extracted)
      // - line starting with 'Illus' -> illustrator
      // - line containing copyright symbol or 'Copyright' -> copyright
      // - last non-empty line -> lastLine
      final nonEmpty = ocrText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();

      // No illustrator/copyright/lastLine extraction — keep only needed fields

      // Extract first year >= 1999 from OCR lines (check all matches per line)
      String? releaseYear;
      final yearReg = RegExp(r"(19|20)\d{2}");
      for (var line in nonEmpty) {
        for (final ym in yearReg.allMatches(line)) {
          final y = int.tryParse(ym.group(0) ?? '0');
          if (y != null && y >= 1999) {
            releaseYear = y.toString();
            break;
          }
        }
        if (releaseYear != null) break;
      }

      // Extract expansionAmount from a fraction like "123/167" -> "167"
      String? expansionAmount;
      final fracReg = RegExp(r"(\d{1,4})/(\d{1,4})");
      for (var line in nonEmpty) {
        final fm = fracReg.firstMatch(line);
        if (fm != null && fm.groupCount >= 2) {
          expansionAmount = fm.group(2);
          break;
        }
      }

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
            final firestore = FirestoreService();
            final doc = await firestore.getExpansionByYearAndAmount(ry, ea);
            if (doc != null) {
              final data = doc.data() as Map<String, dynamic>?;
              result['expansion'] = {'id': doc.id, 'data': data};
              print('DEBUG Expansion found id=${doc.id} data=$data');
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
