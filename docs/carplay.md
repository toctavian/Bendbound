# CarPlay navigation

Updated 6 November 2026. Apple CarPlay navigation permission was reported approved
by Octavian, and the supplied Developer portal screenshot shows the CarPlay
Navigation App capability selected. Saving the App ID, refreshing provisioning,
a signed device build and head-unit testing are separate checks.

## Implementation

- `plugins/withCarPlay.js` preserves the navigation entitlement and scene roles
  across Expo prebuild. The normal phone scene remains available alongside the
  CarPlay scene. The phone remains portrait; CarPlay gets its own display bounds.
- `modules/bendbound-carplay/ios` is an autolinked local Expo module. It uses
  `CPMapTemplate`, `CPTrip`, `CPNavigationSession` and `CPManeuver`, with native
  MapLibre rendering Bendbound's route geometry. The car shares the phone's
  `rideMapStyle`, OpenFreeMap vector tiles and fonts; routing and winding-road
  choices still come from Bendbound. See [the Waze comparison](carplay-waze-comparison.md).
- The car provides a saved/current-route list, trip preview, navigation start,
  upcoming maneuver symbols/instructions, maneuver/trip distance and time
  estimates, native voice guidance, destination search, mute, overview, recenter,
  touch dragging, end-and-save and end-without-saving. An empty library explains how to add routes.
- Map layout uses the display bounds and CarPlay safe-area insets, including
  changes when the turn card or ETA tray appears. No portrait phone UI is scaled
  onto the car display. Apple owns text sizing, touch targets and list layout.
- Routes without actual maneuver data are excluded. Raw GPX tracks must be
  routed first. Current planned routes and saved routed tours are synchronized;
  recordings are not offered as routes. Multi-stop and round-trip editing remain on iPhone; point-to-point destination search is available in CarPlay.
- The CarPlay-first scene boots the shared React root and later hands that root
  to the phone scene, avoiding a second AppProvider/recorder. The bridge handles
  car commands in revision order; an older phone snapshot cannot undo a newer
  car action. The existing ride service retains ownership of durable recordings.
- Location permission must first be granted on iPhone. The recorder requires
  Always location access. A car start that cannot establish recording reports
  an error and rolls back to the phone's durable state.
- Car guidance uses native location updates and native speech while connected;
  phone speech is suppressed to avoid duplicate instructions. Disconnecting
  stops car speech/location, leaving the phone ride available to continue.
- Stale/inaccurate GPS and off-route states pause maneuver guidance. There is no
  automatic rerouting in this implementation; the car tells the rider to return
  to the planned route when safe. Arrival is detected near the actual destination,
  and the rider ends/saves explicitly. Ending from CarPlay saves through the
  existing recoverable recording handoff.
- New route responses retain maneuver travel times. Maneuver times are integrated
  over the corresponding route spans. Older saved routes use a whole-route
  average as an estimate; these are not live-traffic ETAs. Lane guidance is not
  claimed when the routing data does not provide it.

## Local build

Use the project's Xcode workflow, not EAS cloud builds:

```sh
npx expo prebuild --platform ios --no-install
cd ios
pod install
cd ..
open ios/Bendbound.xcworkspace
```

`withCarPlay` runs before expo-build-properties in the plugin array, and
`withCarPlaySceneSupport` runs after it. Info.plist mods execute in reverse order:
the compatibility plugin clears only Bendbound's previously generated
phone/CarPlay manifest (including its owned Dashboard scene). Expo adopts the
phone lifecycle, then `withCarPlay` reinstates all custom delegates. This also handles repeat prebuilds; ordering alone only handled
the first run. Unfamiliar scene configurations are preserved rather than cleared.

In Xcode use the Bendbound target, team U5CJCX8BV2 and automatic signing. Refresh
provisioning after the Developer portal App ID capability has been saved. The
resulting profile and signed app must include
`com.apple.developer.carplay-maps = true`; adding only a portal checkbox is not
sufficient. Increase the iOS build number before the next TestFlight upload.

No archive, upload or public release is implied by a simulator build.

## Acceptance checks

