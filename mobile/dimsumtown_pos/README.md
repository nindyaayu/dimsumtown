# DIMSUMTOWN POS — Flutter Android

Private native Android POS application.

## Development status

This is the initial native-app shell and Bluetooth Classic printer proof-of-concept.
It does **not** yet load production products or save production transactions.

## Requirements

- Flutter SDK installed on Windows 11
- Android Studio / Android SDK
- VS Code with Flutter and Dart extensions
- Android device with USB debugging enabled

## Run

```powershell
flutter pub get
flutter doctor
flutter run
```

## Bluetooth printer

1. Pair the RPP02N in Android Settings > Bluetooth.
2. Open DIMSUMTOWN POS > printer icon.
3. Select the paired printer.
4. Tap **UJI CETAK LANGSUNG**.

The app uses Bluetooth Classic paired-device connection through `print_bluetooth_thermal`.
The exact RPP02N unit must be tested physically before treating the printer integration as validated.

## Production integration plan

The existing Apps Script backend exposes Apps Script HTML-service functions for the web UI.
Flutter cannot call `google.script.run` directly. A narrow JSON API adapter (doPost) must be designed and tested on the development branch before the Flutter app connects to production. Keep existing spreadsheet IDs, sheet layouts, and transaction functions unchanged. Do not deploy the adapter to the production Apps Script until authentication, duplicate-submit protection, and parity tests pass.

## Safety

- Do not run `setupDatabase()`.
- Do not change production spreadsheet IDs.
- Do not point this development build at production writes yet.
- Use test transactions until the API adapter is approved.
