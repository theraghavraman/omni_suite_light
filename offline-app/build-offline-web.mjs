#!/usr/bin/env node
/*
 * Omni Suite offline app — web bundle builder (offline-app/build-offline-web.mjs)
 *
 * Builds offline-app/www/: the same Studio UI that GitHub Pages serves, with every
 * library, font, WebAssembly runtime and the RAG embedding model stored locally, so
 * the Android (Capacitor) and Mac (Electron) apps work with no internet connection.
 *
 * The repository's own files are copied unchanged; only the copies in www/ get their
 * CDN addresses swapped for local paths. Every swap is checked: if the source no
 * longer contains a string this script expects, the build stops instead of shipping
 * an app that quietly reaches for the network.
 *
 *   python3 prepare_offline.py                 # pinned vendor/ assets (once)
 *   cd offline-app && npm ci
 *   node build-offline-web.mjs [--target=android|mac|web] [--skip-models] [--smoke]
 */
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { build as esbuild } from 'esbuild';

const HERE = path.dirname(fileURLToPath(import.meta.url));
const REPO = path.resolve(HERE, '..');
const WWW = path.join(HERE, 'www');
const CACHE = path.join(HERE, '.cache');
const args = new Set(process.argv.slice(2));
const target = ([...args].find(a => a.startsWith('--target=')) || '--target=web').split('=')[1];
const smoke = args.has('--smoke'); // test builds only: run the offline self-test on start
const skipModels = args.has('--skip-models');

const STATIC_SUFFIXES = new Set(['.html', '.js', '.css', '.mjs', '.svg', '.ico', '.png', '.jpg', '.jpeg', '.webp', '.woff', '.woff2', '.ttf']);

const TRANSFORMERS = '@huggingface/transformers@4.3.0';
const ORT_WEB = 'onnxruntime-web@1.31.0-dev.20260914-8d85527a0'; // the exact build transformers.js 4.3.0 bundles
const EMBED_MODEL = 'Xenova/all-MiniLM-L6-v2';
const EMBED_FILES = ['config.json', 'tokenizer.json', 'tokenizer_config.json', 'special_tokens_map.json', 'onnx/model_quantized.onnx'];

const log = (...m) => console.log('[offline-web]', ...m);
const fail = m => { console.error('[offline-web] ERROR:', m); process.exit(1); };

function rm(p) { fs.rmSync(p, { recursive: true, force: true }); }
function mkdirp(p) { fs.mkdirSync(p, { recursive: true }); }
function copy(src, dst) { mkdirp(path.dirname(dst)); fs.copyFileSync(src, dst); }
function sha256(p) { return createHash('sha256').update(fs.readFileSync(p)).digest('hex'); }

/* ---------- npm packages (fetched with `npm pack`, so nothing runs install scripts) ---------- */
function npmPackage(spec) {
  const key = spec.replace(/[^a-zA-Z0-9.@-]+/g, '_');
  const dir = path.join(CACHE, key);
  const done = path.join(dir, '.ok');
  if (fs.existsSync(done)) return path.join(dir, 'package');
  rm(dir); mkdirp(dir);
  const out = execFileSync('npm', ['pack', spec, '--silent', '--pack-destination', dir], { encoding: 'utf8' }).trim().split('\n').pop();
  execFileSync('tar', ['xzf', path.join(dir, out), '-C', dir]);
  fs.rmSync(path.join(dir, out));
  fs.writeFileSync(done, spec);
  return path.join(dir, 'package');
}
function fromPackage(spec, files, destDir) {
  const root = npmPackage(spec);
  for (const [src, dst] of files) {
    const from = path.join(root, src);
    if (!fs.existsSync(from)) fail(`${spec} has no ${src}`);
    copy(from, path.join(destDir, dst ?? src));
  }
}