- [x] Signed device build has the navigation entitlement in both profile and app.
- [x] App appears in CarPlay and connects while phone app is already running.
- [ ] CarPlay-first cold launch loads the route library and recorder exactly once.
- [x] Earlier MapKit route list and trip preview inspected at 800×480, 1920×720 and 748×456.
- [ ] Repeat rendered preview and navigation checks with the shared MapLibre renderer.
- [ ] Active guidance layout, light/dark transitions and ETA tray fully accepted.
- [ ] Map stays visible around guidance cards, controls and the ETA tray.
- [ ] Simulated route advances through at least two real maneuvers and arrival.
- [x] Search, select a destination and route preview work with the phone backgrounded/locked (Octavian confirmed 6 November).
- [ ] Start ride and durable recording verified specifically with the phone locked.
- [ ] Mute, overview, recenter, touch drag and end/save work.
- [ ] Direction-of-travel camera rotates through turns with and without an active
      route; stopping holds the bearing, and Recenter restores following after browsing.
- [ ] Rapid actions preserve their order and a late phone snapshot cannot undo them.
- [ ] Phone-initiated navigation appears on the car; car actions update the phone.
- [ ] Disconnect/reconnect preserves the active route and recording.
- [ ] Location denied, stale GPS, off-route, empty library and GPX-only routes
      present useful states without pretending navigation is available.
- [ ] Real wired/wireless CarPlay head-unit checks, background audio and locked-phone
      GPS/recording acceptance complete before treating this as release-ready.

## Sources

- https://developer.apple.com/documentation/carplay/requesting-carplay-entitlements
- https://developer.apple.com/documentation/carplay/cpmaptemplate
- https://developer.apple.com/documentation/carplay/cpmaneuver
- https://developer.apple.com/documentation/carplay/cpnavigationsession
- https://developer.apple.com/documentation/carplay/using-the-carplay-simulator
- https://docs.expo.dev/modules/get-started/
- https://docs.expo.dev/modules/module-api/
- https://docs.expo.dev/config-plugins/plugins/

## Verification log — 1 November 2026

- Expo prebuild and CocoaPods autolinking succeeded. Generated Info.plist has both
  phone and CarPlay roles, and generated entitlements include CarPlay navigation.
- Xcode Release simulator build succeeded with local simulator signing. This is
  ad-hoc simulator signing, not an Apple-provisioned device/distribution build.
- Installed and launched the new simulator app. Existing paused navigation and
  the recorded track were restored. The actual native module received and cached
  three routed itineraries from the JavaScript bridge. A phone capture is saved
  under `output/carplay-development/2026-11-01/phone-launch.png`.
- The full JavaScript suite passed 260/260 after adding CarPlay route validation
  and bridge-action tests and repairing stale RoutePreviewSheet mocks in existing screen harnesses.
  Lint and TypeScript checks passed.
- Native Swift executable checks passed for segment projection, off-route
  detection, route-crossing locality, terminal progress, invalid/zero geometry,
  turn symbols, ordered command acknowledgement, legacy timing fallback,
  maneuver-specific travel times and outgoing-bearing serialization.
- A signed generic-iOS build was attempted with automatic provisioning updates.
  Xcode rejected its saved Apple Developer login; no usable development signing
  identity/profile was obtained. The follow-on entitlement/profile error must be
  rechecked after account re-authentication; it does not disprove portal approval.
  Octavian was asked to re-authenticate in Xcode Settings → Accounts.
- Apple Additional Tools for Xcode 27 was downloaded from Apple's authenticated
  Developer download page, and CarPlay Simulator was copied to
  `~/Applications/CarPlay Simulator.app`. Native UI control did not expose a
  usable CarPlay session. The existing simulator external CarPlay framebuffer
  did not deliver a capture. Therefore no rendered CarPlay landscape acceptance
  box above is checked; implementation is not evidence of that validation.
- No physical iPhone/head-unit validation, archive, upload or TestFlight release
  was performed. Existing unrelated Android setup edits were preserved.

Resume by re-authenticating Xcode, retrying the signed-device build, and obtaining
an actual CarPlay session (Device Hub or the dedicated CarPlay Simulator connected
to a test iPhone). Execute the acceptance checks at the two landscape sizes before
promoting this implementation to a verified release. Apple documents physical
CarPlay Simulator testing at
https://developer.apple.com/documentation/technologyoverviews/development-process.

### Signing retry after Xcode re-authentication

Octavian confirmed account re-authentication. Xcode successfully obtained a new
development provisioning profile for the existing Bendbound App ID containing
`com.apple.developer.carplay-maps = true`. The generic-iOS device build then
compiled and selected the Apple Development signing identity. Signing is waiting
on macOS SecurityAgent / Keychain authorization for the development private key;
Octavian was asked to complete that prompt locally. Do not change Keychain access
controls or claim a signed app until code signing and verification succeed.

