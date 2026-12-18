/* Omni Suite offline app — self-test used by the build checks (CI).
 * Defines window.OMNI_RUN_SMOKE(); it only runs when a test asks for it, or on its own
 * in a test build (window.OMNI_SMOKE_AUTORUN), where it prints the result to the console. */
(function () {
  'use strict';
  const base = new URL('./', document.baseURI);
  const url = (p) => new URL(p, base).href;
  const wait = async (fn, ms) => { const end = Date.now() + ms; while (Date.now() < end) { if (fn()) return true; await new Promise(r => setTimeout(r, 250)); } return false; };
  const script = (src) => new Promise((res, rej) => { const s = document.createElement('script'); s.src = src; s.onload = res; s.onerror = () => rej(new Error('could not load ' + src)); document.head.appendChild(s); });

  async function run() {
    const out = { checks: {}, errors: [] };
    const step = async (name, fn) => {
      try { out.checks[name] = (await fn()) === true; if (!out.checks[name]) out.errors.push(name + ': returned false'); }
      catch (e) { out.checks[name] = false; out.errors.push(name + ': ' + ((e && e.message) || e)); }
    };
    await step('studio_loaded', async () => document.querySelectorAll('.nav-btn').length > 10);
    await step('offline_flag', async () => !!window.OMNI_OFFLINE_APP);
    await step('core_engines', async () => wait(() => window.JSZip && window.PDFLib && window.XLSX && window.jsyaml && window.Tesseract, 30000));
    await step('pdf_reader', async () => { const m = await import(url('./vendor/pdfjs/build/pdf.mjs')); return typeof m.getDocument === 'function'; });
    await step('vendor_libraries', async () => { await window.OMNI_VENDOR.loadAll(['mammoth', 'docx', 'exceljs', 'dompurify', 'jsqr']); return true; });
    await step('sqlite_wasm', async () => { const SQL = await window.OMNI_VENDOR.sqlJs(); const db = new SQL.Database(); const r = db.exec('select 6*7 as x'); return r[0].values[0][0] === 42; });
    await step('parquet', async () => {
      const w = await import(url('./vendor/npm/hyparquet-writer.mjs'));
      const r = await import(url('./vendor/npm/hyparquet.mjs'));
      const buf = w.parquetWriteBuffer({ columnData: [{ name: 'n', data: [1, 2, 3], type: 'INT32' }] });
      const rows = await r.parquetReadObjects({ file: buf });
      return rows.length === 3 && Number(rows[2].n) === 3;
    });
    await step('ui_fonts', async () => { await document.fonts.load('600 16px "Bricolage Grotesque"'); await document.fonts.load('400 16px "Figtree"'); return document.fonts.check('600 16px "Bricolage Grotesque"') && document.fonts.check('400 16px "Figtree"'); });
    await step('pdf_font_files', async () => (await fetch(url('./vendor/npm/@expo-google-fonts/roboto@0.4.3/400Regular/Roboto_400Regular.ttf'))).ok);
    await step('sevenzip_wasm', async () => { const m = await import(url('./vendor/npm/7z-wasm/7zz.es6.js')); const z = await m.default({ print() {}, printErr() {}, locateFile: (f) => url('./vendor/npm/7z-wasm/' + f) }); return typeof z.callMain === 'function'; });
    await step('audio_tools', async () => { await script(url('./vendor/npm/lamejs@1.2.1/lame.min.js')); await script(url('./vendor/npm/mp4-muxer@5.1.3/build/mp4-muxer.js')); await script(url('./vendor/npm/webm-muxer@5.0.3/build/webm-muxer.js')); return !!(window.lamejs && window.Mp4Muxer && window.WebMMuxer); });
    await step('video_engine', async () => { const m = await import(url('./vendor/npm/mediabunny@1.58.1/dist/bundles/mediabunny.min.mjs')); return typeof m.Output === 'function'; });
    await step('image_tools', async () => {
      const g = await import(url('./vendor/npm/gifenc@1.0.3/dist/gifenc.esm.js'));
      await script(url('./vendor/npm/pako@1.0.11/dist/pako.min.js')); await script(url('./vendor/npm/utif@3.1.0/UTIF.js')); await script(url('./vendor/npm/heic2any@0.0.4/dist/heic2any.min.js'));
      const avif = await import(url('./vendor/npm/@jsquash/avif@2.1.1/encode.bundle.mjs'));
      const wasm = await WebAssembly.compileStreaming(fetch(url('./vendor/npm/@jsquash/avif@2.1.1/codec/enc/avif_enc.wasm')));
      await avif.init(wasm);
      return typeof g.GIFEncoder === 'function' && !!window.UTIF && !!window.heic2any;
    });
    const failedFetches = [];
    const realFetch = window.fetch;
    window.fetch = async (input, init) => {
      try { return await realFetch(input, init); }
      catch (e) { failedFetches.push(String(input && input.url || input) + ' (' + e.message + ')'); throw e; }
    };
    await step('embedding_model', async () => {
      const t = await import(url('./vendor/npm/transformers/index.mjs'));
      const envFetch = t.env.fetch;
      t.env.fetch = async (u, o) => { try { return await envFetch(u, o); } catch (e) { failedFetches.push('env ' + String(u) + ' (' + e.message + ')'); throw e; } };
      const embed = await t.pipeline('feature-extraction', 'Xenova/all-MiniLM-L6-v2', { dtype: 'q8', device: 'wasm' });
      const v = await embed('offline test', { pooling: 'mean', normalize: true });
      return v.dims[v.dims.length - 1] === 384;
    });
    window.fetch = realFetch;
    if (failedFetches.length) out.failed_fetches = failedFetches.slice(0, 10);
    out.user_agent = navigator.userAgent;
    if (!out.checks.embedding_model) {
      out.model_files = {};
      for (const f of ['config.json', 'tokenizer.json', 'tokenizer_config.json', 'special_tokens_map.json', 'onnx/model_quantized.onnx']) {
        try { const r = await fetch(url('./models/Xenova/all-MiniLM-L6-v2/' + f)); out.model_files[f] = r.status + ' ' + (r.headers.get('content-type') || ''); }
        catch (e) { out.model_files[f] = 'error: ' + e.message; }
      }
    }
    out.passed = Object.values(out.checks).every(Boolean);
    return out;
  }

  window.OMNI_RUN_SMOKE = run;
  if (window.OMNI_SMOKE_AUTORUN) {
    window.addEventListener('load', () => setTimeout(async () => {
      const r = await run();
      console.log('[omni-smoke] ' + JSON.stringify(r));
      console.log(r.passed ? '[omni-smoke] PASSED' : '[omni-smoke] FAILED');
    }, 1500));
  }
})();
