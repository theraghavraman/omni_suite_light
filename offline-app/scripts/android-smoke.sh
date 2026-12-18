#!/usr/bin/env bash
# Offline test of the Android test build on an emulator: install, switch the network
# off, start the app and read the self-test result that the app prints to logcat.
# Usage: scripts/android-smoke.sh path/to/smoke.apk out_dir
set -u
APK="$1"; OUT="$2"; PKG=io.github.theraghavraman.omnisuite
mkdir -p "$OUT"
A() { timeout 60 adb "$@"; }
A wait-for-device
A install -r "$APK"
A shell svc wifi disable || true
A shell svc data disable || true
sleep 3
if A shell ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1; then echo "warning: emulator still has network"; else echo "network is off"; fi
A logcat -c || true
# Keep a running copy of the log, so it survives if the emulator stops responding.
adb logcat -v time > "$OUT/logcat.txt" 2>&1 &
LOGPID=$!
A shell am start -W -n "$PKG/.MainActivity" || A shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1
result=""
for i in $(seq 1 75); do
  sleep 4
  if grep -q 'omni-smoke\] \(PASSED\|FAILED\)' "$OUT/logcat.txt"; then result=done; break; fi
  if ! A get-state >/dev/null 2>&1; then echo "emulator stopped responding"; break; fi
  if [ $((i % 10)) -eq 0 ]; then echo "waiting for self-test... ($((i*4))s)"; A shell pidof "$PKG" || echo "app is not running"; fi
done
sleep 2
A exec-out screencap -p > "$OUT/android-offline-screen.png" || true
kill $LOGPID 2>/dev/null || true
grep -o 'omni-smoke\].*' "$OUT/logcat.txt" | cut -c1-3000 | tee "$OUT/smoke-result.txt"
if [ -z "$result" ]; then
  echo "The self-test did not finish. Last app and system messages:"
  grep -E 'Capacitor|chromium|AndroidRuntime|libc|lowmemorykiller|ActivityManager|DEBUG|WebView|omnisuite' "$OUT/logcat.txt" | tail -150 | cut -c1-400
  exit 1
fi
grep -q 'omni-smoke\] PASSED' "$OUT/logcat.txt"