The test iPhone has Developer Mode enabled and is reachable over the local network.
For the dedicated macOS CarPlay Simulator, connect the iPhone by USB as described
in Apple's WWDC25 testing guidance:
https://developer.apple.com/videos/play/wwdc2025/216/.
The older cached App Store distribution profile does not yet contain CarPlay;
refresh the distribution profile during a future archive/export before TestFlight.

### Signed build and physical-phone launch verified

After Octavian approved the Keychain prompt, the generic-iOS Release build
completed successfully. Deep/strict code-signature verification passed. Both the
signed app entitlements and its embedded development provisioning profile contain
`com.apple.developer.carplay-maps = true`, and their team identifiers match.
The minimal verification record is stored at
`output/carplay-development/2026-11-01/device-signing-verification.json`.

The signed build was installed in place on the connected iPhone and launched
successfully using devicectl. A subsequent process query confirmed Bendbound
was still running. No uninstall, archive, distribution export or TestFlight upload
was performed. This phone launch does not establish GPS, audio or CarPlay acceptance.

At this check the phone was connected by local network and exposed only its
integrated LCD display. No CarPlay display was active. Octavian was asked to
connect it to the Mac by USB for the remaining CarPlay Simulator landscape tests.
The signing blocker is resolved; display/hardware acceptance remains open.

### USB CarPlay session and initial landscape review

Octavian connected the iPhone by USB. devicectl confirmed wired transport, and
Apple CarPlay Simulator connected successfully. Bendbound appeared on the CarPlay
home screen and opened its saved-route list and CPMapTemplate trip preview at the
Standard 800×480 configuration. The public Triglav example route rendered using
MapKit. A framing issue was observed: route geometry was pushed towards the right
edge beside the preview card. The map now disables automatic safe-area layout
margins because its camera padding already accounts for the CarPlay safe area.
The device build was rebuilt, signed successfully and installed in place.

The simulator was also connected at Widescreen 1920×720, confirmed through the
device display API. Reopening the updated app was then blocked because the iPhone
had locked. devicectl explicitly reported a Locked launch refusal; there was no
fresh Bendbound crash report, so an initial suspicion of a cold-launch crash was
not confirmed. Octavian was asked to unlock the phone. Do not mark the framing fix,
widescreen app layout, maneuver progression or cold-start acceptance as passed
until the updated build is reopened and actually inspected. A before-fix capture
is saved as `output/carplay-development/2026-11-01/standard-preview-before.png`.

### Resume — 2 November 2026

Octavian confirmed the iPhone was unlocked. devicectl confirmed wired transport
and successfully reopened the installed Bendbound development build. The macOS
CarPlay Simulator remained connected at Widescreen 1920×720.

The CarPlay home screen was readable, but CUA coordinate input repeatedly failed
with `noWindowsAvailable`, including after refreshing the running app binding and
raising the window. This is an automation input blocker, not evidence of an app
crash. Octavian was asked to open Bendbound in the CarPlay Simulator and select
the public Triglav example preview. The map-inset correction is still awaiting a
rendered check in the updated build; standard/wide navigation acceptance remains
open. No application code or device settings were changed during this resume.
The unrelated routing/service/server.mjs working-tree edit was left untouched.

### Live landscape review and final camera/appearance update — 2 November

After Octavian opened Bendbound in the simulator, input control recovered. The
public Triglav route preview was inspected at Widescreen 1920×720 and Standard
800×480. The first inset correction made the route visible, but the standard
layout still fitted it too conservatively. Removing the duplicate edge inset alone
then allowed the route to fall behind the preview card. The final implementation
therefore projects the route's map rectangle into the measured unobscured display
rectangle explicitly, instead of relying on MapKit's edgePadding fitting behavior.
Native projection checks cover 800×480, 1920×720 and 748×456 viewports.

The live CarPlay-first list also revealed a day/night mismatch from the phone
app's forced-dark setting. The CarPlay scene delegate now explicitly follows
CPTemplateApplicationScene.contentStyle and updates the car window on style changes.
The phone's existing appearance remains unchanged.

CarPlay now offers End without saving alongside End and save ride and Continue,
using the existing discard handoff. A bridge regression test verifies that discard
stops the active ride without adding a saved tour. The full JavaScript suite passed
261/261, lint and TypeScript passed, native model/geometry checks passed, and the
signed device Release build succeeded. This build was installed in place.

