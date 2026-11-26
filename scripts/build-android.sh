#!/usr/bin/env bash
# Build a local Android APK for an ARM64 phone or emulator.
set -euo pipefail
cd "$(dirname "$0")/.."

if [[ -f "$HOME/.bendbound-android/env.sh" ]]; then
  source "$HOME/.bendbound-android/env.sh"
fi
case "${1:-debug}" in
  debug) task=assembleDebug; variant=debug ;;
  preview) task=assembleRelease; variant=release; export NODE_ENV=production ;;
  *) echo 'Usage: build-android.sh [debug|preview]' >&2; exit 2 ;;
esac

if [[ "$(uname -s)" == Darwin ]]; then
  export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
  export JAVA_HOME="${JAVA_HOME:-$(/usr/libexec/java_home -v 17)}"
fi
if [[ -z "${ANDROID_HOME:-}" || ! -d "$ANDROID_HOME/platforms/android-36" ]]; then
  echo 'Install Android SDK platform 36 and set ANDROID_HOME (see docs/android-port.md).' >&2
  exit 1
fi
export PATH="$ANDROID_HOME/platform-tools:$PATH"
if [[ -n "${JAVA_HOME:-}" ]]; then
  export PATH="$JAVA_HOME/bin:$PATH"
fi

# Keep room for macOS and the existing iOS workspace. This is a starting floor,
# not a guarantee of sufficient space for every native build or architecture.
available_kib=$(df -Pk . | awk 'END { print $4 }')
if (( available_kib < 8 * 1024 * 1024 )); then
  echo 'Less than 8 GiB free. Free disk space before starting an Android build.' >&2
  exit 1
fi

npx expo prebuild --platform android --no-clean --no-install
cd android
./gradlew ":app:$task" \
  "-PreactNativeArchitectures=${ANDROID_ABIS:-arm64-v8a}" \
  --max-workers=2 --console=plain
echo "APK: android/app/build/outputs/apk/$variant/app-$variant.apk"
