# Android port

Started 31 October 2026. Android uses the existing Expo/React Native codebase.
The local preview supports ARM64 phones and the Android 16 ARM64 emulator.

## SSD development setup (25 November 2026)

On Octavian’s Mac, Android development files live in
`/Volumes/Samsung 980/Development/Android`. The shortcut
`~/.bendbound-android` points to this directory. Its `env.sh` sets paths for
this shell. The project build helper loads it automatically when installed.

| Directory | Contents |
| --- | --- |
| `sdk/` | Build Tools, NDK, CMake, platform tools, emulator and system images |
| `jdks/` | ARM64 Temurin 17 |
| `gradle/`, `npm/` | Gradle distributions, dependencies and npm cache |
| `user/`, `avd/` | Android tool settings and virtual device data |
| `tmp/`, `logs/` | Working files and local build and test logs |

The checkout and native build outputs also reside on the SSD. The original
internal SDK, JDK and Gradle caches remain available to other projects.

From the repository root, build a standalone local preview:

```sh
npm run android:apk -- preview
source ~/.bendbound-android/env.sh
adb install -r android/app/build/outputs/apk/release/app-release.apk
```

The preview uses Expo’s generated release variant with the local debug signing
key. It embeds the JavaScript bundle and starts without a Metro server.
Use `npm run android:apk` for the Metro development build.

Start the configured Pixel 7 emulator in another terminal with:

```sh
source ~/.bendbound-android/env.sh
emulator -avd Bendbound_API_36
```

The verified preview APK and route screenshot are in
`~/.bendbound-android/builds/bendbound/`. On 25 November, the preview
cold-launched without Metro. MapLibre rendered road tiles, Tours and Profile
opened, and Android granted precise foreground location. An explicit GPS
request recentered the map on a simulated fix. A London dropped pin produced
a 1 km, 2 minute route preview. An off-road pin with no nearby routable edge
displayed the routing service’s error. Lint, typecheck and 309 app tests passed.
Physical-phone acceptance and production signing are pending.

## Original toolchain setup (31 October)

Expo SDK 57 / React Native 0.86.3 and MapLibre 11 require Android 7.0+
(minimum SDK 24). The native build uses:

