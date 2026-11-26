import UIKit
import MapKit
import MapLibre

@MainActor
final class CarPlayMapController: UIViewController, MLNMapViewDelegate {
  private let map: MLNMapView
  var route: CarPlayRoute?
  var tint = UIColor(red: 236 / 255, green: 51 / 255, blue: 71 / 255, alpha: 1)
  private var appearance = CarPlayAppearance(nil)
  private var motorcycle = "adventure"
  private var routeAnnotations: [CarPlayMapMarker] = []
  private var rider: CarPlayMapMarker?
  private var groupMarkers: [String: CarPlayGroupMarker] = [:]
  var overview = false
  var position: CLLocation?
  private var travelHeading: CLLocationDirection = 0
  private var polyline: MLNPolyline?
  private var lastPan = CGPoint.zero
  private var manuallyPanned = false
  private var lastLayout: CGRect = .zero
  private var lastInsets: UIEdgeInsets = .zero
  private var currentStyleJSON: String?
  private let attribution = UILabel()
  // A neutral canvas until the shared phone style arrives. Never load demo tiles.
  private static let emptyStyle = ##"{"version":8,"sources":{},"layers":[{"id":"background","type":"background","paint":{"background-color":"#eef0ec"}}]}"##

  init(styleJSON: String?) {
    let validStyle = Self.validStyle(styleJSON)
    currentStyleJSON = validStyle
    map = MLNMapView(frame: .zero, styleJSON: validStyle ?? Self.emptyStyle)
    super.init(nibName: nil, bundle: nil)
  }
  required init?(coder: NSCoder) { nil }

  private static func validStyle(_ json: String?) -> String? {
    guard let json, let data = json.data(using: .utf8),
          let style = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          style["version"] as? Int == 8, style["sources"] is [String: Any], style["layers"] is [[String: Any]] else { return nil }
    return json
  }

