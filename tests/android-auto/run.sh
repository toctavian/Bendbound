#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../../android"
if [[ -f "$HOME/.bendbound-android/env.sh" ]]; then source "$HOME/.bendbound-android/env.sh"; fi
serial="${ANDROID_SERIAL:-emulator-5554}"
if [[ "$serial" != emulator-* ]]; then echo "Select an emulator with ANDROID_SERIAL." >&2; exit 1; fi
export NODE_ENV=production
./gradlew -I ../tests/android-auto/instrumentation.gradle :app:assembleReleaseAndroidTest :app:assembleRelease \
  -PreactNativeArchitectures=arm64-v8a --max-workers=2 --console=plain
# Reset only the disposable test identity created by this script.
if adb -s "$serial" shell pm path com.octavian.bendbound.autotest | grep -q '^package:'; then
  adb -s "$serial" shell pm clear com.octavian.bendbound.autotest
fi
adb -s "$serial" install -r -g app/build-auto-test/outputs/apk/release/app-release.apk
adb -s "$serial" install -r app/build-auto-test/outputs/apk/androidTest/release/app-release-androidTest.apk
adb -s "$serial" shell pm grant com.octavian.bendbound.autotest android.permission.ACCESS_BACKGROUND_LOCATION
result=$(adb -s "$serial" shell am instrument -w -e package com.octavian.bendbound.auto com.octavian.bendbound.autotest.test/androidx.test.runner.AndroidJUnitRunner)
echo "$result"
[[ "$result" == *"OK ("* ]]
