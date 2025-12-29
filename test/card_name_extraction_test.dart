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
}