Final visual confirmation of that camera/style update is pending: the Mac locked
at 12:08 London time and the UI tool could no longer access its windows. The Mac
reported CGSSessionScreenIsLocked=true. Octavian was asked to unlock the Mac and
leave CarPlay Simulator visible. Do not treat the prior preview captures as proof
of the final camera/style implementation. Start/advance/arrival, discard and other
navigation controls still need live acceptance; the existing voice setting was
restored after the preview mute-control check.

### Final appearance and landscape checks — 2 November, after unlock

The Mac was unlocked and simulator touch input recovered after reconnecting the
USB CarPlay session. The explicit camera geometry was visually verified using the
public Triglav example at Standard 800×480, Widescreen 1920×720 and Minimum
748×456. The route stays beside the preview card and clear of map controls.
Captures are saved in `output/carplay-development/2026-11-02/` as
`standard-preview-final-camera.png`, `widescreen-preview-final.png` and
`minimum-preview-final.png`. The standard capture predates the final appearance
fix; its camera geometry is the same.

The first window-only appearance override was insufficient: the app-wide
UIUserInterfaceStyle=Dark still gave daytime system templates a dark background
with black labels. The config plugin now removes that bundle-wide setting, and
the phone scene explicitly applies dark appearance only to its window. A rebuilt,
signed, installed device build showed legible daytime route lists and previews.
The car scene continues to follow the vehicle content style.

A parked start on the public example reached Waiting for GPS. No on-route GPS
fix, maneuver progression, voice or arrival was verified. The test exposed repeated
pause animations from the freshness timer and disappearing controls. GPS/off-route
pauses now update only on state transitions, and the map template keeps its
navigation bar and map controls visible. This follow-up device Release build
succeeded and was installed in place; control acceptance and test-session cleanup
are being checked. No real-road or production-release acceptance is claimed.

The persistent navigation controls were then observed at 748×456. Overview
framed the public route, Pause changed to Resume, Resume changed back to Pause,
and End opened the standard confirmation dialog. Discard removed the active
route and end/pause controls. A read-only snapshot of the phone recording store
confirmed active=null and pending=[] after cleanup; the temporary database copy
was removed. No test tour was saved. The three confirmation action labels were
shortened to Save ride / Discard / Continue after their longer versions truncated
at the minimum width.

The dark template setting produced white controls and a readable dark end dialog;
the map remained daytime-styled during this live transition, so complete night-map
appearance acceptance remains open. Simulator appearance and map appearance were
restored to Light. Road progression, arrival, background voice/audio, full
reconnect behavior and real head-unit checks remain required.

### Shared phone/CarPlay map — 2 November

At Octavian's request, CarPlay's MapKit renderer was replaced with MLNMapView from
the MapLibre Native 6.31.0 product already pinned by the phone's React Native
package. The phone's actual rideMapStyle JSON is synchronized and cached with the
route library. Route colour, white outline and native attribution use the same
map data and styling. CPMapTemplate and maneuver/session metadata remain native
CarPlay UI. The existing Mercator camera projection is retained.

The config plugin adds the existing MapLibre SPM product to the local CarPlay pod
target after the MapLibre React Native post-install hook. Expo prebuild and pod
install succeeded. All 261 JavaScript tests, typecheck, lint and native geometry
checks passed. The device build is being checked separately. Previous rendered
preview captures show the earlier MapKit version and are not proof of the new
MapLibre renderer.

Computer control currently fails before app discovery with Sky Computer Use native
pipe startup failed, including after a REPL reset. This prevents a live CarPlay
rendering check and hands-on Waze comparison in this session. The Waze feature
comparison uses its official documentation; no reports or user data were sent.

Both the initial and final MapLibre device Release builds succeeded. The final
CarPlay module compiled without the actor-conformance warning after its delegate
callback was made nonisolated and explicitly dispatched UI work to MainActor.
The final signed app and development profile both contain the navigation
entitlement; strict deep signature verification passed. The build was installed
in place on the USB-connected iPhone. A foreground launch was refused because
the iPhone was locked, so no runtime launch or rendered-map acceptance is claimed.
The independent computer-control pipe failure still prevents reading CarPlay.
See `output/carplay-development/2026-11-02/maplibre-validation.json` for the exact
binary hash and verification state. No test ride was started during this change.

## Phone design alignment — 5 November 2026

The phone now sends its actual `src/theme.ts` colours and selected motorcycle
with the cached route library. CarPlay applies the charcoal navigation-guidance
background, dark trip-estimate appearance and cyan window tint through public
CarPlay APIs. The system may adapt template tint and materials for the vehicle;
these hooks do not give us arbitrary control over the preview cards or lists.
The light OpenFreeMap basemap remains exactly the phone's `rideMapStyle`.

