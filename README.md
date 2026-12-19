# Card Flex

**A Flutter app that turns a phone camera into a Pokémon TCG card scanner, tracks a priced collection in the cloud, and pushes cards to companion Bluetooth display hardware.**

Point the camera at a card and Card Flex reads it with on-device OCR, works out which set and card it is, pulls live market and graded prices, and saves it to your collection. From there you can assign any card to a paired Card Flex display over Bluetooth Low Energy.

Built with Flutter, Firebase (Auth and Firestore), Google ML Kit, the Cardmarket TCG API and BLE.

---

## Features

| Area | What it does |
| --- | --- |
| **Card scanning** | Live camera preview with auto-capture, a blur and brightness check before OCR, and on-device text recognition. No image leaves the phone. |
| **Card identification** | Parses card number, set size, release year and illustrator from noisy OCR text, resolves the expansion, then queries Cardmarket for matching candidates. |
| **Pricing** | Market prices plus eBay graded prices per grading company and grade (PSA, BGS, CGC and so on), with a rate-limited, de-duplicated 24-hour price cache. |
| **Collection** | Per-user collection in Firestore with quantities, grade badges and prices. Graded copies are stored as separate entries from raw copies. |
| **Hardware devices** | BLE discovery, pairing, auto-reconnect to saved devices, and sending structured card data to the display firmware. |
| **Auth** | Firebase email and password sign-up, login and email verification. |

---

## Architecture

```
lib/
├── main.dart                     # App shell, theme, auth gate, tab navigation (IndexedStack)
├── screens/
│   ├── auth/                     # Login, sign-up, email verification
│   ├── collection/               # Collection grid, scanner flow, camera preview + auto-capture
│   └── devices/                  # Paired devices, BLE scanner, card assignment
├── services/
│   ├── card_scanner_service.dart        # OCR → parsing → expansion/artist lookup → Cardmarket candidates
│   ├── image_quality_checker.dart       # Laplacian-variance blur + luminance checks
│   ├── cardmarket_client.dart           # HTTP client with timeout + exponential backoff
│   ├── cardmarket_response_parser.dart  # Normalizes inconsistent API response shapes
│   ├── cardmarket_price_extractor.dart  # Market + graded price extraction/formatting
│   ├── price_cache.dart                 # TTL cache, in-flight de-dup, rate limiting
│   ├── firestore_service.dart           # Collection, devices, settings, reference data
│   ├── ble_service.dart                 # Singleton BLE manager over flutter_reactive_ble
│   └── logger.dart
└── widgets/
    └── card_price_tile.dart
```

Screens depend on a small set of services rather than calling Firebase, HTTP or BLE directly. Services that hold shared state (`BleService`, `PriceCache`) are singletons, and the Cardmarket client is created once at startup and passed down.

### Scanning pipeline

```
Camera frame ─► Quality gate ─► ML Kit OCR ─► Text parsing ─► Expansion lookup ─► Cardmarket search ─► User picks candidate ─► Firestore
                (blur, light)                 (number, set     (Firestore:          (by episode, or
                                               size, year,      set size + year)     by artist + number)
                                               illustrator)
```

1. **Quality gate.** Before OCR runs, the captured image is downscaled and scored for sharpness (variance of a 3×3 Laplacian) and brightness (sampled perceived luminance). Blurry or badly lit shots are rejected with a specific reason instead of producing bad results.
2. **OCR parsing.** OCR output from cards is noisy, so the parser is heuristic and covered by unit tests:
   - Card number from `46/102` fractions or the Japanese `No. 120` format.
   - Release year, including OCR-garbled years such as `I999` → `1999`.
   - Illustrator from `Illus.` lines, tolerating common misreads (`Ilus`, `llus`).
   - Card name, skipping headers (`STAGE`, `HP`, `Evolves from`) while keeping all-caps suffixes such as `VMAX`, `GX` and `VSTAR`, and names like `Mr. Mime`, `Porygon2` and `Farfetch'd`.
3. **Identification.** The set size and release year are matched against a Firestore `expansions` reference collection, then Cardmarket is queried for cards in that expansion. If the expansion can't be resolved, it falls back to looking up the illustrator in an `artists` collection and searching by card number and artist. If neither works, the user is asked to rescan.

### Pricing and API resilience

The Cardmarket API is rate-limited and sometimes slow, so pricing is layered:

