/* Omni Suite offline app (Android): saving files.
 * Android's WebView ignores <a download> links, which is how every studio hands its
 * results back. This bridge catches those links and saves the file with Capacitor:
 * it goes to Documents/Omni Suite on the phone, then the share sheet opens so the
 * file can also be sent to Files, Drive or another app.
 */
(function () {
  'use strict';
  var cap = window.Capacitor;
  if (!cap || !cap.isNativePlatform || !cap.isNativePlatform()) return;
  var plugins = cap.Plugins || {};
  var FOLDER = 'Omni Suite';

  function safeName(name) {
    var clean = String(name || 'omni-output').replace(/[\\/:*?"<>|\u0000-\u001f]+/g, '_').replace(/^\.+/, '').slice(0, 180);
    return clean || 'omni-output';
  }
  function toBase64(blob) {
    return new Promise(function (resolve, reject) {
      var reader = new FileReader();
      reader.onload = function () { var s = String(reader.result || ''); resolve(s.slice(s.indexOf(',') + 1)); };
      reader.onerror = function () { reject(reader.error || new Error('Could not read the file.')); };
      reader.readAsDataURL(blob);
    });
  }
  function notify(message) {
    if (typeof window.omniNotify === 'function') { try { window.omniNotify(message); return; } catch (_) {} }
    var el = document.createElement('div');
    el.textContent = message;
    el.setAttribute('role', 'status');
    el.style.cssText = 'position:fixed;left:50%;bottom:24px;transform:translateX(-50%);z-index:2147483647;max-width:90vw;padding:10px 16px;border-radius:12px;background:#1f2937;color:#fff;font:14px system-ui,sans-serif;box-shadow:0 6px 24px rgba(0,0,0,.25)';
    document.body.appendChild(el);
    setTimeout(function () { el.remove(); }, 4200);
  }

  async function uniquePath(fs, name) {
    var dot = name.lastIndexOf('.');
    var stem = dot > 0 ? name.slice(0, dot) : name, ext = dot > 0 ? name.slice(dot) : '';
    for (var i = 0; i < 500; i++) {
      var candidate = FOLDER + '/' + (i ? stem + ' (' + i + ')' + ext : name);
      try { await fs.stat({ path: candidate, directory: 'DOCUMENTS' }); } catch (_) { return candidate; }
    }
    return FOLDER + '/' + Date.now() + '-' + name;
  }

  async function saveFile(href, name) {
    var fs = plugins.Filesystem;
    if (!fs) throw new Error('File saving is not available in this build.');
    var blob = await (await fetch(href)).blob();
    var data = await toBase64(blob);
    var written;
    try {
      var target = await uniquePath(fs, safeName(name));
      written = await fs.writeFile({ path: target, data: data, directory: 'DOCUMENTS', recursive: true });
      notify('Saved to Documents/' + target);
    } catch (_) {
      // Older Android versions can refuse shared folders; keep a private copy and let the share sheet save it.
      written = await fs.writeFile({ path: 'exports/' + Date.now() + '-' + safeName(name), data: data, directory: 'CACHE', recursive: true });
      notify('Choose where to save ' + safeName(name) + '.');
    }
    if (plugins.Share) {
      try { await plugins.Share.share({ title: safeName(name), files: [written.uri] }); } catch (_) { /* closing the share sheet is fine */ }
    }
  }

  function handle(anchor) {
    var href = anchor.getAttribute('href') || '';
    if (!anchor.hasAttribute('download') || !/^(blob:|data:)/i.test(href)) return false;
    saveFile(anchor.href, anchor.getAttribute('download') || anchor.download).catch(function (err) {
      notify('Could not save the file: ' + (err && err.message ? err.message : err));
    });
    return true;
  }

  // Studios usually build a link and call .click() on it, often without adding it to the page.
  var nativeClick = HTMLAnchorElement.prototype.click;
  HTMLAnchorElement.prototype.click = function () {
    if (handle(this)) return;
    return nativeClick.apply(this, arguments);
  };
  // "Save" links that are on the page and tapped by the user.
  document.addEventListener('click', function (event) {
    var a = event.target && event.target.closest ? event.target.closest('a[download]') : null;
    if (a && handle(a)) { event.preventDefault(); event.stopImmediatePropagation(); }
  }, true);
})();
