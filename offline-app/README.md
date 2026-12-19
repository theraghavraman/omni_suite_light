# Omni Suite offline apps (Android and Mac)

Omni Suite packaged as installable apps that work with no internet connection. The apps
run the same Studio UI as the website; every library, font, the AI runtime and the
Private RAG embedding model are stored inside the app.

| Platform | Built as | How it is made |
| --- | --- | --- |
| Android 8.0 and newer | `Omni-Suite-<version>-android.apk` | Capacitor (the Studio runs in the system WebView from files inside the APK) |
| Mac (Apple silicon or Intel), macOS 12 Monterey and newer | `Omni-Suite-<version>-mac-arm64.dmg` / `-mac-x64.dmg` | Electron (the Studio is served from a private `app://` address inside the app) |

## Get the apps

Run the **Build Offline Apps (Android + Mac)** workflow (Actions tab, or push a change
under `offline-app/`). Each run attaches:

- `Omni-Suite-android-apk` – the Android APK
- `Omni-Suite-mac-apple-silicon` – DMG for Apple silicon Macs (M1 and newer, `arm64`)
- `Omni-Suite-mac-intel` – DMG for Intel Macs (`x64`)
- `android-offline-test` / `mac-offline-test` – results of the offline self-test

## Install

**Android**
1. Copy the APK to the phone and open it.
2. Allow "Install unknown apps" for the app you opened it with when Android asks.
3. The APK is debug-signed. To update later, install the new APK over it; if Android
   says the signature does not match, uninstall the old app first.

Exports (converted files, PDFs, ZIPs) are saved to `Documents/Omni Suite` and the share
sheet opens so you can send or save them elsewhere.

**Mac**
1. Open the DMG that matches your Mac (`arm64` for Apple silicon M1–M4, `x64` for Intel)
   and drag **Omni Suite** to Applications.
2. The app is not notarized by Apple, so the first time: right-click (or Control-click)
   Omni Suite in Applications and choose **Open**, then **Open** again. If macOS still
   blocks it, go to **System Settings → Privacy & Security** and click **Open Anyway**.

## What works offline

Everything that runs in the browser version: documents, PDF tools, OCR (bundled
languages), spreadsheets and Universal Data, images (HEIC, TIFF, GIF, AVIF), audio and
video conversion, archives (7-Zip), SQLite, Parquet, Diagram Forge, Office Tools, QR
codes, Photo Editor and Private RAG search with the bundled embedding model.

## What still needs internet

- Optional AI models that are downloaded on first use: Gemma 3 270M chat, DeepSeek
  Coder, Hindi–English translation, background removal, depth maps and Whisper
  speech-to-text. After one download on a connection they keep working offline.
- Features that talk to online services by design: GitHub repository sync into Private
  RAG, Bring Data In from web APIs, the social media link resolver and the cloud engine.

## What these apps do not include

The Python **Local Engine** (native ffmpeg, LibreOffice, Calibre and similar tools) is
not part of the offline apps. Features that need it say that the Local Engine is not
running. It can't run on Android; on a Mac you can still use the separate desktop
installer from the main project for those features.

## Build locally

```bash
python3 prepare_offline.py          # once, in the repository root
cd offline-app && npm ci
npm run mac:dist                    # Mac: DMGs in offline-app/dist
npm run android:prepare             # Android: then build in offline-app/android
(cd android && ./gradlew assembleDebug)
```

Needs Node.js 24, and for Android, JDK 21 and the Android SDK.