- **`CardmarketClient`**: 10s request timeout, and retries with exponential backoff (1s, 2s, 4s) on `429` and `5xx` only.
- **`PriceCache`**: 24-hour TTL, de-duplication of in-flight requests (two widgets asking for the same card share one request), at most 2 concurrent requests with 600 ms spacing, and batched background prefetch when the collection loads.
- **Collection stream**: prefetches are skipped when a Firestore snapshot update doesn't introduce new cards.

### BLE device protocol

- Devices are discovered by the advertised name prefix `FLEX BOX` or the shared service UUID `4fafc201-1fb5-459e-8fcc-c5c9c331914b`.
- The app discovers GATT services, finds the writable characteristic and writes a UTF-8 payload with response:

  ```
  <cardId>|<gradingCompany>|<grade>     e.g.  12345|psa|10
  <cardId>|raw|                          ungraded card
  ```

- Paired devices and the auto-reconnect preference are stored in Firestore, so they follow the user across installs. On launch, the app tries once to reconnect silently to saved devices.

### Data model (Firestore)

```
users/{uid}/cards/{docId}        # docId = cardId for raw cards, `${cardId}_${company}_${grade}` for graded
users/{uid}/devices/{deviceId}   # paired BLE devices
users/{uid}/settings/{doc}       # e.g. autoReconnect
expansions/{expansionId}         # read-only reference data (set size, release date)
artists/{artistId}               # read-only reference data (illustrators)
```

Each card document also stores its canonical Cardmarket `cardId`, so price lookups always use the base card even for graded entries. [Security rules](firestore.rules) only allow users to read and write their own subtree, make the reference collections read-only for signed-in users, and deny everything else by default.

---

## Engineering notes

A few decisions worth calling out:

- **Graded cards are separate entries.** A PSA 10 and a raw copy of the same card are different assets with very different values. A composite document ID keeps them apart without needing a query, while price lookups still use the base card ID.
- **On-device OCR.** ML Kit runs locally, so scanning is fast, works without uploading images, and costs nothing per scan. The trade-off is noisier text, which the parsing layer and quality gate handle.
- **Performance.** Tabs use an `IndexedStack` so the BLE and collection state survive tab switches. The card picker sort is memoized, and the grading dropdowns rebuild inside a scoped `StatefulBuilder` instead of rebuilding the whole scanner screen.
- **Failing soft.** If the quality checker itself errors, the scan goes ahead instead of blocking the user. If auto-reconnect fails, it fails silently because the device may be out of range. User-facing errors appear as targeted snackbars.

---

## Tech stack

- **Framework:** Flutter / Dart 3 (Material 3)
- **Backend:** Firebase Authentication, Cloud Firestore
- **ML:** Google ML Kit Text Recognition (on-device)
- **Hardware:** `flutter_reactive_ble`
- **Imaging:** `camera`, `image_picker`, `image` (pixel-level quality analysis)
- **Data:** Cardmarket TCG API via RapidAPI
- **Platforms:** iOS and Android

---

## Getting started

### Prerequisites

- Flutter SDK (Dart `^3.10.4`)
- A Firebase project with Email/Password auth and Firestore enabled
- A RapidAPI key for the [Cardmarket TCG API](https://rapidapi.com/)
- A physical iOS or Android device (camera and BLE don't work in simulators)

### Setup

```bash
git clone <repo-url>
cd card_flex
flutter pub get
```

1. **Firebase.** Run `flutterfire configure` to generate `lib/firebase_options.dart` for your own project, then deploy the rules:
   ```bash
   firebase deploy --only firestore:rules
   ```
2. **API key.** Create a `.env` file in the project root. It is already gitignored.
   ```
   RAPIDAPI_KEY=your_rapidapi_key_here
   ```
   See [README_API.md](README_API.md) for injecting the key at build time with `--dart-define` instead.
3. **Reference data.** Card identification needs the `expansions` collection (with `cards_printed_total` / `cards_total` and `released_at`) and the `artists` collection (with `name` / `name_lower`) to be populated in Firestore.
4. **Run:**
   ```bash
   flutter run
   ```

### Tests

```bash
flutter test
```

Unit tests cover the OCR card-name heuristics (special suffixes, punctuation, gender symbols, numeric noise) and the parsing of Cardmarket price responses.

---

## Roadmap

- Finish the OCR edge cases for gender symbols (`Nidoran♀/♂`) and numeric-only lines
- Confirm whether the display firmware expects the base card ID or the composite graded ID over BLE
- Add widget and integration tests for the scanner and device flows
- Move the API key behind a backend proxy for production builds
