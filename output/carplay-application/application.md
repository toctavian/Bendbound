# Bendbound — CarPlay entitlement application

Prepared 30 October 2026 from the fields in the supplied application screenshot.

## App Type

Navigation (turn-by-turn directions)

## Tell us about your app

Bendbound is an iPhone motorcycle route planner and GPS navigation app, currently in early beta through TestFlight. Riders can plan point-to-point and round-trip routes, choose winding-road preferences, save routes, and follow a planned route with an on-screen map, upcoming turn instructions, spoken guidance, remaining distance and estimated arrival time. The app also records rides using GPS. We are requesting CarPlay navigation access to bring route selection and turn-by-turn guidance to compatible vehicle and motorcycle displays, reducing the need to interact with the phone during a journey. Detailed itinerary editing and ride history management will remain on iPhone. CarPlay support is planned and is not yet implemented.

## What specific CarPlay features do you plan to implement?

We plan to implement a dedicated CarPlay navigation experience using the CarPlay framework and navigation templates. Planned features include browsing saved routes; previewing a selected route with its distance and estimated journey time; starting and ending navigation; a live map showing the rider's position and planned route; upcoming maneuver symbols, turn instructions and distance to the next maneuver; remaining distance and estimated arrival time; spoken turn guidance with a mute control; and map recentering and route overview controls. Navigation state will stay synchronized between iPhone and CarPlay, with connection and disconnection handling so an active journey can continue on the phone. The interface will support the vehicle's available CarPlay input methods and use concise controls appropriate for driving. Detailed route creation and editing will remain on iPhone.

## App Store URL (optional)

Leave blank. No public App Store listing has been established from the repository. Do not substitute the website or an invented App Store URL.

## App identification, if requested elsewhere in the form

- App name: Bendbound
- Bundle ID: com.octavian.bendbound
- Apple Team ID in project configuration: U5CJCX8BV2
- Website: https://bendboundapp.com
- Current beta documented in repository: iOS 1.1.0, build 10

## Screenshot attachments

The supplied form shows three upload slots, each labelled JPG (2MB max).

- 01-route-preview.jpg: existing iPhone route-detail screen showing the route, distance, estimated time and navigation action.
- 02-saved-routes.jpg: existing iPhone saved-route selection screen.
- 03-route-planning.jpg: existing iPhone round-trip planning screen; supplementary evidence only.

These are JPEG conversions of unretouched native iPhone 16 Pro simulator captures taken on 21 October 2026 from a local Xcode Release build. The saved routes use the app's example data. They show the iPhone app, not implemented CarPlay screens. They are older evidence and should not be described as captures of the current build. Source provenance: website/screenshots.json and website/README.md.

Follow-up evidence is now available: maneuvers/01-roundabout.jpg and maneuvers/02-left-turn.jpg show active turn-by-turn navigation from the existing installed simulator build 10, captured on 30 October 2026 using simulated location. Both show the upcoming maneuver, distance to the maneuver, remaining distance and ETA. These supersede the planning-only evidence for Apple's CPManeuver follow-up. See apple-reply-draft.md and maneuver-evidence.md. They show the iPhone app, not an implemented CarPlay interface; the installed build's source revision was not verified.

No entitlement request has been submitted by the agent.
