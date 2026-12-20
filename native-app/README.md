# Omni Suite native app (Android and Mac)

A native rewrite of Omni Suite in Flutter. There is no web view: the app is
compiled to native ARM and x86 code, the screen is drawn on the GPU (Impeller,
on Metal or Vulkan), and heavy work goes to native engines:

| Work | Engine |
| --- | --- |
| PDF drawing, merge, split, rotate, text | PDFium (native C++) |
| JPG, WebP, HEIC encoding | Android Bitmap / HeifWriter, macOS ImageIO |
| Image decoding and scaling | Flutter engine (Skia / Impeller) |
| Text recognition | Google ML Kit on Android, Apple Vision on Mac |
| Data conversion, archives | Dart on a background CPU core |

Everything runs offline. The Mac app runs in the app sandbox with no network
permission.

## Stage 1 tools

- Data: Universal Data Converter (CSV, TSV, JSON, JSON Lines, YAML, XML, XLSX,
  Markdown, HTML, SQL)
- PDF: PDF to Images, Merge, Split & Extract, Rotate, PDF to Text, Images to PDF
- Images: Batch Converter (JPG, PNG, WebP, HEIC, BMP, TIFF, GIF), Resize
- Text recognition: Image to Text (Latin and Devanagari scripts)
- Archives: Compress (ZIP, TAR, TAR.GZ), Extract (ZIP, TAR, GZ, BZ2, XZ)

The remaining studios of the web app are being rebuilt in later stages.

## Downloads

The "Build Native Apps" workflow attaches these to each run:

- `Omni-Suite-native-android` – APK for 64-bit Android phones (Android 7 and newer)
- `Omni-Suite-native-android-32bit` – APK for older 32-bit phones
- `Omni-Suite-native-mac` – DMG for Apple silicon and Intel Macs (macOS 12+);
  the first time, right-click the app and choose Open

## Building

```sh
cd native-app
flutter pub get
flutter test                      # engine and screen tests
flutter build apk --release --split-per-abi
flutter build macos --release
```

On-device test (runs every engine on the real device and records timings):

```sh
flutter drive --profile --driver=test_driver/integration_test.dart \
  --target=integration_test/app_test.dart -d <device>
```
