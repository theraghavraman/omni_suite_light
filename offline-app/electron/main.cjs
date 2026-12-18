/**
 * Omni Suite offline app (Mac) — Electron main process.
 *
 * Serves the bundled Studio (www/) from a private app://localhost origin, so pages,
 * module workers, WebAssembly and IndexedDB all work with no network and no local
 * server. Links to other websites open in the default browser.
 *
 * OMNI_SMOKE_TEST=1 runs a self-test with the network switched off and quits with
 * exit code 0 (pass) or 1 (fail). CI uses it on the packaged app.
 */
'use strict';

const { app, BrowserWindow, protocol, shell, session, Menu } = require('electron');
const fs = require('node:fs');
const path = require('node:path');

const SCHEME = 'app';
const HOST = 'localhost';
const ORIGIN = `${SCHEME}://${HOST}`;
const SMOKE = process.env.OMNI_SMOKE_TEST === '1';

const MIME = {
  '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.mjs': 'text/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8', '.json': 'application/json; charset=utf-8', '.wasm': 'application/wasm',
  '.svg': 'image/svg+xml', '.png': 'image/png', '.ico': 'image/x-icon', '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg',
  '.webp': 'image/webp', '.woff2': 'font/woff2', '.woff': 'font/woff', '.ttf': 'font/ttf', '.md': 'text/markdown; charset=utf-8',
  '.pdf': 'application/pdf', '.txt': 'text/plain; charset=utf-8', '.gz': 'application/gzip', '.onnx': 'application/octet-stream',
};

protocol.registerSchemesAsPrivileged([{
  scheme: SCHEME,
  privileges: { standard: true, secure: true, supportFetchAPI: true, corsEnabled: true, stream: true, codeCache: true },
}]);

function webRoot() {
  return app.isPackaged ? path.join(process.resourcesPath, 'www') : path.resolve(__dirname, '..', 'www');
}

function serveBundledFile(request) {
  const root = webRoot();
  let rel;
  try {
    const url = new URL(request.url);
    if (url.host !== HOST) return new Response('Not found', { status: 404 });
    rel = decodeURIComponent(url.pathname);
  } catch (_) {
    return new Response('Bad request', { status: 400 });
  }
  if (rel === '/' || rel === '') rel = '/index.html';
  const file = path.resolve(root, '.' + rel);
  if (file !== root && !file.startsWith(root + path.sep)) return new Response('Forbidden', { status: 403 });
  let stat;
  try { stat = fs.statSync(file); } catch (_) { return new Response('Not found', { status: 404 }); }
  if (!stat.isFile()) return new Response('Not found', { status: 404 });
  const type = MIME[path.extname(file).toLowerCase()] || 'application/octet-stream';
  return new Response(fs.readFileSync(file), {
    status: 200,
    headers: { 'Content-Type': type, 'Content-Length': String(stat.size), 'Cache-Control': 'no-cache', 'X-Content-Type-Options': 'nosniff' },
  });
}

function isOwnPage(url) {
  try { return new URL(url).origin === ORIGIN; } catch (_) { return false; }
}

function openOutside(url) {
  try {
    const u = new URL(url);
    if (u.protocol === 'https:' || u.protocol === 'http:' || u.protocol === 'mailto:') shell.openExternal(u.href);
  } catch (_) {}
}

function createWindow() {
  const win = new BrowserWindow({
    width: 1440,
    height: 920,
    minWidth: 960,
    minHeight: 640,
    title: 'Omni Suite',
    backgroundColor: '#FFE9CF',
    show: !SMOKE,
    webPreferences: { contextIsolation: true, nodeIntegration: false, sandbox: true, spellcheck: true },
  });
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (isOwnPage(url) || url.startsWith('blob:')) return { action: 'allow' };
    openOutside(url);
    return { action: 'deny' };
  });
  win.webContents.on('will-navigate', (event, url) => {
    if (!isOwnPage(url)) { event.preventDefault(); openOutside(url); }
  });
  win.loadURL(`${ORIGIN}/index.html`);
  return win;
}

/* ---------------- self-test (network off) ---------------- */
// The checks live in www/offline_smoke.js (shared with the Android test build).
const blocked = [];
function blockNetwork() {
  session.defaultSession.webRequest.onBeforeRequest((details, cb) => {
    const ok = details.url.startsWith(ORIGIN) || /^(blob|data|devtools|chrome-extension):/.test(details.url);
    if (!ok) blocked.push(details.url);
    cb({ cancel: !ok });
  });
}

async function runSmoke(win) {
  const timer = setTimeout(() => { console.error('[smoke] timed out'); app.exit(1); }, 240000);
  try {
    await new Promise(r => win.webContents.once('did-finish-load', r));
    const result = await win.webContents.executeJavaScript('window.OMNI_RUN_SMOKE()', true);
    result.blocked_network_requests = [...new Set(blocked)];
    console.log('[smoke] ' + JSON.stringify(result, null, 2));
    const failed = Object.entries(result.checks).filter(([, v]) => v !== true).map(([k]) => k);
    clearTimeout(timer);
    if (failed.length) { console.error('[smoke] FAILED: ' + failed.join(', ')); app.exit(1); }
    else { console.log('[smoke] PASSED'); app.exit(0); }
  } catch (err) {
    console.error('[smoke] error', err);
    app.exit(1);
  }
}

app.whenReady().then(() => {
  protocol.handle(SCHEME, serveBundledFile);
  if (process.platform === 'darwin') {
    Menu.setApplicationMenu(Menu.buildFromTemplate([
      { role: 'appMenu' }, { role: 'fileMenu' }, { role: 'editMenu' }, { role: 'viewMenu' }, { role: 'windowMenu' },
    ]));
  }
  if (SMOKE) blockNetwork();
  const win = createWindow();
  if (SMOKE) runSmoke(win);
  app.on('activate', () => { if (BrowserWindow.getAllWindows().length === 0) createWindow(); });
});

app.on('window-all-closed', () => { if (process.platform !== 'darwin' || SMOKE) app.quit(); });