/* ---------- 1. copy the Studio UI ---------- */
function copyStudio() {
  rm(WWW); mkdirp(WWW);
  for (const name of fs.readdirSync(REPO)) {
    const p = path.join(REPO, name);
    if (fs.statSync(p).isFile() && STATIC_SUFFIXES.has(path.extname(name).toLowerCase())) copy(p, path.join(WWW, name));
  }
  const vendorManifest = path.join(REPO, 'vendor', 'OFFLINE_ASSETS.txt');
  if (!fs.existsSync(vendorManifest)) fail('vendor/ is missing. Run `python3 prepare_offline.py` in the repository first.');
  fs.cpSync(path.join(REPO, 'vendor'), path.join(WWW, 'vendor'), { recursive: true });
  fs.cpSync(path.join(REPO, 'knowledge-base'), path.join(WWW, 'knowledge-base'), { recursive: true });
  for (const doc of ['LICENSE', 'THIRD_PARTY_NOTICES.md']) copy(path.join(REPO, doc), path.join(WWW, doc));
}

/* ---------- 2. libraries the UI still fetched from CDNs ---------- */
async function vendorExtras() {
  const npm = path.join(WWW, 'vendor', 'npm');

  // Transformers.js (self-contained build) + the matching ONNX Runtime WebAssembly files.
  fromPackage(TRANSFORMERS, [['dist/transformers.js', 'transformers.js'], ['LICENSE', 'LICENSE']], path.join(npm, 'transformers'));
  fromPackage(ORT_WEB, [
    ['dist/ort-wasm-simd-threaded.asyncify.mjs', 'ort-wasm-simd-threaded.asyncify.mjs'],
    ['dist/ort-wasm-simd-threaded.asyncify.wasm', 'ort-wasm-simd-threaded.asyncify.wasm'],
  ], path.join(npm, 'transformers'));
  // The onnxruntime-web package ships no LICENSE file; its package.json declares MIT.
  fs.writeFileSync(path.join(npm, 'transformers', 'ORT-LICENSE'), `ONNX Runtime Web (${ORT_WEB}) is distributed under the MIT License.

MIT License

Copyright (c) Microsoft Corporation

Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the "Software"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit persons to whom the Software is furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
`);
  fs.writeFileSync(path.join(npm, 'transformers', 'index.mjs'), `// Omni Suite offline app: Transformers.js configured to use files stored inside the app.
export * from './transformers.js';
import { env } from './transformers.js';
env.allowLocalModels = true;
// A path, not a full https:// URL: Transformers.js only looks for local files first when
// the model path is not an http(s) address (Android serves the app from https://localhost).
env.localModelPath = new URL('../../../models/', import.meta.url).pathname;
// Files inside the app: skip byte-range probes (Android's app server does not answer
// them) and report a missing optional file as "not found" rather than a network error.
const MODELS = env.localModelPath;
const plainFetch = env.fetch || globalThis.fetch.bind(globalThis);
env.fetch = async (url, options = {}) => {
  if (!String(url).startsWith(MODELS)) return plainFetch(url, options);
  const headers = new Headers(options.headers || {});
  headers.delete('Range');
  try { return await plainFetch(url, { ...options, headers }); }
  catch (err) { return new Response(null, { status: 404, statusText: 'Not Found' }); }
};
env.backends.onnx.wasm.wasmPaths = {
  mjs: new URL('./ort-wasm-simd-threaded.asyncify.mjs', import.meta.url).href,
  wasm: new URL('./ort-wasm-simd-threaded.asyncify.wasm', import.meta.url).href,
};
`);

  // 7-Zip WebAssembly (loads 7zz.wasm next to itself).
  fromPackage('7z-wasm@1.2.0', [['7zz.es6.js'], ['7zz.wasm'], ['License.txt'], ['unRarLicense.txt']], path.join(npm, '7z-wasm'));

  // Parquet reader/writer: bundled into single ES modules (the CDN served them as +esm bundles).
  for (const [name, entry] of [['hyparquet', 'hyparquet'], ['hyparquet-writer', 'hyparquet-writer']]) {
    await esbuild({
      stdin: { contents: `export * from '${entry}';`, resolveDir: HERE, loader: 'js' },
      bundle: true, format: 'esm', platform: 'browser', target: 'es2020', minify: true, legalComments: 'eof',
      outfile: path.join(npm, `${name}.mjs`), logLevel: 'warning',
    });
  }

  // Audio, image and video converters (they load these on first use). Same paths as on the
  // CDN, under vendor/npm/, so the studios only need their CDN base pointed here.
  for (const [spec, file] of [
    ['lamejs@1.2.1', 'lame.min.js'],
    ['mp4-muxer@5.1.3', 'build/mp4-muxer.js'],
    ['webm-muxer@5.0.3', 'build/webm-muxer.js'],
    ['pako@1.0.11', 'dist/pako.min.js'],
    ['utif@3.1.0', 'UTIF.js'],
    ['heic2any@0.0.4', 'dist/heic2any.min.js'],
    ['gifenc@1.0.3', 'dist/gifenc.esm.js'],
    ['mediabunny@1.58.1', 'dist/bundles/mediabunny.min.mjs'],
  ]) {
    const root = npmPackage(spec);
    const lic = fs.readdirSync(root).find(f => /^licen[cs]e/i.test(f));
    fromPackage(spec, [[file], ...(lic ? [[lic]] : [])], path.join(npm, spec));
  }
  // AVIF encoder: bundled into one ES module plus its WebAssembly file.
  await esbuild({
    stdin: { contents: `export * from '@jsquash/avif/encode.js';`, resolveDir: HERE, loader: 'js' },
    bundle: true, format: 'esm', platform: 'browser', target: 'es2020', minify: true, legalComments: 'eof',
    outfile: path.join(npm, '@jsquash/avif@2.1.1/encode.bundle.mjs'), logLevel: 'warning',
  });
  for (const f of ['codec/enc/avif_enc.wasm', 'LICENSE']) copy(path.join(HERE, 'node_modules/@jsquash/avif', f), path.join(npm, '@jsquash/avif@2.1.1', f));

  // fontkit + regenerator runtime (Unicode PDF writer) and the PDF fonts it embeds.
  fromPackage('@pdf-lib/fontkit@1.1.1', [['dist/fontkit.umd.min.js', 'fontkit.umd.min.js']], path.join(npm, 'fontkit'));
  fromPackage('regenerator-runtime@0.14.1', [['runtime.js']], path.join(npm, 'regenerator-runtime'));
  const docsJs = fs.readFileSync(path.join(REPO, 'omni_browser_docs.js'), 'utf8');
  const fontPaths = new Set([...docsJs.matchAll(/'([a-z-]+@[\d.]+\/[^']+\.ttf)'/g)].map(m => m[1]));
  if (fontPaths.size < 10) fail('Could not find the PDF font list in omni_browser_docs.js');
  for (const rel of fontPaths) {
    const [pkgAt, ...rest] = rel.split('/');
    fromPackage(`@expo-google-fonts/${pkgAt}`, [[rest.join('/'), rest.join('/')]], path.join(npm, '@expo-google-fonts', pkgAt));
  }

  // UI fonts (GitHub Pages loads them from Google Fonts): same families from Fontsource.
  const fontsDir = path.join(WWW, 'vendor', 'fonts');
  const css = ['/* Omni Suite offline app: UI fonts stored in the app (Fontsource, SIL Open Font License). */'];
  for (const [pkg, weights] of [['@fontsource/bricolage-grotesque@5.3.2', [600, 800]], ['@fontsource/figtree@5.3.1', [400, 500, 600]], ['@fontsource/fira-code@5.3.1', [400, 500]]]) {
    const root = npmPackage(pkg);
    for (const w of weights) {
      let text = fs.readFileSync(path.join(root, `${w}.css`), 'utf8');
      text = text.replace(/,\s*url\(\.\/files\/[^)]+\.woff\) format\('woff'\)/g, '');
      for (const m of text.matchAll(/url\(\.\/files\/([^)]+\.woff2)\)/g)) copy(path.join(root, 'files', m[1]), path.join(fontsDir, m[1]));
      css.push(text.replace(/url\(\.\/files\//g, 'url(./'));
    }
    if (fs.existsSync(path.join(root, 'LICENSE'))) copy(path.join(root, 'LICENSE'), path.join(fontsDir, `LICENSE-${pkg.split('/')[1].split('@')[0]}`));
  }
  fs.writeFileSync(path.join(fontsDir, 'fonts.css'), css.join('\n'));
}

/* ---------- 3. the embedding model used by Private RAG and the assistant ---------- */
async function bundleModels() {
  const dir = path.join(WWW, 'models', EMBED_MODEL);
  if (skipModels) { log('Skipping the embedding model (--skip-models): Private RAG will need a one-time download.'); return false; }
  const cache = path.join(CACHE, 'models', EMBED_MODEL);
  for (const f of EMBED_FILES) {
    const cached = path.join(cache, f);
    if (!fs.existsSync(cached)) {
      const url = `https://huggingface.co/${EMBED_MODEL}/resolve/main/${f}`;
      const res = await fetch(url, { redirect: 'follow' });
      if (!res.ok) fail(`Model download failed: ${url} (${res.status})`);
      mkdirp(path.dirname(cached));
      fs.writeFileSync(cached, Buffer.from(await res.arrayBuffer()));
    }
    copy(cached, path.join(dir, f));
  }
  return true;
}

/* ---------- 4. point the copies in www/ at the local files ---------- */
function rewrite(file, pairs) {
  const p = path.join(WWW, file);
  let text = fs.readFileSync(p, 'utf8');
  for (const [from, to, opts = {}] of pairs) {
    const count = text.split(from).length - 1;
    if (!count && !opts.optional) fail(`${file}: expected to find ${JSON.stringify(from.slice(0, 90))}. The source changed; update build-offline-web.mjs.`);
    text = text.split(from).join(to);
  }
  fs.writeFileSync(p, text);
}

function pointAtLocalFiles() {
  const TF_LOCAL = './vendor/npm/transformers/index.mjs';
  const TF = 'https://cdn.jsdelivr.net/npm/@huggingface/transformers@4.3.0';
  const bridge = target === 'android' ? '<script src="./offline_app_bridge.js"></script>' : '';
  rewrite('index.html', [
    ['<head>', `<head><script>window.OMNI_OFFLINE_APP=${JSON.stringify(target)};${smoke ? 'window.OMNI_SMOKE_AUTORUN=true;' : ''}</script>${bridge}<script src="./offline_smoke.js"></script>`],
    ['  <link rel="preconnect" href="https://fonts.googleapis.com">\n', ''],
    ['  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>\n', ''],
    ['https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,600;12..96,800&family=Figtree:wght@400;500;600&family=Fira+Code:wght@400;500&display=swap', './vendor/fonts/fonts.css'],
    // Core engines: same swaps the Local Engine makes when it serves the UI offline.
    ["'https://cdnjs.cloudflare.com/ajax/libs/jszip/3.10.1/jszip.min.js'", "'./vendor/jszip/jszip.min.js'"],
    ["'https://cdn.jsdelivr.net/npm/pdf-lib@1.17.1/dist/pdf-lib.min.js'", "'./vendor/pdf-lib/pdf-lib.min.js'"],
    ["'https://cdn.jsdelivr.net/npm/tesseract.js@5.1.1/dist/tesseract.min.js'", "'./vendor/tesseract/tesseract.min.js'"],
    ["'https://cdn.sheetjs.com/xlsx-0.20.3/package/dist/xlsx.full.min.js'", "'./vendor/sheetjs/xlsx.full.min.js'"],
    ["'https://cdn.jsdelivr.net/npm/js-yaml@4.1.1/dist/js-yaml.min.js'", "'./vendor/jsyaml/js-yaml.min.js'"],
    ["var PDFJS_CDN='https://cdn.jsdelivr.net/npm/pdfjs-dist@6.2.108/build/pdf.mjs'", "var PDFJS_CDN='./vendor/pdfjs/build/pdf.mjs'"],
    ["var PDFJS_WORKER_CDN='https://cdn.jsdelivr.net/npm/pdfjs-dist@6.2.108/build/pdf.worker.mjs'", "var PDFJS_WORKER_CDN='./vendor/pdfjs/build/pdf.worker.mjs'"],
    ["var localFirst=location.protocol==='file:'", "var localFirst=!!window.OMNI_OFFLINE_APP||location.protocol==='file:'"],
  ]);
  for (const f of ['omni_local_ai.js', 'rag_studio.js', 'omni_assistant.js', 'omni_deepseek_code_ai.js']) rewrite(f, [[TF + '/+esm', TF_LOCAL, { optional: true }], [TF, TF_LOCAL]]);
  rewrite('omni_language_browser.js', [[TF + '/+esm', TF_LOCAL]]);
  rewrite('rag_embed_worker.js', [[TF + '/+esm', TF_LOCAL]]);
  rewrite('omni_browser_media_ai_worker.js', [[TF + '/+esm', TF_LOCAL], ['env.allowLocalModels = false;', 'env.allowLocalModels = true;']]);
  rewrite('omni_deepseek_code_ai.js', [['env.allowLocalModels=false', 'env.allowLocalModels=true']]);
  rewrite('omni_language_browser.js', [['env.allowLocalModels = false', 'env.allowLocalModels = true']]);
  const LOCAL_NPM = "const CDN=new URL('./vendor/npm/',document.baseURI).href;";
  rewrite('omni_browser_audio.js', [["const CDN='https://cdn.jsdelivr.net/npm/';", LOCAL_NPM]]);
  rewrite('omni_browser_video.js', [["const CDN='https://cdn.jsdelivr.net/npm/';", LOCAL_NPM]]);
  rewrite('omni_browser_images.js', [
    ["const CDN='https://cdn.jsdelivr.net/npm/';", LOCAL_NPM],
    ["'@jsquash/avif@2.1.1/encode.js/+esm'", "'@jsquash/avif@2.1.1/encode.bundle.mjs'"],
  ]);
  rewrite('omni_browser_archive.js', [["'https://cdn.jsdelivr.net/npm/7z-wasm@1.2.0/7zz.es6.js'", "new URL('./vendor/npm/7z-wasm/7zz.es6.js',document.baseURI).href"]]);
  rewrite('omni_browser_studio_plus.js', [
    ["'https://cdn.jsdelivr.net/npm/hyparquet-writer@0.16.11/+esm'", "new URL('./vendor/npm/hyparquet-writer.mjs',document.baseURI).href"],
    ["'https://cdn.jsdelivr.net/npm/hyparquet@1.31.3/+esm'", "new URL('./vendor/npm/hyparquet.mjs',document.baseURI).href"],
  ]);
  rewrite('omni_browser_docs.js', [
    ["'https://cdn.jsdelivr.net/npm/@expo-google-fonts/'", "'./vendor/npm/@expo-google-fonts/'"],
    ["'https://cdn.jsdelivr.net/npm/pdf-lib@1.17.1/dist/pdf-lib.min.js'", "'./vendor/pdf-lib/pdf-lib.min.js'"],
    ["'https://cdn.jsdelivr.net/npm/regenerator-runtime@0.14.1/runtime.js'", "'./vendor/npm/regenerator-runtime/runtime.js'"],
    ["'https://cdn.jsdelivr.net/npm/@pdf-lib/fontkit@1.1.1/dist/fontkit.umd.min.js'", "'./vendor/npm/fontkit/fontkit.umd.min.js'"],
  ]);
  if (target === 'android') copy(path.join(HERE, 'web', 'offline_app_bridge.js'), path.join(WWW, 'offline_app_bridge.js'));
  copy(path.join(HERE, 'web', 'offline_smoke.js'), path.join(WWW, 'offline_smoke.js'));
}

/* ---------- 5. check: nothing left that needs a CDN ---------- */
// These stay online on purpose: they fetch live data or talk to a server by design.
const ONLINE_BY_DESIGN = [
  /^https:\/\/api\.github\.com\//, /^https:\/\/raw\.githubusercontent\.com\//, /^https:\/\/github\.com\//,
  /^https:\/\/omni-cloud-engine\.onrender\.com/, /^https:\/\/omni-social-resolver\.onrender\.com/, /^https:\/\/r\.jina\.ai\//,
  /^https:\/\/router\.project-osrm\.org\//, /^https:\/\/api\.open-meteo\.com\//, /^https:\/\/www\.openstreetmap\.org\//,
  /^https:\/\/public-api\.example\//, /^https:\/\/example\.com/, /^https:\/\/theraghavraman\.github\.io\//,
];
const CDN_HOSTS = /^https:\/\/(cdn\.jsdelivr\.net|cdnjs\.cloudflare\.com|cdn\.sheetjs\.com|fonts\.googleapis\.com|fonts\.gstatic\.com|unpkg\.com|esm\.sh|huggingface\.co)/;
function audit() {
  const left = [];
  for (const name of fs.readdirSync(WWW)) {
    if (!/\.(html|js|css|mjs)$/.test(name)) continue;
    const text = fs.readFileSync(path.join(WWW, name), 'utf8');
    for (const m of text.matchAll(/https:\/\/[^\s"'`)<>]+/g)) {
      const url = m[0];
      if (!CDN_HOSTS.test(url) || ONLINE_BY_DESIGN.some(r => r.test(url))) continue;
      // CDN fallbacks that only run after the local copy has failed are fine.
      const line = text.slice(Math.max(0, m.index - 200), m.index + url.length + 40);
      if (/cdn:|SQLJS_BASES|LIBS=\[|\['[A-Za-z]+','https/.test(line)) continue;
      left.push(`${name}: ${url}`);
    }
  }
  return left;
}

function report(modelBundled) {
  const files = [];
  const walk = d => { for (const n of fs.readdirSync(d)) { const p = path.join(d, n); fs.statSync(p).isDirectory() ? walk(p) : files.push(p); } };
  walk(WWW);
  const bytes = files.reduce((s, p) => s + fs.statSync(p).size, 0);
  const manifest = {
    target, built_at: new Date().toISOString(), files: files.length, bytes,
    bundled: ['41 pinned browser libraries and 12 OCR languages (vendor/)', 'UI fonts', 'Transformers.js 4.3.0 + ONNX Runtime WebAssembly', '7-Zip WebAssembly', 'Parquet reader/writer', 'Unicode PDF fonts', ...(modelBundled ? [`${EMBED_MODEL} embedding model`] : [])],
    needs_internet: ['Optional AI models downloaded on first use (Gemma 3 270M chat, DeepSeek Coder, Hindi-English translation, background removal, depth, Whisper speech-to-text); they work offline afterwards', 'Bring Data In from web APIs', 'Repository sync into Private RAG', 'Social media link resolver', 'Cloud engine'],
    needs_local_engine: ['FFmpeg, LibreOffice, Calibre, qpdf/Poppler, native Tesseract and ImageMagick conversions'],
    checksums: Object.fromEntries(files.filter(p => /index\.mjs$|transformers\.js$|\.wasm$|\.onnx$/.test(p)).map(p => [path.relative(WWW, p), sha256(p)])),
  };
  fs.writeFileSync(path.join(WWW, 'OFFLINE_BUILD.json'), JSON.stringify(manifest, null, 2));
  log(`www/ ready for ${target}: ${files.length} files, ${(bytes / 1048576).toFixed(1)} MB`);
}

copyStudio();
await vendorExtras();
const modelBundled = await bundleModels();
pointAtLocalFiles();
const left = audit();
if (left.length) fail('These CDN addresses are still in the app:\n  ' + left.join('\n  '));
report(modelBundled);
