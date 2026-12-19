# Configuring the Cardmarket / RapidAPI key

This project can use a RapidAPI key to call the Cardmarket TCG API. Do not commit secrets to the repository.

Recommended options:

- Development (easy): use a local `.env` file (gitignored) with `flutter_dotenv`.
  1. Add `flutter_dotenv` to your project: `flutter pub add flutter_dotenv`.
  2. Create a `.env` at the project root (add it to `.gitignore`):

```
RAPIDAPI_KEY=your_rapidapi_key_here
```

  3. The app loads the key via `dotenv.env['RAPIDAPI_KEY']` at runtime. This is convenient but the key will be bundled into the app if included in assets.

- Production / CI (recommended): use build-time define so secrets are injected during build and not kept in source.

  - Example build command (local or CI):

```bash
flutter build ipa --release --dart-define=RAPIDAPI_KEY=your_key_here
```

  - In code you can read this value with:

```dart
const apiKey = String.fromEnvironment('RAPIDAPI_KEY');
```

- Bundling `.env` in app assets: possible but not secure. If you choose this, add `.env` to `assets` in `pubspec.yaml` so `flutter_dotenv` can load it from the bundle.

Where to create the client:

- Create a single `CardmarketClient` in your app entry (for example in `lib/main.dart`) and pass it to services that need it (or construct it using `dotenv`/`dart-define`).

Security notes:

- Do not commit `.env` to version control. Use CI secrets or platform secret stores for production keys.
- For runtime-protected secrets consider platform-specific secure storage or backend proxies.
