# Changelog

All notable changes to Redmark Forge / Omni Suite are documented here.

This project follows [Semantic Versioning](https://semver.org/): `MAJOR.MINOR.PATCH`.
The platform version is shown in the home screen and is aligned with `package.json`.
Release tags should use the matching `vMAJOR.MINOR.PATCH` format.

## [Unreleased]

### Added
- Offline apps for Android (APK) and Mac (DMG/ZIP) in `offline-app/`, built by the "Build Offline Apps" workflow. Every library, font, the AI runtime and the Private RAG embedding model are bundled, so the Studio works with no internet connection.

### Fixed
- Universal Data: CSV fields with line breaks inside quotes now parse correctly, blank coordinates no longer plot at 0,0, `lat`/`latitude` and `lon`/`lng`/`longitude` columns are all recognised, and GeoJSON lines and shapes are kept on export.
- Universal Data: exporting with no records or no coordinates now shows a clear message instead of an empty or broken file.
- Private RAG: Clear index no longer crashes when browser storage is blocked; it explains why instead.
- Image Tools: the results grid no longer throws an error when showing converted images.
- Desktop sidebar: Diagram Forge, Office Tools and File Sharing now sit inside their groups, and the System heading shows on a visible item.
- Mobile: the floating "Back to Studios" button no longer covers page content.
- Universal Format Workbench: the file picker is visible again, and the format list, status and preview are styled.
- Universal Data: the status line now confirms each loaded file and row count.
- Universal Format Workbench: GeoJSON files no longer fail to open; they show a map and one row per feature, and GeoJSON to CSV exports one row per feature.
- Universal Format Workbench: table cells holding lists or objects show as JSON text instead of breaking the preview.
- Universal Data: the Inspect table has spaced, readable columns, and a file with no rows says so instead of calling it binary data.
- Asset version tags bumped so returning visitors load the fixed files.

## [1.0.0] - 2026-10-10

### Added
- Established a single visible platform release version, **1.0.0**, aligned with `package.json`.
- Added this changelog as the canonical user-facing release history.
- Wired the static Omni contract audit into GitHub Actions so it runs on pushes and pull requests.

### Platform
- Documented the platform capability layer under version 1.0.0 instead of the conflicting 0.5 label.
- Preserved the existing Local Engine contract, environment inventory checks, and conversion workflows.

### Validation
- CI now invokes `.github/scripts/omni_contract_audit.py` in the native-engine validation workflow.
- The audit's success still depends on the workflow run; adding the step does not itself prove the audit passes.
