import Foundation
import CoreLocation

// CarPlay must not depend on a mounted phone React screen or its JS timers.
// Keep provider policy in step with src/utils/{places,routes}.ts.
struct CarPlaySearchClient {
  let routingURL: String
  let routingToken: String
  let ukRings: [[[Double]]]
  var session: URLSession = .shared

  static func bundled() -> CarPlaySearchClient {
    let config = Bundle.main.object(forInfoDictionaryKey: "BendboundCarPlayRouting") as? [String: String] ?? [:]
    let owner = Bundle(for: CarPlayResources.self)
    let bundle = owner.url(forResource: "BendboundCarPlayAssets", withExtension: "bundle").flatMap(Bundle.init(url:)) ?? owner
    let rings = bundle.url(forResource: "uk-boundary", withExtension: "json")
      .flatMap { try? Data(contentsOf: $0) }
      .flatMap { try? JSONDecoder().decode([[[Double]]].self, from: $0) } ?? []
    return .init(routingURL: config["url"] ?? "", routingToken: config["token"] ?? "", ukRings: rings)
  }

  func execute(_ work: CarPlayWork, profile: String, avoidMotorways: Bool) async throws -> CarPlayWorkResult {
    guard work.center.valid else { throw SearchError("Waiting for GPS. Try Search again shortly.") }
    if work.kind == "search" {
      let query = String((work.query ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
      guard query.count >= 2 else { return .init(places: [], route: nil, error: nil) }
      let places = try Self.parsePlaces(await load(searchRequest(query, center: work.center)))
      return .init(places: places, route: nil, error: nil)
    }
    guard work.kind == "route", let destination = work.destination, destination.point.valid,
          !destination.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw SearchError("Choose a valid destination.") }
    let data = try await load(routeRequest(from: work.center, to: destination.point, profile: profile, avoidMotorways: avoidMotorways))
    return .init(places: nil, route: try Self.parseRoute(data, destination: destination, profile: profile), error: nil)
  }

  func searchRequest(_ query: String, center: CarPlayPoint) -> URLRequest {
    var url = URLComponents(string: "https://photon.komoot.io/api/")!
    url.queryItems = [URLQueryItem(name: "q", value: query), .init(name: "limit", value: "8"), .init(name: "lang", value: "en"),
      .init(name: "lat", value: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), center.latitude)),
      .init(name: "lon", value: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), center.longitude))]
    return URLRequest(url: url.url!, timeoutInterval: 8)
  }

  func usesSelfHosted(_ start: CarPlayPoint) throws -> Bool {
    guard !routingURL.isEmpty else { return false }
    // A missing packaged boundary must not silently send UK routes elsewhere.
    guard !ukRings.isEmpty else { throw SearchError("Routing configuration is unavailable. Open Bendbound on iPhone and try again.") }
    return ukRings.contains { ring in
      guard ring.count >= 3, ring.allSatisfy({ $0.count == 2 }) else { return false }
      var inside = false, j = ring.count - 1
      for i in ring.indices {
        let a = ring[i], b = ring[j]
        if (a[1] > start.latitude) != (b[1] > start.latitude),
           start.longitude < (b[0] - a[0]) * (start.latitude - a[1]) / (b[1] - a[1]) + a[0] { inside.toggle() }
        j = i
      }
      return inside
    }
  }

  func routeRequest(from start: CarPlayPoint, to end: CarPlayPoint, profile: String, avoidMotorways: Bool) throws -> URLRequest {
    let local = try usesSelfHosted(start)
    let locations: [[String: Any]] = [start, end].map { ["lat": $0.latitude, "lon": $0.longitude, "type": "break", "search_cutoff": local ? 200 : 35000] }
    var costing: [String: Any] = ["use_highways": avoidMotorways ? 0.05 : 0.75, "use_tolls": avoidMotorways ? 0.2 : 0.5, "use_trails": !local && profile == "twisty" ? 0.1 : 0]
    if local { costing["exclude_highways"] = avoidMotorways }
    let body = try JSONSerialization.data(withJSONObject: ["locations": locations, "costing": "motorcycle", "costing_options": ["motorcycle": costing], "shape_format": "polyline6", "directions_options": ["units": "kilometers"]])
    if local {
      guard let url = URL(string: routingURL + "/route"), ["https", "http"].contains(url.scheme ?? ""), url.host != nil else { throw SearchError("The routing service address is invalid.") }
      var request = URLRequest(url: url, timeoutInterval: 15)
      request.httpMethod = "POST"; request.httpBody = body
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      if !routingToken.isEmpty { request.setValue("Bearer " + routingToken, forHTTPHeaderField: "Authorization") }
      return request
    }
    var url = URLComponents(string: "https://valhalla1.openstreetmap.de/route")!
    url.queryItems = [.init(name: "json", value: String(decoding: body, as: UTF8.self))]
    return URLRequest(url: url.url!, timeoutInterval: 10)
  }

  private func load(_ request: URLRequest) async throws -> Data {
    try Task.checkCancellation()
    let (data, response) = try await session.data(for: request)
    try Task.checkCancellation()
    guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw SearchError("The service is unavailable. Please try again.") }
    guard data.count <= 16_000_000 else { throw SearchError("The service returned an invalid response.") }
    return data
  }

  static func parsePlaces(_ data: Data) throws -> [CarPlayPlace] {
    guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any], let features = object["features"] as? [[String: Any]] else { throw SearchError("Invalid place search response.") }
    var places: [CarPlayPlace] = []
    for feature in features {
      guard let geometry = feature["geometry"] as? [String: Any], geometry["type"] as? String == "Point",
            let coordinates = geometry["coordinates"] as? [Double], coordinates.count >= 2,
            let properties = feature["properties"] as? [String: Any] else { continue }
      let point = CarPlayPoint(latitude: coordinates[1], longitude: coordinates[0])
      guard point.valid else { continue }
      func text(_ key: String) -> String { (properties[key] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
      let street = [text("housenumber"), text("street")].filter { !$0.isEmpty }.joined(separator: " ")
      let name = [text("name"), street, text("city"), text("postcode")].first { !$0.isEmpty } ?? ""
      guard !name.isEmpty else { continue }
      var parts: [String] = []
      for part in [street, text("district"), text("city"), text("state"), text("postcode"), text("country")] where !part.isEmpty && part != name && !parts.contains(part) { parts.append(part) }
      let osmID = (properties["osm_id"] as? NSNumber)?.stringValue ?? name
      let id = "\(text("osm_type")):\(osmID):\(point.longitude):\(point.latitude)"
      let place = CarPlayPlace(id: id, name: name, address: parts.joined(separator: ", "), latitude: point.latitude, longitude: point.longitude)
      if let index = places.firstIndex(where: { $0.id == id }) { places[index] = place } else { places.append(place) }
    }
    return Array(places.prefix(8))
  }

  static func parseRoute(_ data: Data, destination: CarPlayPlace, profile: String) throws -> CarPlayRoute {
    let response = try JSONDecoder().decode(ValhallaResponse.self, from: data)
    guard let trip = response.trip, trip.status == 0, !trip.legs.isEmpty, trip.summary.length.isFinite, trip.summary.length > 0, trip.summary.time.isFinite, trip.summary.time >= 0 else { throw SearchError("No road route was found. Try a nearby destination.") }
    var points: [CarPlayPoint] = [], turns: [CarPlayTurn] = []
    for leg in trip.legs {
      let shape = try decodePolyline(leg.shape)
      guard shape.count >= 2 else { throw SearchError("The route has invalid geometry.") }
      if let previous = points.last, let first = shape.first {
        guard CLLocation(latitude: previous.latitude, longitude: previous.longitude).distance(from: CLLocation(latitude: first.latitude, longitude: first.longitude)) <= 1 else { throw SearchError("The route sections could not be joined.") }
      }
      let duplicate = points.last.map { $0.latitude == shape[0].latitude && $0.longitude == shape[0].longitude } ?? false
      let offset = points.count - (duplicate ? 1 : 0)
      points.append(contentsOf: shape.dropFirst(duplicate ? 1 : 0))
      for turn in leg.maneuvers ?? [] {
        guard turn.begin_shape_index >= 0, turn.end_shape_index >= turn.begin_shape_index, turn.end_shape_index < shape.count else { throw SearchError("The route has invalid turn instructions.") }
        turns.append(.init(type: turn.type, instruction: turn.instruction, spokenInstruction: turn.verbal_pre_transition_instruction ?? turn.verbal_succinct_transition_instruction,
          streetName: turn.street_names?.first, beginShapeIndex: offset + turn.begin_shape_index, endShapeIndex: offset + turn.end_shape_index, timeSeconds: turn.time.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }, bearingAfter: turn.bearing_after ?? turn.begin_heading))
      }
    }
    let id = "carplay-" + UUID().uuidString
    var route = CarPlayRoute(id: id, title: destination.name, route: points, maneuvers: turns, durationMin: max(1, (trip.summary.time / 60).rounded()), distanceKm: max(1, trip.summary.length.rounded()), profile: profile)
    route.stops = [.init(id: destination.id, name: destination.name, address: destination.address, latitude: destination.latitude, longitude: destination.longitude)]
    route.carPlayId = id
    guard route.valid else { throw SearchError("No route with turn instructions was found. Try a nearby destination.") }
    return route
  }

  static func decodePolyline(_ value: String) throws -> [CarPlayPoint] {
    let bytes = Array(value.utf8)
    var index = 0, latitude = 0, longitude = 0, points: [CarPlayPoint] = []
    func component() throws -> Int {
      var result = 0
      for shift in stride(from: 0, through: 30, by: 5) {
        guard index < bytes.count, bytes[index] >= 63, bytes[index] <= 126 else { throw SearchError("The route has invalid geometry.") }
        let byte = Int(bytes[index]) - 63; index += 1
        guard shift < 30 || byte <= 3 else { throw SearchError("The route has invalid geometry.") }
        result |= (byte & 31) << shift
        if byte < 32 { return result & 1 == 1 ? ~(result >> 1) : result >> 1 }
      }
      throw SearchError("The route has invalid geometry.")
    }
    while index < bytes.count {
      latitude += try component(); longitude += try component()
      let point = CarPlayPoint(latitude: Double(latitude) / 1_000_000, longitude: Double(longitude) / 1_000_000)
      guard point.valid else { throw SearchError("The route has invalid geometry.") }
      points.append(point)
    }
    return points
  }
}

private final class CarPlayResources: NSObject {}
private struct SearchError: LocalizedError {
  let message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
private struct ValhallaResponse: Decodable {
  let trip: Trip?
  struct Trip: Decodable {
    let status: Int
    let summary: Summary
    let legs: [Leg]
  }
  struct Summary: Decodable { let length: Double; let time: Double }
  struct Leg: Decodable { let shape: String; let maneuvers: [Turn]? }
  struct Turn: Decodable {
    let type: Int
    let instruction: String
    let verbal_pre_transition_instruction: String?
    let verbal_succinct_transition_instruction: String?
    let street_names: [String]?
    let begin_shape_index: Int
    let end_shape_index: Int
    let time: Double?
    let begin_heading: Double?
    let bearing_after: Double?
  }
}
