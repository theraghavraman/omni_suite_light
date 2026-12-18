# OmniConverter Studio

[![Validate OmniConverter](https://github.com/theraghavraman/omni_suite_light/actions/workflows/local-engine-check.yml/badge.svg)](https://github.com/theraghavraman/omni_suite_light/actions/workflows/local-engine-check.yml)

A file converter and toolkit that works on your own device, so you don't have to upload a PDF, video or spreadsheet to a random website. Simple jobs run in the browser. Heavier ones (video, Office documents, ebooks, big files) go to a local engine that calls tools like FFmpeg and LibreOffice on your computer.

Live: https://theraghavraman.github.io/omni_suite_light/

## Three ways to run it

1. In the browser: open the site, pick a tab and drop a file in. Images, OCR, basic PDF work, archives and common data formats all work like this.
2. With the local engine: clone the repo and run `Omni.command` (macOS/Linux) or `Omni.bat` (Windows). The first run installs the Python packages and native tools. Then it opens `http://127.0.0.1:8765/`, and the header says **Local Engine connected**.
3. As a desktop app: an Electron build that bundles the UI, the engine and the native tools. Installers are on the [releases page](https://github.com/theraghavraman/omni_suite_light/releases). Packaging notes are in [DESKTOP_PACKAGING.md](DESKTOP_PACKAGING.md).

```bash
git clone https://github.com/theraghavraman/omni_suite_light.git
sh omni_suite_light/Omni.command
```

## What needs the local engine

| Job | Browser | Local engine |
|---|---|---|
| Images, resizing, image → PDF, OCR | yes | yes |
| Light PDF work, ZIP/GZIP | yes | yes |
| Big PDFs and archives | depends on memory | yes |
| Video and audio (FFmpeg) | limited | yes |
| PDF compress/merge/split (qpdf, Poppler) | no | yes |
| Office documents (LibreOffice) | no | yes |
| Ebooks (Calibre) | no | yes |
| Native Tesseract and ImageMagick | no | yes |

In practice: try the browser first. If a tab says it needs native processing, or the file is large, start the engine.

## What's in it

- Converters for video, audio, images, PDF, Office files, ebooks and archives.
- Data Studio: CSV/Excel/Parquet/JSON/XML and more, plus profiling and SQL dialect translation (pandas, PyArrow, DuckDB).
- Database Studio: read-only queries against SQLite, Postgres, MySQL, Oracle or ODBC.
- Batch Lab: run one operation over many files and retry only the ones that failed.
- Cleaning & privacy: dedupe and tidy up data. It also flags things that look like emails, phone numbers, PAN or Aadhaar numbers, or card numbers. It's a heuristic.
- A photo editor, find & replace inside Office files, Diagram Forge (canvas plus Mermaid), phone-to-computer file sharing, and a bridge to a local Apache Hop server ([ETL_STUDIO.md](ETL_STUDIO.md)).

## Security note

The engine only listens on `127.0.0.1:8765`, and processing requests need a token that changes on every launch. By default, it also trusts pages from `https://theraghavraman.github.io`, which is how the hosted site talks to your engine. Every project of mine on that domain shares that origin. So an XSS bug on any of those pages could reach a running engine, and the engine can run native programs. Running code is still refused unless the request comes from the engine's own page.

What I'd do:

- Close the engine when you're not using it.
- For anything sensitive, use the engine's own page at `http://localhost:8765/`.
- To cut off the hosted site completely, set `ALLOWED_ORIGINS` near the top of `omni_local_server.py` to the two loopback origins only. `OMNI_ALLOWED_ORIGINS` can add origins, but it can't remove the default one.

More in [THREAT_MODEL.md](THREAT_MODEL.md).

## Python package

The engine is packaged as `omni-converter-studio`, but it isn't on PyPI yet. From a clone of this repo, `pip install .` gives you the `omni-engine` command (`doctor`, `serve`). The package has the engine but not the UI. Use `omni-engine serve --ui /path/to/omni_suite_light` to serve both.

## If something doesn't work

- "Local Engine disconnected": check that the engine window is still open and that nothing else is using port 8765.
- A native tool is missing: run `python verify_local_environment.py`. It lists what's installed and what isn't.
- Works on Pages but local features don't: the hosted site can't run programs on your PC. You need the engine running.

Setup details for each OS are in [LOCAL_ENGINE.md](LOCAL_ENGINE.md).

## License

MIT. Third-party tools and libraries keep their own licenses. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
