#!/usr/bin/env bash
# Offline test of the Android test build on an emulator: install, switch the network
# off, start the app and read the self-test result that the app prints to logcat.
# Usage: scripts/android-smoke.sh path/to/smoke.apk out_dir
set -u
APK="$1"; OUT="$2"; PKG=io.github.theraghavraman.omnisuite
mkdir -p "$OUT"
adb wait-for-device
adb install -r "$APK"
adb shell svc wifi disable || true
adb shell svc data disable || true
adb shell cmd connectivity airplane-mode enable || true
sleep 3
adb shell ping -c 1 -W 2 8.8.8.8 >/dev/null 2>&1 && echo "warning: emulator still has network" || echo "network is off"
adb logcat -c
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 >/dev/null
result=""
for i in $(seq 1 90); do
  sleep 4
  if adb logcat -d | grep -q '\[omni-smoke\] \(PASSED\|FAILED\)'; then result=done; break; fi
done
sleep 2
adb exec-out screencap -p > "$OUT/android-offline-screen.png" || true
adb logcat -d > "$OUT/logcat.txt"
grep -o '\[omni-smoke\].*' "$OUT/logcat.txt" | tee "$OUT/smoke-result.txt"
if [ -z "$result" ]; then echo "The self-test did not finish in time"; exit 1; fi
grep -q '\[omni-smoke\] PASSED' "$OUT/logcat.txt"
