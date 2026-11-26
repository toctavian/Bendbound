# Reply draft — attach the two JPGs listed below

Dear Apple Developer Relations,

Thank you for clarifying the requirements. Bendbound's proposed CarPlay experience will provide navigation using our map rendered beneath CPMapTemplate, together with turn-by-turn guidance metadata supplied through CPManeuver and CPNavigationSession.

The attached screenshots show the existing iPhone navigation interface running in the iOS Simulator with simulated location data. They illustrate the upcoming maneuver symbol, instruction text and distance to the maneuver, alongside the route map and journey information. They are screenshots of the iPhone app, not an implemented CarPlay interface.

- 01-roundabout.jpg: roundabout exit onto Northumberland Avenue/A400, 50 metres ahead.
- 02-left-turn.jpg: left turn onto Victoria Embankment/A3211, 180 metres ahead.

Our routing service returns ordered maneuver data, including the maneuver type, instruction text, street name and route geometry indices. For the CarPlay implementation, we will use this data to populate CPManeuver.instructionVariants and symbolImage, maintain CPNavigationSession.upcomingManeuvers, and update maneuver travel estimates as the rider progresses. Journey-level remaining distance and ETA will be supplied separately. We will also provide the maneuver-specific time estimates required by the integration.

Bendbound is currently an iPhone beta distributed through TestFlight. CarPlay support is planned and has not yet been implemented.

Please let us know if you also require screenshots of the proposed CarPlay presentation, in addition to the existing iPhone navigation screenshots.

Kind regards,
Octavian

---

Preparation note (remove this heading and everything below the separator before sending): attach maneuvers/01-roundabout.jpg and maneuvers/02-left-turn.jpg. Both are fresh genuine simulator captures taken on 30 October 2026, converted to JPG without retouching, and checked to be under 2 MB. Original PNGs and a provenance manifest are retained in maneuvers/. Nothing has been emailed by the agent.
