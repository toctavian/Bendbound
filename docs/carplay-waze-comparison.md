# Bendbound and Waze on CarPlay

Reviewed 2 November 2026 against the current Waze help pages and Bendbound source.
This is a documented feature comparison, not a hands-on Waze road test.

| Capability | Waze on CarPlay | Bendbound development build |
| --- | --- | --- |
| Map and turn guidance | Supported | Native map, CPManeuver and CPNavigationSession implemented; road acceptance pending |
| Destination input | Address/place search, voice search and saved places | Current/saved routed itineraries and CarPlay destination search with route preview; multi-stop/round-trip editing stays on iPhone |
| Alternative routes | Can inspect alternatives before and during a trip | Choose a saved itinerary; no in-car alternative calculation |
| Extra stop | One added stop per route | Planned stops travel with the itinerary; no in-car stop insertion |
| Community reports | Traffic, police, crashes, hazards, weather, blocked lanes and map issues | No incident service or reporting UI |
| Dashboard / cluster | Split-screen presentation and navigation on supported instrument clusters | Main CarPlay map scene only; dedicated Dashboard/cluster map scenes absent |
| Recording | Not the focus of this comparison | Shared phone recorder; save/discard and phone pause synchronization; no car pause button |
| Winding-road trips | Not claimed by these CarPlay help pages | Follows Bendbound's existing motorcycle itineraries |

Sources: [Waze's CarPlay guide](https://support.google.com/waze/answer/9123774?hl=en),
[alternative routes](https://support.google.com/waze/answer/6262424?hl=en), and
[traffic reports](https://support.google.com/waze/answer/13740207?hl=en).
Available features can depend on region, version and vehicle. The phone app's
feature list must not be treated as proof of CarPlay support.

## Shared-map implementation

The phone already renders a custom `rideMapStyle` with MapLibre Native, OpenFreeMap
vector tiles and fonts. CarPlay can render that same style beneath CPMapTemplate;
[Apple permits a custom map view](https://developer.apple.com/documentation/carplay/cpwindow);
an Apple Maps basemap is not required. CarPlay still supplies the navigation
cards, lists, alerts, buttons and journey estimates.

The bridge now sends the actual `rideMapStyle` JSON as part of its cached native
library. The CarPlay map uses MLNMapView and recreates its route layers after style
loading, matching the phone's white route outline and chosen route colour. This
shares the renderer, map data and style, not the phone's portrait React screen.
Cached libraries without a style remain decodable and refresh on synchronization.
Until a style arrives, a neutral canvas is used rather than MapLibre demo tiles.

The CocoaPods hook attaches the same pinned MapLibre SPM product already used by
MapLibre React Native to the CarPlay module target. It does not install a second
MapLibre version. The current React Native package pins Native 6.31.0.

The native camera retains the tested Mercator projection into CarPlay's unobscured
viewport. Attribution appears inside that visible area. The shared phone style
is currently light; this change does not invent a separate night palette.

References: [MapLibre's native map view](https://maplibre.org/maplibre-native/ios/latest/documentation/maplibre/mlnmapview/),
[OpenFreeMap mobile usage](https://openfreemap.org/quick_start/), and the upstream
[CarPlay Smart Zoom rendering issue](https://github.com/maplibre/maplibre-native/issues/3851).
The upstream issue was closed with a fix, but later device-specific reports mean
physical display checks remain necessary.

## Practical next work

1. Verify the shared map at minimum, standard and wide sizes, including resize,
   cold launch, tile failures and two simultaneous phone/car renderers.
2. Add off-route recovery that preserves the rider's itinerary and remaining
   stops. Returning to a winding route needs a different policy from simply
   replacing it with the fastest route to the final destination.
3. Validate the new CarPlay destination search; reaching/rejoining an existing itinerary remains separate work.
4. Add dedicated Dashboard and supported cluster map scenes.
5. Add along-route stops through Apple's templates, with route recalculation.

Incident reporting requires an actual data service and moderation/freshness rules;
a report button alone would not provide Waze's community coverage. These follow-up
features are proposals and were not added as part of the shared-map change.

## Verification of this change

The signed iPhone Release build succeeded and was installed in place. The app
and provisioning profile contain the CarPlay navigation entitlement. All 261
JavaScript tests, lint, typecheck, native camera geometry and legacy/shared-style
cache checks passed. The bridge regression check verifies that the style sent
to CarPlay equals the actual phone style. A live render remains unverified: the
Mac control tool failed before app discovery, and foreground phone launch was
refused because the phone was locked. Earlier CarPlay screenshots use MapKit.
