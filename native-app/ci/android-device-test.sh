#!/usr/bin/env bash
# Runs the on-device test on the emulator with Wi-Fi and mobile data off.
set -uo pipefail
cd "$(dirname "$0")/.."
adb wait-for-device
adb shell svc wifi disable || true
adb shell svc data disable || true
mkdir -p build/device-test
adb logcat -c || true
adb logcat -v time > build/device-test/android-logcat.txt 2>&1 &
LOGCAT=$!

run_test() {
  flutter drive --profile "$@" \
    --use-application-binary build/app/outputs/flutter-apk/app-profile.apk \
    --driver=test_driver/integration_test.dart \
    --target=integration_test/app_test.dart \
    -d emulator-5554 2>&1 | tee -a build/device-test/android-log.txt
  return ${PIPESTATUS[0]}
}

# The emulator's software GPU (ANGLE on SwiftShader) crashes the whole emulator
# under Impeller's OpenGL ES path, so the emulator test draws with Skia.
# Phones keep the default renderer on their real GPU.
run_test --no-enable-impeller
status=$?
if [ $status -ne 0 ]; then
  echo "=== Crash details from the device log ==="
  grep -E "FATAL|AndroidRuntime|F DEBUG|F/DEBUG|Abort message|signal [0-9]+|backtrace|#0[0-9] pc|E/flutter|libflutter|impeller|Impeller|Vulkan|EGL" build/device-test/android-logcat.txt | tail -80
  echo "=== Memory on the emulator ==="
  adb shell dumpsys meminfo | head -20 || true
fi
kill $LOGCAT 2>/dev/null || true
cp build/integration_response_data.json build/device-test/android-results.json 2>/dev/null || true
grep -h "omni-native-test\|All tests passed\|Some tests failed" build/device-test/android-log.txt | tail -10
exit $status
