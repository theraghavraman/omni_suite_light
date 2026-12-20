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
| Photo editing | A GPU fragment shader for light and colour, GPU blur and drawing |
| QR and barcode reading | Google ML Kit (bundled model) on Android, Apple Vision on Mac |
| Data conversion, archives, Word, EPUB | Dart on a background CPU core |
| Video encoding (H.264) | The video chip, through the system's own engine: Media3 Transformer with MediaCodec on Android, AVFoundation with VideoToolbox on macOS. FFmpeg first unpacks files that engine cannot open |
| Audio and video decoding, MP3, Opus, FLAC | FFmpeg 9.1 (LGPL build) |

Everything runs offline. The Mac app runs in the app sandbox with no network
permission.

## Stage 1 tools

- Data: Universal Data Converter (CSV, TSV, JSON, JSON Lines, YAML, XML, XLSX,
  Markdown, HTML, SQL)
- PDF: PDF to Images, Merge, Split & Extract, Rotate, PDF to Text, Images to PDF
- Images: Batch Converter (JPG, PNG, WebP, HEIC, BMP, TIFF, GIF), Resize
- Text recognition: Image to Text (Latin and Devanagari scripts)
- Archives: Compress (ZIP, TAR, TAR.GZ), Extract (ZIP, TAR, GZ, BZ2, XZ)

## Stage 2 tools

- Office: Document Converter (Word, PDF, EPUB, Markdown, HTML, text), Word to
  PDF, PDF to Word, Markdown to Word & PDF, Slides to PDF & Outline (PPTX),
  Spreadsheet to PDF, Find & Replace in Office Files (DOCX, PPTX, XLSX)
- Ebooks: EPUB to PDF, Create EPUB (EPUB 3 with a table of contents)
- Audio: Audio Converter (MP3, M4A, WAV, FLAC, Opus, OGG; cut, speed, volume,
  mono), Extract Audio from Video
- Video: Video Converter (MP4, MOV, MKV; size, quality, cut, speed, mute),
  Video to GIF

## Stage 3 tools

- Photo: Photo Editor (crop with aspect ratios, straighten, rotate, flip;
  14 light and colour adjustments; 11 filters; blur, pixelate or black out
  faces and number plates; pen, highlighter, arrow and box; text; save as JPG,
  PNG, WebP or HEIC without location data)
- QR: QR Code Maker (links, Wi-Fi, contacts, email, phone, SMS, places; dot and
  corner styles, colours, gradient, logo; PNG and SVG), QR & Barcode Scanner

The other studios of the web app (translation, local AI, SQL, BI, diagrams and
code translation) are only in the web version.

## Licences

The app is MIT licensed. It uses FFmpeg through FFmpegKit
(`ffmpeg_kit_flutter_new_audio`), which is licensed under the LGPL 3.0 and is
linked as separate shared libraries. PDF fonts are Noto Sans and Noto Sans
Devanagari (SIL Open Font License 1.1).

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
