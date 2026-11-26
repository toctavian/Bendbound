import Foundation
import CoreGraphics
import CoreLocation

func route(_ points: [CarPlayPoint]) -> CarPlayRoute {
  CarPlayRoute(id: "test", title: "Test", route: points, maneuvers: [CarPlayTurn(type: 4, instruction: "Arrive", spokenInstruction: nil, streetName: nil, beginShapeIndex: points.count - 1, endShapeIndex: points.count - 1, timeSeconds: nil)], durationMin: 10, distanceKm: 1, profile: "fast")
}
func point(_ lat: Double, _ lon: Double) -> CarPlayPoint { .init(latitude: lat, longitude: lon) }
let simple = route([point(51, 0), point(51.001, 0), point(51.002, 0)])
precondition(simple.valid)
let mid = carPlayProgress(simple, distances: simple.distances, location: point(51.0005, 0).coordinate, hint: nil)
precondition(mid.index == 0 && mid.metres > 50 && mid.metres < 60 && mid.offRouteMetres < 1)
let far = carPlayProgress(simple, distances: simple.distances, location: point(51.001, 0.01).coordinate, hint: 0)
precondition(far.offRouteMetres > 150)
let terminal = carPlayProgress(simple, distances: simple.distances, location: point(51.002, 0).coordinate, hint: 1)
precondition(abs(terminal.metres - simple.distances.last!) < 1)
precondition(!route([point(95, 0), point(51, 0)]).valid)
let turn = CarPlayTurn(type: 15, instruction: "Turn left onto Test Road", spokenInstruction: nil, streetName: nil, beginShapeIndex: 1, endShapeIndex: 2, timeSeconds: 3)
precondition(turn.symbol == "arrow.turn.up.left")
precondition(simple.maneuvers[0].isArrival)
// At a later crossing, don't jump back to the earlier coincident start.
let loopPoints = (0..<260).map { i in point(51 + Double(i % 130) * 0.0001, Double(i / 130) * 0.001) }
let loop = route(loopPoints)
let local = carPlayProgress(loop, distances: loop.distances, location: loopPoints[220].coordinate, hint: 219)
precondition(local.index >= 211)
print("CarPlay native route/progress checks passed")

var commands = CarPlayCommandQueue<String>()
commands.append("start", revision: 1)
commands.append("pause", revision: 2)
commands.append("mute", revision: 3)
precondition(commands.first == "start")
commands.acknowledge(1)
precondition(commands.first == "pause")
commands.acknowledge(1)
precondition(commands.first == "pause") // A stale phone snapshot cannot eat a newer action.
commands.acknowledge(2)
precondition(commands.first == "mute")
commands.acknowledge(3)
precondition(commands.first == nil)
let fallbackTime = carPlayTravelSeconds(simple, distances: simple.distances, from: 0, to: simple.distances.last! / 2)
precondition(abs(fallbackTime - 300) < 1)
print("CarPlay ordered-command and travel-estimate checks passed")

let timedTurns = [
  CarPlayTurn(type: 1, instruction: "Head north", spokenInstruction: nil, streetName: nil, beginShapeIndex: 0, endShapeIndex: 1, timeSeconds: 120),
  CarPlayTurn(type: 15, instruction: "Turn left", spokenInstruction: nil, streetName: nil, beginShapeIndex: 1, endShapeIndex: 2, timeSeconds: 10)
]
let timed = CarPlayRoute(id: "timed", title: "Timed", route: simple.route, maneuvers: timedTurns, durationMin: 130.0 / 60, distanceKm: 1, profile: "fast")
precondition(abs(carPlayTravelSeconds(timed, distances: timed.distances, from: 0, to: timed.distances[1]) - 120) < 0.01)
precondition(abs(carPlayTravelSeconds(timed, distances: timed.distances, from: timed.distances[1], to: timed.distances[2]) - 10) < 0.01)
precondition(!route([point(51, 0), point(51, 0)]).valid)
print("CarPlay maneuver-span estimates and zero-geometry checks passed")

// Metadata used by the phone's route identity must survive a native round-trip.
var bearingTurn = turn
bearingTurn.bearingAfter = 270
let encodedTurn = try JSONEncoder().encode(bearingTurn)
let decodedTurn = try JSONDecoder().decode(CarPlayTurn.self, from: encodedTurn)
precondition(decodedTurn.bearingAfter == 270)
print("CarPlay outgoing-bearing metadata round-trip passed")