Map content now includes the phone's original motorcycle PNGs (bundled from the
same source assets), heading rotation, charcoal start flags/numbers, route-colour
finish markers and lettered itinerary stops. Route-list images draw each actual
route on a charcoal canvas, with the selected route colour and white outline.
Preview wording uses Start ride / Routes / Overview. Safe-area-aware landscape
camera framing remains shared across minimum, standard and widescreen sizes.
Cached libraries without appearance or motorcycle fields remain decodable.

Apple's framework requires the interactive template layer and does not allow
arbitrary panels/buttons in the map window. The phone's custom bottom sheet,
footer, speed instruments, fonts and control shapes cannot simply replace those
CarPlay templates. This is a platform API constraint, not a choice of Bendbound's
visual design system. References:
https://developer.apple.com/documentation/carplay/cpmaptemplate
https://developer.apple.com/documentation/carplay/integrating-carplay-with-your-navigation-app

Validation for this revision is recorded below after native build and rendering
checks. Earlier screenshots and acceptance evidence remain tied to their original
binaries; they do not establish acceptance of these changes.

Validation: all 265 JavaScript tests, lint, typecheck and native route/progress,
travel-estimate, camera-size and legacy/shared-appearance cache checks passed.
The final Xcode Release device build succeeded without the MapLibre delegate
actor-conformance warning. Deep/strict code-signature verification passed, and
all ten phone motorcycle sprites are present in the signed app resource bundle.
The build was installed in place on the connected iPhone; no archive or upload
was performed. The CarPlay Simulator was initially observed showing the earlier
shared-map build, then disconnected. Automation input failed with
`noWindowsAvailable` and timed out when reconnecting, so the new branded render
has not been visually accepted at any display size. See
`output/carplay-development/2026-11-05/design-alignment-validation.json`.

Foreground launch of the installed final build was explicitly refused because
the iPhone was locked. Unlock the phone and reconnect CarPlay Simulator, then
review the route list, previews and guidance at minimum, standard and wide sizes.

### Repeat-prebuild compatibility — 5 November 2026

Fixed the SDK 57 `ios.enableSceneSupport` conflict with the previously generated
CarPlay manifest using `plugins/withCarPlaySceneSupport.js`, registered after
expo-build-properties. Two consecutive `expo prebuild --platform ios --no-install`
runs succeeded. Both custom scene delegates, scene-based AppDelegate startup and
iOS build number 11 were verified afterward. Three regression checks cover owned
manifest reset, preservation of unfamiliar scene settings and plugin ordering.

### Archive signature collision — 5 November 2026

The phone and CarPlay pod targets both import the same MapLibre SPM product.
Xcode writes an XCFramework provenance receipt into each target's products
folder, then copies all receipts into a flat archive `Signatures` directory.
MapLibre React Native's upstream hook already removes the app target's redundant
receipt, but it does not know about the additional CarPlay pod. The two remaining
pod receipts caused NSCocoaErrorDomain 516 during archive assembly.

The CarPlay podspec now installs an after-compile phase that invokes
`deduplicate-maplibre-signature.sh`. Only for the archive/install action, and only
inside the BendboundCarPlay target build directory, it removes that target's
redundant receipt. The MapLibreReactNative receipt remains the canonical copy.
The framework binary, its code signature and signature verification are unchanged.
This extends the upstream approach documented at
https://github.com/maplibre/maplibre-react-native/pull/1490.

The regression check exercises normal builds, archive cleanup, repeat cleanup,
unexpected directories and preservation of the canonical/unrelated signatures.
All 269 JavaScript tests, lint and typecheck passed. Full archive verification is
recorded below once the Xcode archive action completes.

Full verification: Xcode reported ARCHIVE SUCCEEDED for
`~/Library/Developer/Xcode/Archives/2026-11-05/Bendbound 1.1.0 (11) verified.xcarchive`.
The archive contains exactly one `MapLibre.xcframework-ios.signature`; deep/strict
verification of the archived app's code signature passed. The archived version
is 1.1.0 (11). No export or upload was performed. Evidence is recorded in
`output/carplay-development/2026-11-05/archive-validation.json`.


## Destination search and car controls — 6 November 2026

The map opens with Routes and Search beside each other. Mute moves to the opposite
side, beside End during a ride. The car no longer offers a pause/resume button;
phone pause state and automatic GPS/off-route guidance suspension remain supported.

