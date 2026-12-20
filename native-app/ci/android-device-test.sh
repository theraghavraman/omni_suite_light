#!/usr/bin/env bash
# Runs the on-device test on the emulator with Wi-Fi and mobile data off.
set -uo pipefail
cd "$(dirname "$0")/.."
adb wait-for-device
adb shell svc wifi disable || true
adb shell svc data disable || true
adb shell settings put global airplane_mode_on 1 || true
mkdir -p build/device-test
flutter drive --profile \
  --driver=test_driver/integration_test.dart \
  --target=integration_test/app_test.dart \
  -d emulator-5554 2>&1 | tee build/device-test/android-log.txt
status=${PIPESTATUS[0]}
cp build/integration_response_data.json build/device-test/android-results.json 2>/dev/null || true
grep -h "omni-native-test\|All tests passed\|Some tests failed\|EXCEPTION\|Expected:\|Actual:" build/device-test/android-log.txt | tail -40
exit $status
