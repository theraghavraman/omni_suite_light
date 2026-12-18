// Runs the Mac app's built-in offline self-test (network blocked) and exits with its code.
// Usage: node scripts/smoke-electron.mjs [path/to/Omni Suite.app]
import { spawnSync } from 'node:child_process';
import path from 'node:path';
import { createRequire } from 'node:module';

const appBundle = process.argv[2];
let cmd, args;
if (appBundle) {
  cmd = path.join(appBundle, 'Contents/MacOS', path.basename(appBundle, '.app'));
  args = [];
} else {
  cmd = createRequire(import.meta.url)('electron');
  args = ['.'];
}
const r = spawnSync(cmd, args, { stdio: 'inherit', env: { ...process.env, OMNI_SMOKE_TEST: '1' }, timeout: 300000 });
if (r.error) { console.error(r.error); process.exit(1); }
process.exit(r.status ?? 1);