let content = CGRect(x: 1000, y: 2000, width: 400, height: 300)
for (bounds, visible) in [
  (CGRect(x: 0, y: 0, width: 800, height: 480), CGRect(x: 470, y: 24, width: 250, height: 400)),
  (CGRect(x: 0, y: 0, width: 1920, height: 720), CGRect(x: 420, y: 24, width: 1400, height: 650)),
  (CGRect(x: 0, y: 0, width: 748, height: 456), CGRect(x: 440, y: 24, width: 210, height: 380))
] {
  let camera = carPlayCameraRect(content: content, bounds: bounds, visible: visible)!
  let scale = bounds.width / camera.width
  let projected = CGRect(x: (content.minX - camera.minX) * scale, y: (content.minY - camera.minY) * scale, width: content.width * scale, height: content.height * scale)
  precondition(projected.minX >= visible.minX - 0.01 && projected.maxX <= visible.maxX + 0.01)
  precondition(projected.minY >= visible.minY - 0.01 && projected.maxY <= visible.maxY + 0.01)
  precondition(abs(projected.midX - visible.midX) < 0.01 && abs(projected.midY - visible.midY) < 0.01)
}
precondition(carPlayCameraRect(content: content, bounds: .zero, visible: .zero) == nil)
print("CarPlay standard/wide/minimum camera projection checks passed")

// Follow bearing comes from movement, keeps the last course at a stop, and
// crosses north without averaging 359 and 1 into a south-facing camera.
var heading = carPlayTravelHeading(course: 90, speed: 12, previous: 0)
precondition(heading == 90)
for course in [-1.0, Double.nan, Double.infinity, 360] {
  precondition(carPlayTravelHeading(course: course, speed: 12, previous: heading) == 90)
}
for speed in [-1.0, 0, 0.5, Double.nan] {
  precondition(carPlayTravelHeading(course: 180, speed: speed, previous: heading) == 90)
}
heading = carPlayTravelHeading(course: 359, speed: 12, previous: heading)
precondition(carPlayTravelHeading(course: 1, speed: 12, previous: heading) == 1)
// The forward camera offset follows the road at each cardinal direction.
let anchor = CGPoint(x: 1000, y: 2000)
let forwardCenter = CGPoint(x: 1000, y: 1900)
for (bearing, expected) in [(0.0, CGPoint(x: 1000, y: 1900)),
                            (90.0, CGPoint(x: 1100, y: 2000)),
                            (180.0, CGPoint(x: 1000, y: 2100)),
                            (270.0, CGPoint(x: 900, y: 2000))] {
  let center = carPlayRotatedCameraCenter(forwardCenter, around: anchor, heading: bearing)
  precondition(abs(center.x - expected.x) < 0.001 && abs(center.y - expected.y) < 0.001)
}
// Unequal CarPlay safe areas must retain the same rider screen position after a turn.
for bearing in [0.0, 45, 90, 180, 270, 359] {
  let center = CGPoint(x: 940, y: 1900)
  let rotated = carPlayRotatedCameraCenter(center, around: anchor, heading: bearing)
  let restored = carPlayRotatedCameraCenter(rotated, around: anchor, heading: -bearing)
  precondition(abs(restored.x - center.x) < 0.001 && abs(restored.y - center.y) < 0.001)
}
print("CarPlay travel heading, stationary/invalid GPS and rotated framing checks passed")