Search uses CPSearchTemplate with a 400 ms debounce and a current native GPS bias.
Native URLSession runs Photon lookup and Valhalla motorcycle routing without
waiting for the phone React screen or JavaScript timers. The last synchronized
routing profile and motorway preference survive cold launch. The native client
uses the same build-time endpoint and pilot credential as the phone, with the
server’s packaged UK boundary selecting UK POST requests and public Valhalla GET
requests abroad. Pilot authorization is attached only to the configured server.
Selecting a result plans to that exact destination and shows a trip preview with
Start ride. Searched routes remain available to the native start action even
before they enter the phone library. Starting uses the existing shared recorder
and permission/error acknowledgement path; previewing does not create a recording.
An active ride must be ended before selecting a new destination.

Native network work runs alongside phone synchronization, with request IDs, cancellation,
timeouts and stale-result rejection. Slow search cannot block End/Mute or ride
acknowledgements. A result completed after leaving the search screen cannot open
an unexpected preview. The native location stream remains active only while
CarPlay is connected and requests stationary fixes too, so search and navigation
freshness checks do not expire simply because the vehicle is stopped.

Apple controls keyboard availability for the vehicle. Existing iPhone location
and recording permissions are still prerequisites; this update does not bypass
those permissions or claim new speech-recognition support.

Verification and outstanding live acceptance for this revision are recorded below.

Validation: all 284 JavaScript tests, lint and typecheck passed. Native executable
checks passed for geometry, recording-command ordering, camera framing, cached
appearance and search protocol coordinates/error decoding. JS checks cover exact
selected destinations, riding preferences, invalid/unguided routes, asynchronous
request synchronization, cancellation, disconnection and failure replies.
The final signed iPhone Release build succeeded; deep/strict signature verification
passed. It was installed in place and launched on the paired iPhone. No test ride
was started, no archive was made and nothing was uploaded.

Live CarPlay render/keyboard/GPS/route-start/locked-phone acceptance remains open:
computer-control calls to CarPlay Simulator timed out at app discovery. The
physical-phone launch does not establish CarPlay search or recording acceptance.
Record that acceptance against the binary hash in
`output/carplay-development/2026-11-06/search-validation.json` after testing
Search → results → exact destination → preview → Start ride, End/save/discard,
slow/offline requests and absence of the car pause button.


## Touch map browsing — 6 November 2026

Removed the hand/pan map button and the app's directional panning mode, including
its arrow callbacks, repeat timer, Done button and mode-specific zoom buttons.
The app no longer calls showPanningInterface. Recenter and Overview remain.
Touch-capable CarPlay displays use CPMapTemplate's native pan-gesture callbacks
to move the shared map. Dragging suspends automatic camera framing/following so
GPS updates and layout changes cannot immediately undo the gesture. Recenter
resumes rider following; Overview explicitly frames the route again. A newly
selected route resets manual browsing. MapLibre's direct touch handling remains
disabled because CarPlay owns the interactive layer.

This change does not modify CarPlay Simulator's external hardware-control panel.
Touch-drag behaviour still requires rendered testing on a touch-capable session.

Validation: all 284 JavaScript tests, lint and typecheck passed. The final native
Release build succeeded and deep/strict code-signature verification passed. The
build was installed in place and launched on the paired iPhone. No archive/upload
or live test ride was performed. Touch-drag, sustained manual framing during GPS
updates and explicit Recenter/Overview still need a rendered CarPlay check; the
simulator-control timeout from the preceding search check remains unresolved.
Evidence: `output/carplay-development/2026-11-06/touch-validation.json`.

## Start ride crash repair — 6 November 2026

Read the two fresh device crash reports (18:22 and 18:23). Both abort on the main
thread from CPInterfaceController's `_handleCompletion:withSuccess:error:`
exception path. Start ride unconditionally called popToRootTemplate while the
preview was already on the root map, with a nil completion handler. CarPlay can
reject a no-op transition; without an error completion, transition failures can
raise an Objective-C exception. Preview also began rendering before its required
pop had finished.

Added a tested root-transition helper: do not pop an already-visible root, wait
for a needed transition, and do not continue after a failed/missing stack.
Preview and navigation activation now use this path, ignore superseded or
disconnected callbacks, and avoid duplicate pending activations. Phone ride state
continues synchronizing when no car display is attached. All interface-controller
transition calls now provide completions rather than taking the default exception
path on failure.