| Component | Version |
| --- | --- |
| Compile / target Android SDK | 36 / 36 |
| Android SDK Build Tools | 36.0.0; 35.0.0 also requested automatically by native dependencies |
| NDK | 27.1.12297006 (r27b) |
| CMake | 3.22.1 (selected by the app's native modules) |
| Java | JDK 17, ARM64 on this Mac |
| Gradle | 9.3.1, provided by Expo's generated wrapper |

Sources: [Expo SDK 57 requirements](https://docs.expo.dev/versions/v57.0.0/),
the installed `react-native/gradle/libs.versions.toml`,
`react-native/ReactAndroid/build.gradle.kts`, MapLibre's Android Gradle properties,
and the versions printed by the generated Gradle project.

React Native's source-build specification also lists CMake 3.30.5. The app uses
prebuilt React Native artifacts and selected 3.22.1 for its C++ modules. The
initially downloaded 3.30.5 copy was removed after confirming it was unused.

The official command-line tools, platform 36, Build Tools, platform-tools, NDK
and CMake are installed under `~/Library/Android/sdk`. An ARM64 Eclipse Temurin
JDK 17 is installed under `~/Library/Java/JavaVirtualMachines` and discoverable
with `/usr/libexec/java_home -v 17`. SDK and JDK download checksums were verified.

Disk space at the start was about 24 GiB. The SDK alone occupies about 3.2 GiB;
Gradle dependencies and native intermediates need additional space. The build
helper refuses to start below 8 GiB free, but that floor is not a full-build size
estimate. Recheck available space during a first build. No existing user files,
iOS build caches or simulator installations were deleted.

## Metro debug build and USB installation

From the repository root:

```sh
npm run android:apk
```

The helper selects the local SDK and JDK on macOS, runs Android-only Expo
prebuild with `--no-clean` to preserve build caches, then builds a debug APK
for `arm64-v8a` using two Gradle workers.
Generated `android/` files remain ignored; native configuration belongs in
`app.json` and config plugins. The package is `com.octavian.bendbound`, with
initial Android version code 1. iOS version and build numbers are independent.

The APK is `android/app/build/outputs/apk/debug/app-debug.apk`. It uses development
signing and requires Metro; it is not a standalone tester or store build.
With a USB-debugging-enabled phone connected and authorised:

```sh
source ~/.bendbound-android/env.sh  # SSD setup on this Mac
adb devices -l
adb install -r android/app/build/outputs/apk/debug/app-debug.apk
adb reverse tcp:8081 tcp:8081
npm start
```

Open Bendbound on the phone after Metro is ready. Alternatively, with this
environment set, `npm run android -- --device` builds and installs through Expo.
Set `ANDROID_ABIS` when invoking `npm run android:apk` only when additional
architectures are needed; extra architectures consume more disk space.

To inspect SDK installation using the downloaded tools:

```sh
"$ANDROID_HOME/cmdline-tools/latest/bin/android" --no-metrics \
  --sdk="$ANDROID_HOME" sdk list
```

## Port scope and acceptance

- [x] Android package name and version code configured.
- [x] Android SDK, NDK, CMake and JDK installed and enumerated.
- [x] Native Android project generated using Expo prebuild.
- [x] Android JavaScript/Hermes bundle exported successfully.
- [x] Recording rejects Android approximate-only location permission before
  requesting background access or creating an active recording.
- [x] Native debug APK compiled successfully; signature, package identity,
  SDK levels and ARM64 architecture verified from the APK.
- [ ] Cold launch and native map verified on an Android phone.
- [ ] Route search, point-to-point and round-trip planning, route preview,
  navigation and speech verified on a phone.
- [ ] Precise and background permission grant, denial and settings-return paths
  verified on a phone.
- [ ] Active-ride foreground-service notification, screen-lock recording,
  pause/resume, interruption recovery and battery behaviour verified on a phone.
- [ ] Saved routes, local recordings, GPX sharing/import and Android Back tested.
- [x] Added SDK-compatible `expo-system-ui` so Android prebuild applies the
  configured dark appearance without the missing-module warning. Device visual
  verification remains pending.
- [ ] Android account sign-in designed and implemented. Existing pilot accounts
  intentionally remain iOS-only; native Apple authentication is not an Android
  sign-in implementation. Follow the account tracker before changing this.
- [ ] Standalone signed beta APK/AAB, release keystore and Play Console setup.
- [ ] Android App Links association published and verified if HTTPS sharing links
  are to open the installed app. The custom `bendbound` scheme is generated.

## Android Auto navigation preview

The local ARM64 preview includes the projected navigation service and an
optional instrument-cluster map for compatible hosts. Both displays share one
React runtime, tour library and recorder. Grant precise foreground and
background location on the phone before starting a car ride.

| CarPlay workflow | Android Auto implementation |
| --- | --- |
| Browse the map and choose a ride | MapLibre, shared map style and motorcycle, route colour, Routes and Search |
| Preview a saved or phone-planned tour | Shared routed-tour filter, overview, estimated distance and duration |
| Find a destination in the car | GPS-biased place suggestions and point-to-point planning using phone routing preferences |
| Follow a ride | Direction of travel, upcoming maneuver, turn distance, remaining time/distance, ETA, voice and mute |
| Browse during guidance | Host pan/zoom gestures, overview and recenter |
| Finish a ride | End and save or discard through the phone’s durable recorder |
| Dashboard | Host trip metadata and a separate read-only map session on supported instrument clusters |
| Group riders | Pending Android account availability and peer integration |

The APK uses Google’s navigation templates. Their controls and layouts vary by
host. The app suspends turn guidance for stale GPS or an off-route position.
Arrival leaves the rider in control of finishing the recording. Multi-stop and
round-trip editing use the phone.

### Emulator verification

Run the disposable acceptance app on the ARM64 emulator with:

```sh
bash tests/android-auto/run.sh
```

The script builds with the local release bundle, installs the
`com.octavian.bendbound.autotest` test identity, resets its data and grants
test location permissions. Google’s AndroidX test host exercises car-first
startup with the phone Activity closed, a projected map surface, route
preview, recenter, foreground recording, turns, stale GPS, off-route handling,
mute, end-and-save, live search, destination selection and a navigation intent.
The main and cluster sessions rendered the route over live map tiles at 800×480
and 640×360. Closing the cluster left main-display guidance active. On 26 November,
the test also disconnected and reconnected the main display with the phone
Activity closed. It verified that the location service stayed active, the same
ride was restored, and End and save created exactly one entry in the phone’s
tour library. A second test checks
two turn transitions, maneuver timing, off-route recovery and arrival using
synthetic positions. Network access is needed for tiles, search and road routing.

Google’s Desktop Head Unit is installed on the SSD in
`sdk/extras/google/auto/`. Both Android 16 phone images ship with the
placeholder projection host. The Google Play image can be opened using
`emulator -avd Bendbound_Auto_Play` after sourcing the SSD environment. Google
Play sign-in is needed to try updating Android Auto in that image. Verification
against Google's production projection interface, audible car-speaker guidance,
disconnect/reconnect during a real ride and physical vehicle displays remains
pending. [Google’s Desktop Head Unit guide](https://developer.android.com/training/cars/testing/dhu).

## Validation log

31 October 2026: initial typecheck and lint passed. The Android Expo export
produced a Hermes bundle successfully. The full pre-change app suite ran 248
tests: 241 passed and seven failed because screen harnesses did not mock the
existing `@/components/RoutePreviewSheet` import (background recording, place
search and round-trip planning screen tests). These failures existed before the
new recording guard; they are not evidence of an Android runtime failure.
No Android device was attached at the initial `adb devices -l` check.

Final checks on 31 October 2026: native `assembleDebug` succeeded, including a
build through `npm run android:apk` after adding SystemUI. The APK is about
92 MiB and its debug signature verifies with `apksigner`. `aapt` reports package
`com.octavian.bendbound`, version 1.1.0, version code 1, minimum SDK 24, target
SDK 36 and native code `arm64-v8a`. This verifies packaging, not a device launch.

Final Android export, typecheck and lint passed. The focused recording/branding
run passed all 19 selected tests. The full suite after the recording change ran
249 tests: 242 passed, with the same seven pre-existing screen-mock failures
described above. `expo install --check` also reports four available compatibility
patches (Expo 57.0.31, Location 57.0.22, Router 57.0.29 and Sharing 57.0.24);
the existing versions were retained during this port rather than upgrading the
tested iOS dependency set. SystemUI 57.0.4 is the only new direct dependency.

About 13 GiB remained free after the native build, with about 4.2 GiB in Gradle
caches. The next acceptance step is to connect an authorised Android phone,
install the APK, start Metro and exercise the unchecked device cases above.
Account functionality and a standalone signed beta remain unfinished.
