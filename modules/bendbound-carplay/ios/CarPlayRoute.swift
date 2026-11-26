import Foundation
import CoreGraphics
import CoreLocation

struct CarPlayPoint: Codable, Equatable {
  let latitude: Double
  let longitude: Double
  var coordinate: CLLocationCoordinate2D { .init(latitude: latitude, longitude: longitude) }
  var valid: Bool { latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180 }
}

struct CarPlayTurn: Codable {
  let type: Int
  let instruction: String
  let spokenInstruction: String?
  let streetName: String?
  let beginShapeIndex: Int
  let endShapeIndex: Int
  let timeSeconds: Double?
  var bearingAfter: Double? = nil
  var isArrival: Bool { [4, 5, 6].contains(type) }
  var symbol: String {
    let text = instruction.lowercased()
    if isArrival { return "flag.checkered" }
    if text.contains("roundabout") || text.contains("rotary") { return "arrow.triangle.2.circlepath" }
    if text.contains("u-turn") { return text.contains("right") ? "arrow.uturn.right" : "arrow.uturn.left" }
    if text.contains("left") { return "arrow.turn.up.left" }
    if text.contains("right") { return "arrow.turn.up.right" }
    return "arrow.up"
  }
}

struct CarPlayStop: Codable {
  let id: String
  let name: String
  let address: String?
  let latitude: Double
  let longitude: Double
}

struct CarPlayRoute: Codable {
  let id: String
  let title: String
  let route: [CarPlayPoint]
  let maneuvers: [CarPlayTurn]
  let durationMin: Double
  let distanceKm: Double
  let profile: String
  var stops: [CarPlayStop]? = nil
  var roundTrip: Bool? = nil
  var carPlayId: String? = nil
  var valid: Bool {
    route.count >= 2 && route.allSatisfy(\.valid) && route.contains { $0.latitude != route[0].latitude || $0.longitude != route[0].longitude } && !title.isEmpty && durationMin.isFinite && durationMin > 0 && distanceKm.isFinite && distanceKm > 0
      && maneuvers.contains { $0.type > 3 } && maneuvers.allSatisfy {
        !$0.instruction.isEmpty && $0.beginShapeIndex >= 0 && $0.endShapeIndex >= $0.beginShapeIndex && $0.endShapeIndex < route.count
      } && zip(maneuvers, maneuvers.dropFirst()).allSatisfy { $0.beginShapeIndex <= $1.beginShapeIndex }
  }
  var distances: [Double] {
    var result = [0.0]
    for index in 1..<route.count {
      let a = route[index - 1], b = route[index]
      result.append(result.last! + CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)))
    }
    return result
  }
}

struct CarPlayProgress {
  let index: Int
  let metres: Double
  let offRouteMetres: Double
}

// Project onto segments, rather than rounding to vertices. Keep a local forward
// window after the initial match so a route crossing does not skip a whole loop.
func carPlayProgress(_ route: CarPlayRoute, distances: [Double], location: CLLocationCoordinate2D, hint: Int?) -> CarPlayProgress {
  let start = max(0, (hint ?? 0) - 8)
  let end = min(route.route.count - 1, hint.map { $0 + 200 } ?? route.route.count - 1)
  let scaleY = 111_195.0, scaleX = scaleY * cos(location.latitude * .pi / 180)
  var best = CarPlayProgress(index: start, metres: distances[start], offRouteMetres: .infinity)
  for i in start..<end {
    let a = route.route[i], b = route.route[i + 1]
    let x = (a.longitude - location.longitude) * scaleX, y = (a.latitude - location.latitude) * scaleY
    let dx = (b.longitude - a.longitude) * scaleX, dy = (b.latitude - a.latitude) * scaleY
    let length = dx * dx + dy * dy
    let fraction = length > 0 ? min(1, max(0, -(x * dx + y * dy) / length)) : 0
    let distance = hypot(x + fraction * dx, y + fraction * dy)
    if distance < best.offRouteMetres {
      best = .init(index: i, metres: distances[i] + fraction * (distances[i + 1] - distances[i]), offRouteMetres: distance)
    }
  }
  return best
}

struct CarPlayLibrary: Codable {
  var routes: [CarPlayRoute]
  var voice: Bool
  let color: String
  let mapStyleJSON: String?
  let appearance: [String: String]?
  let motorcycle: String?
  var routingProfile: String? = nil
  var avoidMotorways: Bool? = nil

  init(routes: [CarPlayRoute], voice: Bool, color: String, mapStyleJSON: String? = nil, appearance: [String: String]? = nil, motorcycle: String? = nil) {
    self.routes = routes; self.voice = voice; self.color = color; self.mapStyleJSON = mapStyleJSON
    self.appearance = appearance; self.motorcycle = motorcycle
  }
}