Native regression checks passed for root no-op avoidance, deferred preview,
transition rejection and absent templates. All 284 JS tests, lint and typecheck
passed. The final device Release build and deep/strict signature verification
passed, and the build was installed in place. No archive/upload was performed.
The screen can now be read through the currently running CarPlay Simulator, but
input still fails with noWindowsAvailable. Requested an actual Start ride retry
from Octavian; live verification remains pending. Raw crash reports stay in the
temporary diagnostic workspace, not in this repository. Minimal evidence:
`output/carplay-development/2026-11-06/start-ride-fix-validation.json`.

### Retest exposed a second guidance exception

The first repaired binary removed the interface-controller failure, but the live
18:30 retest produced `CPNavigationSession clientTripNotPausedException`.
The previous startup paused the session, published maneuvers, then explicitly
called resumeTrip. That depended on the framework still considering the trip
paused after those updates, and crashed when that assumption was false.

The second repair prepares maneuver travel estimates and registers maneuvers
with modern CarPlay sessions before making them current. Startup with a current
fix no longer pauses and immediately resumes. GPS/off-route/phone pause still
suspends guidance, but recovery cancels/replaces the suspended session instead
of invoking resumeTrip against uncertain framework state. Removed the obsolete
CPRouteInformation resume path and synthetic empty lane guidance. Repeated Start
on the same live route keeps its existing maneuver objects; repeated suspension
also avoids duplicate pause calls.

The second repaired Release binary compiled, passed deep/strict signature
verification and was installed in place. Binary UUID:
`F9B3F3E6-3359-3C27-B7A8-8262724C1F28`. Requested a second live Start ride retry;
acceptance is still pending and the first failed retest is not counted as a pass.


## Phone background search repair — 6 November 2026

CarPlay previously queued Photon and routing work for the phone React hook. With
the phone screen closed, that bridge could stall. Searches and selected-place
routes now execute natively, with a bounded iOS background execution lease and
cancellation on replacement, disconnect, expiry or timeout. Native route IDs are
retained by the shared recorder, so a later phone snapshot reuses the navigation
session instead of treating the same route as a different ride. Durable ride
recording remains owned by the existing shared service.

The native regression executable runs search and route requests against a
URLProtocol fixture without React or JavaScript. It checks the UK/Northern Ireland/
abroad boundary policy, authorization isolation, motorway/profile options, GPS
bias, malformed geometry and destination/route identity. Run from the repo root:

```sh
xcrun swiftc modules/bendbound-carplay/ios/CarPlayRoute.swift modules/bendbound-carplay/ios/CarPlaySearchClient.swift tests/carplay-native/main.swift -o /tmp/bendbound-carplay-native-tests
/tmp/bendbound-carplay-native-tests
```

Octavian confirmed the prior Start ride repair: “Navigation stays open.”
Octavian then confirmed search and route preview with the phone backgrounded/
locked: “Results and preview work.” Start ride staying open was confirmed
separately; durable recording specifically with the phone locked still needs
its own acceptance check.

Validation: lint/typecheck and all 286 JavaScript tests passed. Native regression
checks passed, including HTTP failures and cancellation. Live native requests
to Photon, the configured UK routing API and public Valhalla all returned usable
results. The signed Release build was installed on the connected iPhone, with
the UK boundary and routing configuration verified inside the built app. The
locked-phone CarPlay search/preview retest passed: Octavian confirmed “Results
and preview work.” Evidence:
`output/carplay-development/2026-11-06/search-background-validation.json`.


## Map proportions and attribution — 6 November 2026

Reduced the CarPlay motorcycle annotation from 66pt to 32pt, using the phone’s
63pt sprite on a tall portrait screen as the proportion reference for the shorter
landscape map. The same selected artwork, aspect ratio and heading remain.
Map credits now use a clear, explicitly non-opaque label with dark gray text
instead of a charcoal surface; appearance synchronization retains transparency.

Lint/typecheck and the signed local Release build passed; the build was installed
on the connected iPhone. Simulator capture failed with ScreenCaptureKit errors,
Octavian confirmed physical-device visual acceptance: “Both look right.” Evidence:
`output/carplay-development/2026-11-06/map-proportions-validation.json`.


## Read-only group riders — 7 November 2026

CarPlay displays other sharing members of the phone's active riding group using
28pt selected motorcycle sprites and name labels. Delayed/offline glyphs fade,
while labels remain readable. Peer updates do not move the camera, snap peers to
the local route or interrupt guidance. Own identity is excluded.

