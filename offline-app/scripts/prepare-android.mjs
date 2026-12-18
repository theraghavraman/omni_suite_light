// Creates (once) and syncs the Capacitor Android project, then applies the Omni Suite
// icon, name, version and the storage settings that saving exports needs.
import { execSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const run = (cmd) => execSync(cmd, { cwd: root, stdio: 'inherit' });
const pkg = JSON.parse(fs.readFileSync(path.join(root, 'package.json'), 'utf8'));
const android = path.join(root, 'android');

if (!fs.existsSync(path.join(android, 'app'))) run('npx cap add android');
run('npx cap sync android');

// Icons: plain PNG launcher icons for every density (drop the adaptive-icon XML that
// points at Capacitor's default foreground drawables).
const res = path.join(android, 'app/src/main/res');
const iconSrc = path.join(root, 'build-resources/android');
for (const dir of fs.readdirSync(iconSrc)) {
  const dest = path.join(res, dir);
  fs.mkdirSync(dest, { recursive: true });
  for (const f of fs.readdirSync(path.join(iconSrc, dir))) fs.copyFileSync(path.join(iconSrc, dir, f), path.join(dest, f));
}
fs.rmSync(path.join(res, 'mipmap-anydpi-v26'), { recursive: true, force: true });

// Manifest: allow saving exports to Documents on Android 10 and older.
const manifestPath = path.join(android, 'app/src/main/AndroidManifest.xml');
let manifest = fs.readFileSync(manifestPath, 'utf8');
const perms = [
  '<uses-permission android:name="android.permission.WRITE_EXTERNAL_STORAGE" android:maxSdkVersion="29" />',
  '<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32" />',
];
for (const p of perms) {
  const name = p.match(/android:name="([^"]+)"/)[1];
  if (!manifest.includes(`"${name}"`)) manifest = manifest.replace('</manifest>', `    ${p}\n</manifest>`);
}
if (!manifest.includes('requestLegacyExternalStorage')) {
  manifest = manifest.replace('<application', '<application\n        android:requestLegacyExternalStorage="true"');
}
fs.writeFileSync(manifestPath, manifest);

// Version name/code from package.json (e.g. 1.0.0 -> 10000).
const gradlePath = path.join(android, 'app/build.gradle');
let gradle = fs.readFileSync(gradlePath, 'utf8');
const [maj, min, pat] = pkg.version.split('.').map(Number);
gradle = gradle.replace(/versionCode \d+/, `versionCode ${maj * 10000 + min * 100 + pat}`)
  .replace(/versionName "[^"]*"/, `versionName "${pkg.version}"`);
fs.writeFileSync(gradlePath, gradle);

console.log(`[prepare-android] ready: ${pkg.productName} ${pkg.version}`);