struct CarPlayPhoneRide: Codable {
  let route: CarPlayRoute?
  let paused: Bool
  let recording: Bool
}

// Valhalla maneuver times describe travel over their shape spans. Integrate the
// part between the matched location and the target; old saved routes without
// those times use their whole-route average, rather than fabricated traffic ETA.
func carPlayTravelSeconds(_ route: CarPlayRoute, distances: [Double], from start: Double, to end: Double) -> Double {
  guard end > start else { return 0 }
  let spans = route.maneuvers.filter { $0.endShapeIndex > $0.beginShapeIndex }
  if spans.isEmpty || spans.contains(where: { $0.timeSeconds == nil || !($0.timeSeconds!.isFinite) || $0.timeSeconds! < 0 }) {
    return route.durationMin * 60 * (end - start) / max(1, distances.last ?? 1)
  }
  var seconds = 0.0, covered = 0.0
  for turn in spans {
    let begin = distances[turn.beginShapeIndex], finish = distances[turn.endShapeIndex]
    let overlap = max(0, min(end, finish) - max(start, begin))
    if finish > begin { seconds += turn.timeSeconds! * overlap / (finish - begin); covered += overlap }
  }
  return seconds + max(0, end - start - covered) * route.durationMin * 60 / max(1, distances.last ?? 1)
}

struct CarPlayCommandQueue<Snapshot> {
  private var pending: [(revision: Int, snapshot: Snapshot)] = []
  var first: Snapshot? { pending.first?.snapshot }
  mutating func append(_ snapshot: Snapshot, revision: Int) { pending.append((revision, snapshot)) }
  mutating func acknowledge(_ revision: Int) { pending.removeAll { $0.revision <= revision } }
}

// Fit projected map geometry into the actual unobscured screen rectangle. This
// expands/shifts the full camera rect explicitly, avoiding MapKit's implicit
// safe-area/layout-margin padding in its edgePadding overload.
func carPlayCameraRect(content: CGRect, bounds: CGRect, visible: CGRect) -> CGRect? {
  guard bounds.width > 0, bounds.height > 0, visible.width > 1, visible.height > 1,
        content.width.isFinite, content.height.isFinite,
        content.width > 0 || content.height > 0 else { return nil }
  let scale = max(content.width / visible.width, content.height / visible.height)
  return CGRect(x: content.midX - (visible.midX - bounds.minX) * scale,
                y: content.midY - (visible.midY - bounds.minY) * scale,
                width: bounds.width * scale, height: bounds.height * scale)
}

// GPS course is the direction of travel, independent of the phone's mounting.
// Retain the last usable bearing when stopped or when GPS has no course.
func carPlayTravelHeading(course: Double, speed: Double, previous: Double) -> Double {
  guard course.isFinite, course >= 0, course < 360, speed.isFinite, speed >= 1 else { return previous }
  return course
}

func carPlayRotatedCameraCenter(_ center: CGPoint, around anchor: CGPoint, heading: Double) -> CGPoint {
  let radians = heading * .pi / 180
  let dx = center.x - anchor.x, dy = center.y - anchor.y
  return CGPoint(x: anchor.x + dx * cos(radians) - dy * sin(radians),
                 y: anchor.y + dx * sin(radians) + dy * cos(radians))
}


struct CarPlayPlace: Codable {
  let id: String
  let name: String
  let address: String
  let latitude: Double
  let longitude: Double
  var point: CarPlayPoint { .init(latitude: latitude, longitude: longitude) }
}

struct CarPlayWork: Encodable {
  let id: String
  let kind: String
  let center: CarPlayPoint
  let query: String?
  let destination: CarPlayPlace?
}

struct CarPlayWorkResult: Decodable {
  let places: [CarPlayPlace]?
  let route: CarPlayRoute?
  let error: String?
}


// A no-op root pop can fail in CarPlay. With no completion handler, framework
// transition failures become Objective-C exceptions instead of recoverable errors.
func carPlayReturnToRoot<Template: AnyObject>(root: Template?, top: Template?,
  pop: (@escaping (Bool) -> Void) -> Void, completion: @escaping (Bool) -> Void) {
  guard let root, let top else { completion(false); return }
  if root === top { completion(true); return }
  pop(completion)
}