The phone retains account, membership, location permission and sharing controls.
A separate ephemeral bridge hands only current room/account access to native
memory; the route/style library never includes group tokens or points. Native
URLSession GETs poll independently of phone UI timers and reject redirects, with
no disk URL cache or cookie storage. The phone's account manager refreshes access;
no refresh token is passed to CarPlay. Native requests receive bounded background
execution. A per-connection revision fence and task epochs reject late credentials
and replies after logout/leave/disconnect.

Native server-clock calibration preserves original fix ages: delayed after 20s,
offline at 60s, hidden at five minutes (or sooner if clock trust is lost). Server
denials, room expiry, invalid snapshots and account changes clear points. Tokens,
peer snapshots and clock calibration are never persisted. No location publication,
permission request, consent or membership-control API is added to CarPlay.

307 app tests and native-only HTTP/clock/freshness/fence checks passed. The final
signed build passed signature verification and was installed on the paired iPhone.
Real multi-rider/locked-phone CarPlay acceptance is pending. Evidence:
`output/group-testing/mobile-live-20261107/carplay-validation.json`.

## Direction-of-travel camera — 23 November 2026

Octavian reported that the map stayed north-up both during navigation and with
no route. The native camera previously changed its visible bounds without ever
setting a heading; only the motorcycle sprite used the GPS course.

The follow camera now applies GPS travel course to its heading in both states.
It retains the last valid bearing below 1 m/s or when course is unavailable,
and rotates the framing offset with the camera to retain the rider's position
inside the unobscured display. Rider and peer sprites account for the current
camera bearing throughout camera transitions; peer labels stay upright.
Ending a route restores free driving, including after viewing an overview.
Explicit route Overview remains north-up; dragging still suspends following
until Recenter or a new route is selected.

Native regression checks cover cardinal turns, crossing north, invalid GPS
course/speed, stationary heading retention and asymmetric framing offsets.
These checks and the 31 CarPlay JavaScript tests passed, as did lint/typecheck.
The local Xcode Release iOS build passed with signing disabled; standalone iOS
Swift typechecking of the map controller against MapLibre 6.31.0 also passed.
This revision has not been signed, installed, archived or uploaded.
Physical CarPlay acceptance of rotation with and without a route remains pending.


## CarPlay Dashboard map — 24 November 2026

Octavian reported that the Dashboard navigation tile continued to show Waze after
opening Bendbound. Full-screen CarPlay was registered, but Dashboard support was
missing. The scene manifest now declares `CPSupportsDashboardNavigationScene` and
`CPTemplateApplicationDashboardSceneSessionRoleApplication`, with a dedicated
`BendboundCarPlayDashboardSceneDelegate` in the existing generated Swift source.
The prebuild compatibility plugin recognizes both the old two-scene manifest and
the new owned three-scene manifest, preserving unfamiliar scene configurations.

The Dashboard window renders a separate MapLibre map using the existing library
style, selected motorcycle, route colour, active route and validated GPS fixes.
Its camera follows independently of full-screen panning/overview. Route changes,
ending navigation and style updates propagate to both maps. The existing
`CPNavigationSession` supplies system maneuver information; the Dashboard does
not create a second navigation session or recorder. Either car scene can bootstrap
the one shared React root. Dashboard teardown leaves main-scene location updates
running, and main-scene teardown retains location while Dashboard remains attached.

CarPlay decides which eligible navigation app occupies this tile; the app cannot
force Waze out using a public API. Dashboard support makes Bendbound eligible.
A newly built native app must be installed for this change to take effect.

Acceptance still required on the actual head unit:

- [ ] Open Waze, then Bendbound, then Dashboard and confirm Bendbound's map is selected.
- [ ] Repeat while Bendbound is actively guiding; verify maneuver and ETA presentation.
- [ ] End navigation and verify free-driving map follows without the previous route.
- [ ] Check Dashboard-first launch, locked iPhone, reconnect, light/dark appearance,
      and returning to the full-screen map without interrupting the ride.

Reference: https://developer.apple.com/documentation/carplay/displaying-content-in-carplay

Validation: all 33 CarPlay JavaScript tests, lint and typecheck passed. Initial and
repeat iOS prebuilds completed, and CocoaPods regenerated the local workspace.
The local Xcode Release device build passed with signing disabled; the built app's
Info.plist was checked for the Dashboard capability and scene role. This revision
has not been signed, installed, archived or uploaded. Physical Dashboard
selection and visual acceptance remain pending.
