import 'package:flutter_test/flutter_test.dart';
import 'package:card_flex/services/card_scanner_service.dart';

void main() {
  test('Extracts Beedrill from full OCR text', () {
    const ocr = '''STAGE 2-
Evolves from Kakuna
Beedrill
Put Beedrill on the Stage
card
80 HP e
Poison Bee Pokémon. Length: 3' 3", Weight: 65 lbs.
& Twineedle Fip 2 coins. This
attack does 30 damage times the
number of heads,
Poison Sting Flip a coin. If
heads, the Defending Pokémon is
now Poisoned.
resistance
)30
Flies at high speed and attacks using the large, venomous
stingers on its forelegs and tail. LV. 32 #15
Illus. Ken Sugimori
O1995, 96, 98 Nintendo, Creaures, GAMEFREAK. GI999 Wizards.
17/102 *
30x
40
retreat cost
A
weakness''';

    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Beedrill');
  });

  test('Prefers a short alphabetic line over stage header', () {
    const ocr = '''STAGE 1
Pidgeotto
Evolves from Pidgey
50 HP
...''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Pidgeotto');
  });

  test('Falls back to second non-empty line when heuristics fail', () {
    const ocr = '''
HEADER
Lugia
Some other text
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Lugia');
  });

  test('Extracts VMAX card names despite being uppercase', () {
    const ocr = '''STAGE 1
Charizard VMAX
330 HP
Fire type
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Charizard VMAX');
  });

  test('Extracts GX card names', () {
    const ocr = '''BASIC
Mewtwo GX
190 HP
Psychic type
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Mewtwo GX');
  });

  test('Extracts names with digits like Porygon2', () {
    const ocr = '''STAGE 1
Evolves from Porygon
Porygon2
80 HP
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Porygon2');
  });

  test('Extracts names with dots like Mr. Mime', () {
    const ocr = '''BASIC
Mr. Mime
80 HP
Psychic type
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Mr. Mime');
  });

  test('Extracts VSTAR card names', () {
    const ocr = '''STAGE 1
Arceus VSTAR
280 HP
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Arceus VSTAR');
  });

  test('Extracts EX card names (lowercase ex)', () {
    const ocr = '''BASIC
Koraidon ex
230 HP
Fighting type
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Koraidon ex');
  });

  test('Extracts Nidoran♀ with gender symbol', () {
    const ocr = '''BASIC
Nidoran♀
60 HP
Poison type
30
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Nidoran♀');
  });

  test('Extracts Nidoran♂ with gender symbol', () {
    const ocr = '''BASIC
Nidoran♂
60 HP
Poison type
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Nidoran♂');
  });

  test('Does not extract pure numbers like 30 as a name', () {
    const ocr = '''BASIC
30
40
retreat cost
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    // Should fall back, not return "30"
    expect(name, isNot('30'));
    expect(name, isNot('40'));
  });

  test('Extracts Porygon2 even with numeric lines present', () {
    const ocr = '''STAGE 1
Evolves from Porygon
Porygon2
80 HP
30
''';
    final name = CardScannerService.extractCardNameFromText(ocr);
    expect(name, 'Porygon2');
  });
}