let legacyLibrary = try JSONDecoder().decode(CarPlayLibrary.self, from: Data(#"{"routes":[],"voice":true,"color":"red"}"#.utf8))
precondition(legacyLibrary.mapStyleJSON == nil)
let sharedStyle = #"{"version":8,"sources":{},"layers":[]}"#
let styledLibrary = CarPlayLibrary(routes: [], voice: false, color: "red", mapStyleJSON: sharedStyle)
let restoredLibrary = try JSONDecoder().decode(CarPlayLibrary.self, from: JSONEncoder().encode(styledLibrary))
precondition(restoredLibrary.mapStyleJSON == sharedStyle && !restoredLibrary.voice)
print("CarPlay legacy and shared-style cache checks passed")

// Appearance and selected motorcycle survive cold launch; older caches decode.
precondition(legacyLibrary.appearance == nil && legacyLibrary.motorcycle == nil)
let branded = CarPlayLibrary(routes: [], voice: true, color: "#ec3347", mapStyleJSON: sharedStyle, appearance: ["charcoal": "#17181b", "action": "#149ed0"], motorcycle: "funventure")
let brandedCache = try JSONDecoder().decode(CarPlayLibrary.self, from: JSONEncoder().encode(branded))
precondition(brandedCache.appearance == branded.appearance && brandedCache.motorcycle == "funventure")
print("CarPlay shared appearance and motorcycle cache checks passed")

// Search requests preserve the exact selected destination across the JS bridge.
let place = CarPlayPlace(id: "test-place", name: "Destination", address: "Selected address", latitude: 51.6, longitude: -0.2)
let work = CarPlayWork(id: "request-1", kind: "route", center: point(51.5, -0.12), query: nil, destination: place)
let requestJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(work)) as! [String: Any]
precondition(requestJSON["id"] as? String == "request-1")
let selected = requestJSON["destination"] as! [String: Any]
precondition(selected["latitude"] as? Double == 51.6 && selected["longitude"] as? Double == -0.2)
let failedWork = try JSONDecoder().decode(CarPlayWorkResult.self, from: Data(#"{"error":"No route found"}"#.utf8))
precondition(failedWork.route == nil && failedWork.error == "No route found")
print("CarPlay search bridge coordinates and error decoding checks passed")


// Reproduce Start ride at the already-visible root: SDK pop must not be called.
final class TemplateToken {}
let rootTemplate = TemplateToken(), listTemplate = TemplateToken()
var rootPopCalls = 0, rootCompletion: Bool?
carPlayReturnToRoot(root: rootTemplate, top: rootTemplate, pop: { _ in
  rootPopCalls += 1
  preconditionFailure("CarPlay would reject popping an already-visible root")
}, completion: { rootCompletion = $0 })
precondition(rootPopCalls == 0 && rootCompletion == true)
// A list/search preview must wait until the transition completes successfully.
var pendingPop: ((Bool) -> Void)?, previewReady: Bool?
carPlayReturnToRoot(root: rootTemplate, top: listTemplate, pop: { pendingPop = $0 }, completion: { previewReady = $0 })
precondition(previewReady == nil)
pendingPop?(true); precondition(previewReady == true)
carPlayReturnToRoot(root: rootTemplate, top: listTemplate, pop: { $0(false) }, completion: { previewReady = $0 })
precondition(previewReady == false)
carPlayReturnToRoot(root: rootTemplate, top: nil, pop: { _ in preconditionFailure("No stack to pop") }, completion: { previewReady = $0 })
precondition(previewReady == false)
print("CarPlay Start ride root/no-op, deferred preview and transition-failure checks passed")

// Native search/routing runs with URLSession: no React view or JS bridge exists
// in this executable. Provider requests and fixture parsing match phone policy.
let ukBoundary = try JSONDecoder().decode([[[Double]]].self, from: Data(contentsOf: URL(fileURLWithPath: "routing/catalogue/service/uk-boundary.json")))
let nativeClient = CarPlaySearchClient(routingURL: "https://routing.example.test", routingToken: "fixture-token", ukRings: ukBoundary)
let londonLocal = try nativeClient.usesSelfHosted(point(51.5, -0.12)); precondition(londonLocal)
let belfastLocal = try nativeClient.usesSelfHosted(point(54.6, -5.93)); precondition(belfastLocal)
let dublinLocal = try nativeClient.usesSelfHosted(point(53.35, -6.26)); precondition(!dublinLocal)
let parisLocal = try nativeClient.usesSelfHosted(point(48.86, 2.35)); precondition(!parisLocal)
let ukRequest = try nativeClient.routeRequest(from: point(51.5, -0.12), to: place.point, profile: "twisty", avoidMotorways: true)
precondition(ukRequest.httpMethod == "POST" && ukRequest.url?.host == "routing.example.test")
precondition(ukRequest.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-token")
let ukBody = try JSONSerialization.jsonObject(with: ukRequest.httpBody!) as! [String: Any]
let ukCosting = (ukBody["costing_options"] as! [String: Any])["motorcycle"] as! [String: Any]
precondition(ukCosting["exclude_highways"] as? Bool == true && ukCosting["use_trails"] as? Double == 0)
let publicRequest = try nativeClient.routeRequest(from: point(48.86, 2.35), to: place.point, profile: "twisty", avoidMotorways: false)
precondition(publicRequest.httpMethod == "GET" && publicRequest.url?.host == "valhalla1.openstreetmap.de")
precondition(publicRequest.value(forHTTPHeaderField: "Authorization") == nil)
let publicJSON = URLComponents(url: publicRequest.url!, resolvingAgainstBaseURL: false)!.queryItems!.first!.value!
let publicBody = try JSONSerialization.jsonObject(with: Data(publicJSON.utf8)) as! [String: Any]
let publicCosting = (publicBody["costing_options"] as! [String: Any])["motorcycle"] as! [String: Any]
precondition(publicCosting["exclude_highways"] == nil && publicCosting["use_highways"] as? Double == 0.75 && publicCosting["use_trails"] as? Double == 0.1)
let searchURL = URLComponents(url: nativeClient.searchRequest("King's Cross & St Pancras", center: point(51.501, -0.121)).url!, resolvingAgainstBaseURL: false)!
precondition(searchURL.queryItems!.contains(.init(name: "q", value: "King's Cross & St Pancras")))
precondition(searchURL.queryItems!.contains(.init(name: "lat", value: "51.50")))
print("Native CarPlay UK/NI/abroad selection, credentials, motorway/profile and GPS bias checks passed")

let photonFixture = Data(#"{"features":[{"geometry":{"type":"Point","coordinates":[-0.2,51.6]},"properties":{"name":"Destination","street":"Road","city":"Town","osm_type":"N","osm_id":42}},{"geometry":{"type":"Point","coordinates":[-0.2,51.6]},"properties":{"name":"Destination","street":"Road","city":"Town","osm_type":"N","osm_id":42}},{"geometry":{"type":"Point","coordinates":[0,91]},"properties":{"name":"Invalid"}}]}"#.utf8)
let nativePlaces = try CarPlaySearchClient.parsePlaces(photonFixture)
precondition(nativePlaces.count == 1 && nativePlaces[0].name == "Destination" && nativePlaces[0].address == "Road, Town")
precondition(nativePlaces[0].latitude == 51.6 && nativePlaces[0].longitude == -0.2)
func encodeShape(_ points: [(Int, Int)]) -> String {
  var bytes: [UInt8] = [], lat = 0, lon = 0
  for (latitude, longitude) in points {
    for delta in [latitude - lat, longitude - lon] {
      var value = delta < 0 ? ~(delta << 1) : delta << 1
      while value >= 32 { bytes.append(UInt8((value & 31) | 32) + 63); value >>= 5 }
      bytes.append(UInt8(value) + 63)
    }
    lat = latitude; lon = longitude
  }
  return String(decoding: bytes, as: UTF8.self)
}
let nativeShape = encodeShape([(51500000, -120000), (51501000, -121000), (51502000, -122000)])
let nativeFixture = try JSONSerialization.data(withJSONObject: ["trip": ["status": 0, "summary": ["length": 2.4, "time": 601], "legs": [["shape": nativeShape, "maneuvers": [
  ["type": 1, "instruction": "Head north", "begin_shape_index": 0, "end_shape_index": 1, "time": 300, "bearing_after": 270],
  ["type": 4, "instruction": "Arrive", "begin_shape_index": 2, "end_shape_index": 2, "time": 0]]]]]])
let nativeRoute = try CarPlaySearchClient.parseRoute(nativeFixture, destination: place, profile: "twisty")
precondition(nativeRoute.valid && nativeRoute.carPlayId == nativeRoute.id && nativeRoute.profile == "twisty")
precondition(nativeRoute.route[0].latitude == 51.5 && nativeRoute.route[2].longitude == -0.122)
precondition(nativeRoute.stops?.first?.latitude == place.latitude && nativeRoute.durationMin == 10 && nativeRoute.distanceKm == 2)
precondition(nativeRoute.maneuvers[0].bearingAfter == 270)
for bad in ["_", "~~~~~~~", " "] {
  do { _ = try CarPlaySearchClient.decodePolyline(bad); preconditionFailure("Invalid polyline accepted") } catch {}
}
print("Native CarPlay Photon filtering/deduplication and Valhalla geometry/turn/identity checks passed")

final class CarPlayFixtureProtocol: URLProtocol {
  static var fixture = Data()
  static var status = 200
  static var responder: ((URLRequest) -> (Int, Data))?
  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func startLoading() {
    let response = Self.responder?(request) ?? (Self.status, Self.fixture)
    client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: response.0, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: response.1)
    client?.urlProtocolDidFinishLoading(self)
  }
  override func stopLoading() {}
}
CarPlayFixtureProtocol.fixture = photonFixture
let fixtureConfig = URLSessionConfiguration.ephemeral
fixtureConfig.protocolClasses = [CarPlayFixtureProtocol.self]
let fixtureClient = CarPlaySearchClient(routingURL: "", routingToken: "", ukRings: [], session: URLSession(configuration: fixtureConfig))
let networkDone = DispatchSemaphore(value: 0)
Task {
  do {
    let result = try await fixtureClient.execute(.init(id: "native-only", kind: "search", center: point(51.5, -0.12), query: "Destination", destination: nil), profile: "winding", avoidMotorways: true)
    precondition(result.places?.count == 1)
    CarPlayFixtureProtocol.fixture = nativeFixture
    let routed = try await fixtureClient.execute(work, profile: "fast", avoidMotorways: false)
    precondition(routed.route?.valid == true && routed.route?.profile == "fast")
    CarPlayFixtureProtocol.status = 503
    do {
      _ = try await fixtureClient.execute(work, profile: "fast", avoidMotorways: false)
      preconditionFailure("HTTP failure accepted")
    } catch {}
    let cancelled = Task { () throws -> CarPlayWorkResult in
      withUnsafeCurrentTask { $0?.cancel() }
      return try await fixtureClient.execute(work, profile: "fast", avoidMotorways: false)
    }
    do { _ = try await cancelled.value; preconditionFailure("Cancelled request executed") }
    catch is CancellationError {}
  } catch { fatalError("Native-only request failed: \(error)") }
  networkDone.signal()
}
precondition(networkDone.wait(timeout: .now() + 5) == .success)
print("Native-only URLSession search and route execution passed without phone JS")
precondition(legacyLibrary.routingProfile == nil && legacyLibrary.avoidMotorways == nil)
var routingLibrary = styledLibrary
routingLibrary.routingProfile = "fast"; routingLibrary.avoidMotorways = false
routingLibrary.voice.toggle()
let cachedRoutingLibrary = try JSONDecoder().decode(CarPlayLibrary.self, from: JSONEncoder().encode(routingLibrary))
precondition(cachedRoutingLibrary.routingProfile == "fast" && cachedRoutingLibrary.avoidMotorways == false && cachedRoutingLibrary.voice)
print("Native CarPlay routing preferences survive cache and voice changes")

// Group reads are native, GET-only, ephemeral and independent of the phone UI.
let groupRoomId = String(repeating: "a", count: 64)
let groupNow = Date().timeIntervalSince1970 * 1000
let claims = try JSONSerialization.data(withJSONObject: ["sub": "own", "exp": groupNow / 1000 + 3600])
let groupToken = "header." + claims.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") + ".fixture-signature"
let groupAccess = CarPlayGroupAccess(ownId: "own", roomId: groupRoomId, roomRevision: 1, endpoint: "https://rooms.test", sessionEndpoint: "https://sessions.test", accessToken: groupToken)
precondition(groupAccess.valid)
for bad in ["http://rooms.test", "https://user:pass@rooms.test", "https://rooms.test?q=x", "https://rooms.test/path", "https://rooms.test#token", "https://rooms.test:443"] {
  precondition(CarPlayGroupAccess.root(bad) == nil)
}
func groupFixture(_ wall: Double, captureAge: Double = 0, sharing: Bool = true, state: String = "riding") throws -> Data {
  let fix: [String: Any] = ["latitude": 51.5, "longitude": -0.12, "accuracyM": 5, "capturedAt": wall - captureAge, "receivedAt": wall - captureAge,
    "sessionEpoch": "fixture-epoch-0000000", "sequence": 1, "headingDeg": 270, "speedMps": 5]
  return try JSONSerialization.data(withJSONObject: ["version": 1, "id": groupRoomId, "state": state, "expiresAt": wall + 3600000,
    "members": [["userId": "own", "displayName": "Me", "motorcycleType": "sports", "sharing": false, "fix": NSNull()],
                ["userId": "peer", "displayName": "Other rider", "motorcycleType": "cruiser", "sharing": sharing, "fix": fix]]])
}
let groupReading = CarPlayGroupReading(wall: groupNow, monotonic: 10000)
let groupClock = CarPlayGroupClock.sample(start: groupReading, end: groupReading, serverTime: groupNow)!
for (age, expected) in [(0.0, "fresh"), (21000.0, "stale"), (60000.0, "offline"), (300000.0, "hidden")] {
  let snapshot = try JSONDecoder().decode(CarPlayGroupSnapshot.self, from: groupFixture(groupNow, captureAge: age))
  precondition(snapshot.valid(for: groupAccess))
  let peers = snapshot.peers(ownId: "own", clock: groupClock, now: groupReading)
  precondition(expected == "hidden" ? peers.isEmpty : peers.count == 1 && peers[0].freshness == expected)
  if let peer = peers.first { precondition(peer.point.latitude == 51.5 && peer.heading == 270 && peer.motorcycle == "cruiser") }
}
let noConsent = try JSONDecoder().decode(CarPlayGroupSnapshot.self, from: groupFixture(groupNow, sharing: false))
precondition(noConsent.peers(ownId: "own", clock: groupClock, now: groupReading).isEmpty)
let endedGroup = try JSONDecoder().decode(CarPlayGroupSnapshot.self, from: groupFixture(groupNow, state: "ended"))
precondition(endedGroup.peers(ownId: "own", clock: groupClock, now: groupReading).isEmpty)
precondition(groupClock.bounds(.init(wall: groupNow + 5000, monotonic: 10000)) == nil)
precondition(groupClock.bounds(.init(wall: groupNow + 61000, monotonic: 71000)) == nil)
var groupFence = CarPlayGroupFence(connectionId: "first-scene")
precondition(groupFence.accept(.init(connectionId: "first-scene", revision: 2, access: nil)))
precondition(!groupFence.accept(.init(connectionId: "first-scene", revision: 1, access: groupAccess)))
precondition(!groupFence.accept(.init(connectionId: "old-scene", revision: 100, access: groupAccess)))
groupFence.connectionId = nil
precondition(!groupFence.accept(.init(connectionId: "first-scene", revision: 100, access: groupAccess)))
print("CarPlay group membership/consent, exact points, freshness, clock and late-scene fences passed")

let groupNetworkDone = DispatchSemaphore(value: 0)
CarPlayFixtureProtocol.responder = { request in
  precondition(request.httpMethod == "GET")
  precondition(request.value(forHTTPHeaderField: "Authorization") == "Bearer " + groupToken)
  precondition(request.value(forHTTPHeaderField: "Cache-Control") == "no-store")
  precondition(request.url?.query == nil)
  let wall = Date().timeIntervalSince1970 * 1000
  if request.url?.path == "/v1/session" {
    return (200, try! JSONSerialization.data(withJSONObject: ["userId": "own", "serverTime": wall, "expiresAt": wall + 3600000]))
  }
  precondition(request.url?.path == "/v1/rooms/" + groupRoomId)
  return (200, try! JSONSerialization.data(withJSONObject: ["room": JSONSerialization.jsonObject(with: groupFixture(wall))]))
}
Task {
  do {
    let reader = CarPlayGroupReader(session: URLSession(configuration: fixtureConfig))
    let result = try await reader.read(groupAccess, clock: nil)
    precondition(result.snapshot.peers(ownId: "own", clock: result.clock, now: .now).count == 1)
    CarPlayFixtureProtocol.responder = { _ in (403, Data()) }
    do { _ = try await reader.read(groupAccess, clock: result.clock); preconditionFailure("Removed membership accepted") }
    catch CarPlayGroupFailure.denied {}
  } catch { fatalError("Native CarPlay group read failed: \(error)") }
  groupNetworkDone.signal()
}
precondition(groupNetworkDone.wait(timeout: .now() + 5) == .success)
print("Native-only authenticated group reads passed without phone UI or permission handling")