  override func loadView() {
    map.delegate = self
    map.tintColor = appearance.action
    // As on the phone, a native MapLibre view renders the shared style JSON.
    // CarPlay owns every interactive control above this map.
    map.automaticallyAdjustsContentInset = false
    map.contentInset = .zero
    map.showsUserLocation = false
    map.isRotateEnabled = false
    map.isPitchEnabled = false
    map.isScrollEnabled = false
    map.isZoomEnabled = false
    map.minimumZoomLevel = 2
    map.maximumZoomLevel = 19
    map.compassView.isHidden = true
    map.logoView.isHidden = true
    map.attributionButton.isHidden = true
    map.accessibilityLabel = "Bendbound route map"
    view = map
    // Map attribution is legal map content, not a custom CarPlay control.
    attribution.text = "OpenFreeMap · © OpenMapTiles · © OpenStreetMap"
    attribution.font = .systemFont(ofSize: 10)
    attribution.textColor = .darkGray
    attribution.backgroundColor = .clear
    attribution.isOpaque = false
    attribution.isUserInteractionEnabled = false
    map.addSubview(attribution)
  }
  override func viewSafeAreaInsetsDidChange() { super.viewSafeAreaInsetsDidChange(); layoutAttribution(); frameRoute(animated: false) }
  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    layoutAttribution()
    if view.bounds != lastLayout || view.safeAreaInsets != lastInsets {
      lastLayout = view.bounds; lastInsets = view.safeAreaInsets
      frameRoute(animated: false)
    }
  }
  private func layoutAttribution() {
    guard isViewLoaded else { return }
    let area = view.bounds.inset(by: view.safeAreaInsets)
    attribution.sizeToFit()
    let width = min(attribution.bounds.width + 8, max(0, area.width - 12))
    attribution.frame = CGRect(x: area.minX + 6, y: area.maxY - 20, width: width, height: 14)
    attribution.adjustsFontSizeToFitWidth = true
    map.bringSubviewToFront(attribution)
  }
  func applyAppearance(_ appearance: CarPlayAppearance, motorcycle: String) {
    guard self.appearance != appearance || self.motorcycle != motorcycle else { return }
    self.appearance = appearance
    self.motorcycle = motorcycle
    guard isViewLoaded else { return }
    map.tintColor = appearance.action
    attribution.textColor = .darkGray
    attribution.backgroundColor = .clear
    updateMarkers()
    if let rider { map.removeAnnotation(rider); map.addAnnotation(rider) }
    for marker in groupMarkers.values {
      if let view = map.view(for: marker) { configurePeer(view, peer: marker.peer) }
    }
  }

  private func updateMarkers() {
    map.removeAnnotations(routeAnnotations)
    routeAnnotations = []
    guard let route else { return }
    let flag = route.roundTrip == true || route.stops?.isEmpty == false
    let start = CarPlayMapMarker(coordinate: route.route[0].coordinate, text: flag ? nil : "1", symbol: flag ? "flag.fill" : nil, kind: .start)
    start.title = route.roundTrip == true ? "Start and finish" : "Route start"
    routeAnnotations.append(start)
    if let stops = route.stops, !stops.isEmpty {
      for (index, stop) in stops.enumerated() {
        guard CLLocationCoordinate2DIsValid(.init(latitude: stop.latitude, longitude: stop.longitude)) else { continue }
        var value = index + 1, label = ""
        while value > 0 { label = String(UnicodeScalar(65 + (value - 1) % 26)!) + label; value = (value - 1) / 26 }
        let marker = CarPlayMapMarker(coordinate: .init(latitude: stop.latitude, longitude: stop.longitude), text: label, symbol: nil, kind: .stop)
        marker.title = stop.name
        routeAnnotations.append(marker)
      }
    } else if route.roundTrip != true {
      let end = CarPlayMapMarker(coordinate: route.route.last!.coordinate, text: "2", symbol: nil, kind: .stop)
      end.title = "Route finish"
      routeAnnotations.append(end)
    }
    map.addAnnotations(routeAnnotations)
  }

  nonisolated func mapView(_ mapView: MLNMapView, viewFor annotation: MLNAnnotation) -> MLNAnnotationView? {
    // MapLibre synchronously requests annotation views on the UIKit main thread.
    MainActor.assumeIsolated { annotationView(for: annotation) }
  }

  private func annotationView(for annotation: MLNAnnotation) -> MLNAnnotationView? {
    if let peer = annotation as? CarPlayGroupMarker {
      let view = MLNAnnotationView(reuseIdentifier: nil)
      view.frame = CGRect(x: 0, y: 0, width: 28, height: 28)
      view.isUserInteractionEnabled = false; view.clipsToBounds = false
      let image = UIImageView(frame: view.bounds); image.tag = 1; image.contentMode = .scaleAspectFit
      let label = UILabel(); label.tag = 2; label.isUserInteractionEnabled = false
      view.addSubview(image); view.addSubview(label)
      configurePeer(view, peer: peer.peer)
      return view
    }
    guard let marker = annotation as? CarPlayMapMarker else { return nil }
    let isRider = marker.kind == .rider
    // RideMap uses a 63pt sprite on a tall phone display. At 32pt on the
    // shorter CarPlay display it occupies a similar share of the map height.
    let size: CGFloat = isRider ? 32 : marker.kind == .start ? 32 : 40
    let annotationView = MLNAnnotationView(reuseIdentifier: nil)
    annotationView.frame = CGRect(x: 0, y: 0, width: size, height: size)
    annotationView.isUserInteractionEnabled = false
    let imageView = UIImageView(frame: annotationView.bounds)
    imageView.contentMode = .scaleAspectFit
    if isRider {
      imageView.image = motorcycleImage(motorcycle)
      if imageView.image == nil { imageView.image = appearance.marker(text: nil, symbol: "location.north.fill", fill: appearance.action, size: size) }
      imageView.transform = CGAffineTransform(rotationAngle: (travelHeading - map.direction) * .pi / 180)
    } else {
      imageView.image = appearance.marker(text: marker.text, symbol: marker.symbol, fill: marker.kind == .start ? appearance.surface : tint, size: size)
    }
    annotationView.addSubview(imageView)
    annotationView.accessibilityLabel = marker.title
    return annotationView
  }

  private func motorcycleImage(_ type: String) -> UIImage? {
    let allowed = ["sports", "adventure", "cruiser", "motocross", "funventure", "bogdan", "radu", "petre", "foca", "scooter"]
    let name = allowed.contains(type) ? type : "adventure"
    let module = Bundle(for: CarPlayMapController.self)
    guard let url = module.url(forResource: "BendboundCarPlayAssets", withExtension: "bundle"), let assets = Bundle(url: url) else { return nil }
    return UIImage(named: name, in: assets, compatibleWith: nil)
  }
  private func configurePeer(_ view: MLNAnnotationView, peer: CarPlayGroupPeer) {
    guard let image = view.viewWithTag(1) as? UIImageView, let label = view.viewWithTag(2) as? UILabel else { return }
    image.image = motorcycleImage(peer.motorcycle) ?? appearance.marker(text: nil, symbol: "location.north.fill", fill: appearance.action, size: 28)
    image.transform = CGAffineTransform(rotationAngle: ((peer.heading ?? 0) - map.direction) * .pi / 180)
    image.alpha = peer.freshness == "fresh" ? 1 : 0.45
    let status = peer.freshness == "fresh" ? "" : peer.freshness == "stale" ? " · delayed" : " · offline"
    label.text = peer.name + status
    label.font = .systemFont(ofSize: 10, weight: .medium)
    label.textColor = .white; label.backgroundColor = appearance.surface
    label.textAlignment = .center; label.layer.cornerRadius = 3; label.clipsToBounds = true
    let width = min(140, label.intrinsicContentSize.width + 10)
    label.frame = CGRect(x: 14 - width / 2, y: 30, width: width, height: 16)
    view.accessibilityLabel = peer.name + (status.isEmpty ? ", live location" : status)
  }
  func showGroup(_ peers: [CarPlayGroupPeer]) {
    loadViewIfNeeded()
    let ids = Set(peers.map(\.id))
    for id in Array(groupMarkers.keys) where !ids.contains(id) {
      if let marker = groupMarkers.removeValue(forKey: id) { map.removeAnnotation(marker) }
    }
    for peer in peers {
      if let marker = groupMarkers[peer.id] {
        guard marker.peer != peer else { continue }
        marker.peer = peer; marker.coordinate = peer.point.coordinate
        if let view = map.view(for: marker) { configurePeer(view, peer: peer) }
      } else {
        let marker = CarPlayGroupMarker(peer)
        groupMarkers[peer.id] = marker; map.addAnnotation(marker)
      }
    }
    // Never move the camera or interrupt route guidance for a peer update.
  }

  func setStyle(_ json: String?) {
    guard let json = Self.validStyle(json), json != currentStyleJSON else { return }
    currentStyleJSON = json
    map.styleJSON = json
  }
  func show(_ route: CarPlayRoute?, color: UIColor) {
    loadViewIfNeeded()
    self.route = route
    if route == nil { overview = false }
    manuallyPanned = false
    tint = color
    if let route {
      var points = route.route.map(\.coordinate)
      polyline = MLNPolyline(coordinates: &points, count: UInt(points.count))
    } else { polyline = nil }
    updateRouteLayers()
    updateMarkers()
    frameRoute(animated: false)
  }
  private func updateRouteLayers() {
    guard let style = map.style else { return }
    if let source = style.source(withIdentifier: "bendbound-route") as? MLNShapeSource {
      source.shape = polyline
    } else {
      let source = MLNShapeSource(identifier: "bendbound-route", shape: polyline, options: nil)
      style.addSource(source)
      // Match RideMap.tsx: a white 9pt outline and the chosen 6pt route colour.
      for (id, width, color) in [("bendbound-route-outline", 9.0, UIColor.white), ("bendbound-route-line", 6.0, tint)] {
        let line = MLNLineStyleLayer(identifier: id, source: source)
        line.lineColor = NSExpression(forConstantValue: color)
        line.lineWidth = NSExpression(forConstantValue: width)
        line.lineCap = NSExpression(forConstantValue: "round")
        line.lineJoin = NSExpression(forConstantValue: "round")
        style.addLayer(line)
      }
    }
    (style.layer(withIdentifier: "bendbound-route-line") as? MLNLineStyleLayer)?.lineColor = NSExpression(forConstantValue: tint)
  }
  nonisolated func mapView(_ mapView: MLNMapView, didFinishLoading style: MLNStyle) {
    Task { @MainActor [weak self] in
      self?.updateRouteLayers()
      self?.frameRoute(animated: false)
    }
  }
  func frameRoute(animated: Bool) {
    guard !manuallyPanned, isViewLoaded, view.bounds.width > 0 else { return }
    let visible = view.bounds.inset(by: view.safeAreaInsets).inset(by: UIEdgeInsets(top: 24, left: 28, bottom: 28, right: 28))
    var content: MKMapRect
    if overview, let polyline {
      let bounds = polyline.overlayBounds
      let northwest = MKMapPoint(CLLocationCoordinate2D(latitude: bounds.ne.latitude, longitude: bounds.sw.longitude))
      let southeast = MKMapPoint(CLLocationCoordinate2D(latitude: bounds.sw.latitude, longitude: bounds.ne.longitude))
      content = MKMapRect(x: northwest.x, y: northwest.y, width: southeast.x - northwest.x, height: southeast.y - northwest.y)
    } else if let position {
      let point = MKMapPoint(position.coordinate)
      let metres = max(450, max(0, position.speed) * 45)
      let height = metres * MKMapPointsPerMeterAtLatitude(position.coordinate.latitude)
      let width = height * visible.width / max(1, visible.height)
      content = MKMapRect(x: point.x - width / 2, y: point.y - height * 0.65, width: width, height: height)
    } else { return }
    guard let camera = carPlayCameraRect(
      content: CGRect(x: content.minX, y: content.minY, width: content.width, height: content.height),
      bounds: view.bounds, visible: visible
    ) else { return }
    let sw = MKMapPoint(x: camera.minX, y: camera.maxY).coordinate
    let ne = MKMapPoint(x: camera.maxX, y: camera.minY).coordinate
    // Calculate scale facing north so turning never changes the follow zoom.
    let reference = map.camera
    reference.heading = 0
    reference.pitch = 0
    let target = map.camera(reference, fitting: MLNCoordinateBounds(sw: sw, ne: ne), edgePadding: .zero)
    if !(overview && polyline != nil), let position {
      // Rotate the screen-space framing offset too, keeping the motorcycle in
      // the unobscured lower part of the display whichever way we are riding.
      let point = MKMapPoint(position.coordinate)
      let center = carPlayRotatedCameraCenter(
        CGPoint(x: camera.midX, y: camera.midY),
        around: CGPoint(x: point.x, y: point.y), heading: travelHeading
      )
      target.centerCoordinate = MKMapPoint(x: center.x, y: center.y).coordinate
      target.heading = travelHeading
    }
    map.setCamera(target, animated: animated)
  }
  func update(_ location: CLLocation) {
    position = location
    travelHeading = carPlayTravelHeading(course: location.course, speed: location.speed, previous: travelHeading)
    if isViewLoaded {
      if rider == nil {
        let marker = CarPlayMapMarker(coordinate: location.coordinate, text: nil, symbol: nil, kind: .rider)
        marker.title = "Your motorcycle"
        rider = marker
        map.addAnnotation(marker)
      } else { rider?.coordinate = location.coordinate }
      if let rider, let markerView = map.view(for: rider), let image = markerView.subviews.first {
        image.transform = CGAffineTransform(rotationAngle: (travelHeading - map.direction) * .pi / 180)
      }
    }
    if !overview || route == nil { frameRoute(animated: true) }
  }
  nonisolated func mapViewRegionIsChanging(_ mapView: MLNMapView) {
    MainActor.assumeIsolated { updateMarkerHeadings() }
  }
  nonisolated func mapView(_ mapView: MLNMapView, regionDidChangeAnimated animated: Bool) {
    MainActor.assumeIsolated { updateMarkerHeadings() }
  }
  private func updateMarkerHeadings() {
    if let rider, let image = map.view(for: rider)?.subviews.first {
      image.transform = CGAffineTransform(rotationAngle: (travelHeading - map.direction) * .pi / 180)
    }
    for marker in groupMarkers.values {
      if let image = map.view(for: marker)?.viewWithTag(1) {
        image.transform = CGAffineTransform(rotationAngle: ((marker.peer.heading ?? 0) - map.direction) * .pi / 180)
      }
    }
  }
  func recenter() {
    manuallyPanned = false
    overview = false
    frameRoute(animated: true)
  }
  func showOverview() {
    manuallyPanned = false
    overview = true
    frameRoute(animated: true)
  }
  func beginPan() {
    // CarPlay delivers touch gestures through CPMapTemplate, rather than letting
    // the map view intercept touches. Keep this camera until explicit recenter.
    manuallyPanned = true
    lastPan = .zero
  }
  private func move(_ delta: CGPoint) {
    let center = CGPoint(x: map.bounds.midX - delta.x, y: map.bounds.midY - delta.y)
    map.setCenter(map.convert(center, toCoordinateFrom: map), animated: false)
  }
  func endPan() { lastPan = .zero }
  func panGesture(_ translation: CGPoint) {
    manuallyPanned = true
    move(CGPoint(x: translation.x - lastPan.x, y: translation.y - lastPan.y))
    lastPan = translation
  }

}

// Geographic map content only; commands remain in the CarPlay template layer.
private final class CarPlayMapMarker: MLNPointAnnotation {
  enum Kind { case start, stop, rider }
  let text: String?
  let symbol: String?
  let kind: Kind
  init(coordinate: CLLocationCoordinate2D, text: String?, symbol: String?, kind: Kind) {
    self.text = text; self.symbol = symbol; self.kind = kind
    super.init()
    self.coordinate = coordinate
  }
  required init?(coder: NSCoder) { nil }
}

private final class CarPlayGroupMarker: MLNPointAnnotation {
  var peer: CarPlayGroupPeer
  init(_ peer: CarPlayGroupPeer) { self.peer = peer; super.init(); coordinate = peer.point.coordinate; title = peer.name }
  required init?(coder: NSCoder) { nil }
}