// Ephemeral read-only group access. Intentionally not Encodable: neither bearer
// credentials nor peer coordinates belong in the persisted CarPlay library.
struct CarPlayGroupAccess: Decodable, Equatable {
  let ownId: String
  let roomId: String
  let roomRevision: Int
  let endpoint: String
  let sessionEndpoint: String
  let accessToken: String
  static func root(_ value: String) -> URL? {
    guard let url = URLComponents(string: value), url.scheme == "https", let host = url.host, !host.isEmpty,
          url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
          url.path.isEmpty || url.path == "/" else { return nil }
    return url.url
  }
  var tokenExpiry: Double? {
    let parts = accessToken.split(separator: ".", omittingEmptySubsequences: false)
    guard parts.count == 3 else { return nil }
    var base64 = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
    guard let bytes = Data(base64Encoded: base64), let claims = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
          claims["sub"] as? String == ownId, let exp = claims["exp"] as? Double, exp.isFinite, exp > 0 else { return nil }
    return exp * 1000 // Expiry hint only; every request is authorized by the server.
  }
  var valid: Bool {
    !ownId.isEmpty && ownId.count <= 256 && roomId.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil
      && roomRevision >= 0 && Self.root(endpoint) != nil && Self.root(sessionEndpoint) != nil && tokenExpiry != nil
  }
}
struct CarPlayGroupEnvelope: Decodable {
  let connectionId: String
  let revision: Int
  let access: CarPlayGroupAccess?
}
struct CarPlayGroupFence {
  var connectionId: String? = nil
  var revision = 0
  mutating func accept(_ envelope: CarPlayGroupEnvelope) -> Bool {
    guard let connectionId, envelope.connectionId == connectionId, envelope.revision > revision else { return false }
    revision = envelope.revision
    return true
  }
}
struct CarPlayGroupReading {
  let wall: Double
  let monotonic: Double
  static var now: Self { .init(wall: Date().timeIntervalSince1970 * 1000, monotonic: ProcessInfo.processInfo.systemUptime * 1000) }
}
struct CarPlayGroupClock {
  let serverTime: Double
  let roundTrip: Double
  let received: CarPlayGroupReading
  static func sample(start: CarPlayGroupReading, end: CarPlayGroupReading, serverTime: Double) -> Self? {
    let rtt = end.monotonic - start.monotonic
    guard serverTime.isFinite, serverTime >= 0, rtt.isFinite, rtt >= 0, rtt <= 2000,
          abs(end.wall - start.wall - rtt) <= 100 else { return nil }
    return .init(serverTime: serverTime, roundTrip: rtt, received: end)
  }
  func bounds(_ now: CarPlayGroupReading) -> (earliest: Double, latest: Double)? {
    let age = now.monotonic - received.monotonic
    guard age.isFinite, age >= 0, age <= 60000, abs(now.wall - received.wall - age) <= 100 else { return nil }
    let error = 1 + (age + roundTrip) * 0.0001
    return (serverTime + age - error, serverTime + roundTrip + age + error)
  }
}
struct CarPlayGroupPeer: Equatable {
  let id: String
  let name: String
  let motorcycle: String
  let point: CarPlayPoint
  let heading: Double?
  let freshness: String
}
struct CarPlayGroupSnapshot: Decodable {
  let version: Int
  let id: String
  let state: String
  let expiresAt: Double
  let members: [Member]
  struct Member: Decodable {
    let userId: String
    let displayName: String
    let motorcycleType: String
    let sharing: Bool
    let fix: Fix?
  }
  struct Fix: Decodable {
    let latitude: Double
    let longitude: Double
    let accuracyM: Double
    let capturedAt: Double
    let receivedAt: Double
    let headingDeg: Double?
    let speedMps: Double?
    let sessionEpoch: String
    let sequence: Int
    var valid: Bool {
      CarPlayPoint(latitude: latitude, longitude: longitude).valid && accuracyM.isFinite && accuracyM >= 0 && accuracyM <= 100
        && capturedAt.isFinite && receivedAt.isFinite && capturedAt >= 0 && receivedAt >= 0 && sequence >= 0
        && sessionEpoch.range(of: "^[A-Za-z0-9-]{16,64}$", options: .regularExpression) != nil
        && (headingDeg == nil || (headingDeg!.isFinite && headingDeg! >= 0 && headingDeg! < 360))
        && (speedMps == nil || (speedMps!.isFinite && speedMps! >= 0 && speedMps! <= 150))
    }
  }
  func valid(for access: CarPlayGroupAccess) -> Bool {
    version == 1 && id == access.roomId && ["lobby", "riding", "ended"].contains(state) && expiresAt.isFinite
      && members.count <= 10 && Set(members.map(\.userId)).count == members.count && members.contains { $0.userId == access.ownId }
      && members.allSatisfy { !$0.userId.isEmpty && !$0.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.displayName.count <= 80 && ($0.fix == nil || $0.fix!.valid) }
  }
  func peers(ownId: String, clock: CarPlayGroupClock?, now: CarPlayGroupReading) -> [CarPlayGroupPeer] {
    guard let bounds = clock?.bounds(now), state == "riding", expiresAt > bounds.latest else { return [] }
    return members.compactMap { member in
      guard member.userId != ownId, member.sharing, let fix = member.fix, fix.valid,
            fix.capturedAt <= bounds.earliest + 1000, fix.receivedAt <= bounds.earliest + 1000 else { return nil }
      let age = max(0, bounds.latest - fix.capturedAt, bounds.latest - fix.receivedAt)
      guard age < 300000 else { return nil }
      return .init(id: member.userId, name: member.displayName, motorcycle: member.motorcycleType,
        point: .init(latitude: fix.latitude, longitude: fix.longitude), heading: fix.headingDeg,
        freshness: age >= 60000 ? "offline" : age > 20000 ? "stale" : "fresh")
    }
  }
}
enum CarPlayGroupFailure: Error, Equatable { case denied, invalid, unavailable }
struct CarPlayGroupRead {
  let snapshot: CarPlayGroupSnapshot
  let clock: CarPlayGroupClock
}
private final class CarPlayGroupRedirectBlocker: NSObject, URLSessionTaskDelegate {
  func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                  newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
struct CarPlayGroupReader {
  var session: URLSession = Self.ephemeralSession()
  static func ephemeralSession() -> URLSession {
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil; config.httpCookieStorage = nil; config.httpShouldSetCookies = false
    config.requestCachePolicy = .reloadIgnoringLocalCacheData
    return URLSession(configuration: config, delegate: CarPlayGroupRedirectBlocker(), delegateQueue: nil)
  }
  func request(root: String, path: String, access: CarPlayGroupAccess) throws -> URLRequest {
    guard let base = CarPlayGroupAccess.root(root), let url = URL(string: path, relativeTo: base)?.absoluteURL else { throw CarPlayGroupFailure.invalid }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
    request.setValue("Bearer " + access.accessToken, forHTTPHeaderField: "Authorization")
    request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
    return request
  }
  private func load(_ request: URLRequest) async throws -> Data {
    try Task.checkCancellation()
    let (data, response) = try await session.data(for: request)
    try Task.checkCancellation()
    guard let response = response as? HTTPURLResponse else { throw CarPlayGroupFailure.invalid }
    if [401, 403, 404].contains(response.statusCode) { throw CarPlayGroupFailure.denied }
    guard (200..<300).contains(response.statusCode) else { throw CarPlayGroupFailure.unavailable }
    guard data.count <= 256000 else { throw CarPlayGroupFailure.invalid }
    return data
  }
  func read(_ access: CarPlayGroupAccess, clock previous: CarPlayGroupClock?) async throws -> CarPlayGroupRead {
    guard access.valid else { throw CarPlayGroupFailure.denied }
    var clock = previous
    let now = CarPlayGroupReading.now
    if clock?.bounds(now) == nil || now.monotonic - (clock?.received.monotonic ?? 0) > 30000 {
      struct Session: Decodable { let userId: String; let expiresAt: Double; let serverTime: Double }
      let start = CarPlayGroupReading.now
      let value = try JSONDecoder().decode(Session.self, from: await load(request(root: access.sessionEndpoint, path: "/v1/session", access: access)))
      let end = CarPlayGroupReading.now
      guard value.userId == access.ownId, value.expiresAt > value.serverTime,
            let sampled = CarPlayGroupClock.sample(start: start, end: end, serverTime: value.serverTime) else { throw CarPlayGroupFailure.invalid }
      clock = sampled
    }
    guard let clock, let bounds = clock.bounds(.now) else { throw CarPlayGroupFailure.invalid }
    guard let expiry = access.tokenExpiry, expiry > bounds.latest else { throw CarPlayGroupFailure.denied }
    struct Response: Decodable { let room: CarPlayGroupSnapshot }
    let response = try JSONDecoder().decode(Response.self, from: await load(request(root: access.endpoint, path: "/v1/rooms/" + access.roomId, access: access)))
    guard response.room.valid(for: access) else { throw CarPlayGroupFailure.invalid }
    guard let endBounds = clock.bounds(.now) else { throw CarPlayGroupFailure.invalid }
    guard response.room.state == "riding", response.room.expiresAt > endBounds.latest, expiry > endBounds.latest else { throw CarPlayGroupFailure.denied }
    return .init(snapshot: response.room, clock: clock)
  }
}
