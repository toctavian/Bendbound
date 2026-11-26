# Apple follow-up: turn-by-turn guidance evidence

Apple has requested screenshots illustrating how Bendbound would populate CPManeuver metadata. The initial planning and saved-route captures do not demonstrate active maneuver guidance.

## Evidence to supply

Attach genuine iPhone app captures during active navigation, with at least two different upcoming maneuvers. Each should visibly show the maneuver symbol, instruction and remaining distance to that maneuver; include the route map and journey ETA/remaining distance. Identify simulator captures as simulated. These demonstrate the existing guidance data and UI, not an implemented CarPlay interface.

Completed on 30 October 2026: maneuvers/01-roundabout.jpg (roundabout exit in 50 m) and maneuvers/02-left-turn.jpg (left turn in 180 m). Both show the actual iPhone navigation interface with a route map, maneuver symbol, instruction, maneuver distance, ETA and remaining journey distance. Captured from the existing installed build 10 on the iPhone 16 Pro / iOS 18.6 simulator, not a newly rebuilt checkout. The route was calculated in the app from public test coordinates in central London to Greenwich Park; location was simulated along that route. The user approved Always location access for Bendbound in the simulator. The test ride was paused and simulated location updates were cleared after capture. Simulator location stream transitions caused kCLErrorDomain Code=0 pauses, resolved by resuming once the stream was running; these captures do not establish physical-device or CarPlay validation. No app source was changed. See maneuvers/manifest.json for dimensions, file sizes and hashes.

## Existing data and proposed CarPlay mapping

| Existing Bendbound data | Planned CarPlay use |
| --- | --- |
| NavigationManeuver.instruction | CPManeuver.instructionVariants, starting with the full instruction and adding suitable shorter variants |
| NavigationManeuver.type, instruction, bearingAfter and route geometry | Select/draw an appropriate CPManeuver.symbolImage, with dashboard and notification variants where needed |
| NavigationManeuver.beginShapeIndex and current matched route position | Calculate remaining road distance to the upcoming maneuver and update maneuver travel estimates as the rider progresses |
| Ordered route maneuvers | Maintain CPNavigationSession.upcomingManeuvers and advance the list as maneuvers are completed |
| Route geometry and GPS position | Render Bendbound's map and route under CPMapTemplate navigation controls |
| Remaining route distance, journey duration and calculated ETA | Update trip-level travel estimates separately from maneuver estimates |
| NavigationManeuver.spokenInstruction | Existing spoken guidance; speech is handled separately from CPManeuver metadata |

The current iPhone implementation displays the next instruction and distance in DriveOverlay. Route parsing retains Valhalla instruction text, maneuver type, street name, geometry indices and outgoing bearing. Distance is calculated along the route geometry. Current journey ETA is an approximation based on remaining distance and the route's total estimated duration; it is not live-traffic ETA.

CarPlay code is not yet implemented. In particular, maneuver-specific time estimates need implementation: the current NavigationManeuver model does not retain each Valhalla maneuver's time. Do not describe the existing iPhone ETA as a completed CPManeuver time estimate. Navigation-session handling must also include arrival/terminal maneuvers, pause, resume, cancel and finish behavior; the existing iPhone upcomingManeuver filter is not a complete CarPlay session implementation.

## Sources checked on 30 October 2026

- https://developer.apple.com/documentation/carplay/cpmaneuver
- https://developer.apple.com/documentation/carplay/cpmaneuver/instructionvariants
- https://developer.apple.com/documentation/carplay/cpmaneuver/initialtravelestimates
- https://developer.apple.com/documentation/carplay/cpnavigationsession
- https://developer.apple.com/documentation/carplay/cpmaptemplate

Local implementation references: src/types.ts, src/utils/routes.ts, src/utils/guidance.ts, src/app/ride.tsx, src/components/DriveOverlay.tsx.
