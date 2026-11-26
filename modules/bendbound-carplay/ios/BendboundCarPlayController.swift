import UIKit
import CarPlay
import MapKit
import CoreLocation
import AVFoundation

@MainActor
public final class BendboundCarPlayController: NSObject, CPSearchTemplateDelegate, CPMapTemplateDelegate, CLLocationManagerDelegate, AVSpeechSynthesizerDelegate {
  public static let shared = BendboundCarPlayController()
  public var phoneRoot: UIView?
  private weak var window: CPWindow?
  private var interface: CPInterfaceController?
  private var template: CPMapTemplate?
  private var map: CarPlayMapController?
  private var dashboardMap: CarPlayMapController?
  private weak var dashboardWindow: UIWindow?
  private var session: CPNavigationSession?
  private let locationManager = CLLocationManager()
  private let speech = AVSpeechSynthesizer()
  private var library = CarPlayLibrary(routes: [], voice: true, color: "#ec3347")
  private var active: CarPlayRoute?
  private var paused = false
  private var recording = false
  private var revision = 0
  private var command = "none"
  private var pendingActions = CarPlayCommandQueue<[String: Any]>()
  private var shownTurns: [Int] = []
  private var distances: [Double] = []
  private var progress: CarPlayProgress?
  private var turns: [(Int, CPManeuver)] = []
  private var spoken = Set<String>()
  private var offRoute = false
  private var lostGPS = false
  private var guidancePaused = false
  private var registeredManeuvers = Set<ObjectIdentifier>()
  private var fallbackArrival: CPManeuver?
  private var freshnessTimer: Timer?
  private var lastFix: CLLocation?
  private var arrived = false
  private var searchTemplate: CPSearchTemplate?
  private var searchItems: [CPListItem] = []
  private var submitSearchWhenReady = false
  private var searchDebounce: Task<Void, Never>?
  private var searchCompletion: (([CPListItem]) -> Void)?
  private var work: CarPlayWork?
  private var workCompletion: ((CarPlayWorkResult?) -> Void)?
  private var workTimeout: Task<Void, Never>?
  private var workTask: Task<Void, Never>?
  private var workBackgroundTask: UIBackgroundTaskIdentifier = .invalid
  private let searchClient = CarPlaySearchClient.bundled()
  private var searchedRoute: CarPlayRoute?
  private var templateTransitionRevision = 0
  private var pendingActivationId: String?
  private var groupFence = CarPlayGroupFence()
  private var groupEpoch = 0
  private var groupAccess: CarPlayGroupAccess?
  private var groupSnapshot: CarPlayGroupSnapshot?
  private var groupClock: CarPlayGroupClock?
  private let groupReader = CarPlayGroupReader()
  private var groupTask: Task<Void, Never>?
  private var groupBackgroundTask: UIBackgroundTaskIdentifier = .invalid
  private var nextGroupRead = 0.0
  private var lastGroupAccessRequest = -Double.infinity


  private override init() {
    super.init()
    locationManager.delegate = self
    locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    locationManager.activityType = .automotiveNavigation
    locationManager.distanceFilter = kCLDistanceFilterNone
    speech.delegate = self
    if let data = UserDefaults.standard.data(forKey: "bendbound-carplay-library-v1"),
       let saved = try? JSONDecoder().decode(CarPlayLibrary.self, from: data) {
      library = saved
      library.routes = saved.routes.filter(\.valid)
    }
  }

  func setLibrary(_ json: String) throws {
    let decoded = try JSONDecoder().decode(CarPlayLibrary.self, from: Data(json.utf8))
    var filtered = decoded
    filtered.routes = decoded.routes.filter(\.valid)
    let styleChanged = library.mapStyleJSON != filtered.mapStyleJSON
    let routesChanged = library.routes.map(\.id) != filtered.routes.map(\.id)
    let appearanceChanged = library.appearance != filtered.appearance
    let changed = library.color != filtered.color
    library = filtered
    applyAppearance()
    if styleChanged { map?.setStyle(filtered.mapStyleJSON); dashboardMap?.setStyle(filtered.mapStyleJSON) }
    UserDefaults.standard.set(try JSONEncoder().encode(filtered), forKey: "bendbound-carplay-library-v1")
    if changed, let map { map.show(map.route, color: routeColor) }
    if changed { dashboardMap?.show(active, color: routeColor) }
    if routesChanged || changed || appearanceChanged, let list = interface?.topTemplate as? CPListTemplate, list.userInfo as? String == "bendbound-routes" {
      list.updateSections([CPListSection(items: routeItems())])
    }
    updateButtons()
  }

  private func currentState() -> [String: Any] {
    var value: [String: Any] = ["connected": interface != nil, "revision": revision, "command": command, "paused": paused, "voice": library.voice]
    if let active, let data = try? JSONEncoder().encode(active), let route = try? JSONSerialization.jsonObject(with: data) { value["route"] = route }
    return value
  }
  func stateJSON() -> String {
    var value = pendingActions.first ?? currentState()
    value["connected"] = interface != nil
    if let id = groupFence.connectionId { value["groupConnectionId"] = id }
    value["groupRevision"] = groupFence.revision
    // Search/routing is native; never dispatch a duplicate request to phone JS.
    return (try? String(data: JSONSerialization.data(withJSONObject: value), encoding: .utf8)) ?? "{}"
  }

  func syncPhone(_ json: String, revision expected: Int) throws {
    pendingActions.acknowledge(expected)
    guard expected == revision else { return } // A car action beats an in-flight phone snapshot.
    let ride = try JSONDecoder().decode(CarPlayPhoneRide.self, from: Data(json.utf8))
    recording = ride.recording
    if let route = ride.route, route.valid {
      if active?.id != route.id { activate(route, notifyPhone: false) }
      setPaused(ride.paused, notifyPhone: false)
    } else if active != nil { stop(notifyPhone: false) }
    command = "none"
    updateButtons()
  }

  public func connect(_ interface: CPInterfaceController, window: CPWindow) {
    self.interface = interface
    self.window = window
    groupFence = .init(connectionId: UUID().uuidString)
    lastGroupAccessRequest = -Double.infinity
    let controller = CarPlayMapController(styleJSON: library.mapStyleJSON)
    map = controller
    controller.overview = false
    window.rootViewController = controller
    let mapTemplate = CPMapTemplate()
    mapTemplate.mapDelegate = self
    // Keep Search/End reachable even while guidance is waiting for a GPS fix.
    mapTemplate.automaticallyHidesNavigationBar = false
    mapTemplate.hidesButtonsWithNavigationBar = false
    template = mapTemplate
    applyAppearance()
    updateButtons()
    interface.setRootTemplate(mapTemplate, animated: false) { [weak self] success, _ in
      guard let self, success else { return }
      if let active = self.active { self.activate(active, notifyPhone: false) }

    }
    NotificationCenter.default.post(name: Notification.Name("BendboundCarPlayStateChanged"), object: nil)
    startLocation()
    freshnessTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.checkFreshness(); self?.updateGroup() }
    }
  }

  public func connectDashboard(window: UIWindow) {
    dashboardWindow = window
    let controller = CarPlayMapController(styleJSON: library.mapStyleJSON)
    dashboardMap = controller
    window.rootViewController = controller
    controller.applyAppearance(appearance, motorcycle: library.motorcycle ?? "adventure")
    controller.show(active, color: routeColor)
    if let lastFix { controller.update(lastFix) }
    startLocation()
  }

  public func disconnectDashboard(window: UIWindow) {
    guard dashboardWindow === window else { return }
    window.rootViewController = nil
    dashboardMap = nil
    dashboardWindow = nil
    if interface == nil { locationManager.stopUpdatingLocation() }
  }

  public func disconnect() {
    groupFence.connectionId = nil
    clearGroup()
    templateTransitionRevision += 1; pendingActivationId = nil
    searchDebounce?.cancel(); searchDebounce = nil
    searchCompletion?([]); searchCompletion = nil
    cancelWork()
    searchTemplate = nil; searchItems = []; searchedRoute = nil
    freshnessTimer?.invalidate()
    freshnessTimer = nil
    speech.stopSpeaking(at: .immediate)
    if dashboardMap == nil { locationManager.stopUpdatingLocation() }
    session = nil
    template = nil
    interface = nil
    window = nil
    map = nil
    NotificationCenter.default.post(name: Notification.Name("BendboundCarPlayStateChanged"), object: nil)
    // The shared phone recorder owns the ride. Disconnecting never ends it.
  }

  // Read-only group display. Credentials arrive from the phone's existing
  // account manager; this layer never requests permission or changes consent.
  func syncGroup(_ json: String) throws {
    let envelope = try JSONDecoder().decode(CarPlayGroupEnvelope.self, from: Data(json.utf8))
    guard interface != nil, groupFence.accept(envelope) else { return }
    guard let access = envelope.access, access.valid else { clearGroup(); return }
    guard access != groupAccess else { return }
    let sameScope = groupAccess?.ownId == access.ownId && groupAccess?.roomId == access.roomId
      && groupAccess?.endpoint == access.endpoint && groupAccess?.sessionEndpoint == access.sessionEndpoint
    let sameRoster = sameScope && groupAccess?.roomRevision == access.roomRevision
    groupEpoch += 1; cancelGroupRead()
    if !sameScope { groupClock = nil }
    if !sameRoster { groupSnapshot = nil; map?.showGroup([]) }
    groupAccess = access; nextGroupRead = 0
    updateGroup()
  }

  private func cancelGroupRead() {
    groupTask?.cancel(); groupTask = nil
    if groupBackgroundTask != .invalid {
      UIApplication.shared.endBackgroundTask(groupBackgroundTask)
      groupBackgroundTask = .invalid
    }
  }

  private func clearGroup() {
    groupEpoch += 1; cancelGroupRead()
    groupAccess = nil; groupSnapshot = nil; groupClock = nil
    map?.showGroup([])
  }

  private func updateGroup() {
    guard interface != nil, let access = groupAccess else { return }
    let reading = CarPlayGroupReading.now
    let expiryNow = groupClock?.bounds(reading)?.latest ?? reading.wall
    guard (access.tokenExpiry ?? 0) > expiryNow else {
      clearGroup()
      NotificationCenter.default.post(name: Notification.Name("BendboundCarPlayStateChanged"), object: nil)
      return
    }
    map?.showGroup(groupSnapshot?.peers(ownId: access.ownId, clock: groupClock, now: reading) ?? [])
    // A native timer also asks the phone manager to refresh its short-lived
    // access while the phone screen is closed. No refresh token crosses bridge.
    if reading.monotonic - lastGroupAccessRequest >= 30000 {
      lastGroupAccessRequest = reading.monotonic
      NotificationCenter.default.post(name: Notification.Name("BendboundCarPlayStateChanged"), object: nil)
    }
    guard groupTask == nil, reading.monotonic >= nextGroupRead else { return }
    nextGroupRead = reading.monotonic + 5000
    let expected = groupEpoch
    groupBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "CarPlay group read") { [weak self] in
      guard let self, self.groupEpoch == expected else { return }
      self.cancelGroupRead(); self.groupSnapshot = nil; self.map?.showGroup([])
    }
    groupTask = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let result = try await self.groupReader.read(access, clock: self.groupClock)
        guard !Task.isCancelled, self.groupEpoch == expected else { return }
        self.groupSnapshot = result.snapshot; self.groupClock = result.clock
        self.map?.showGroup(result.snapshot.peers(ownId: access.ownId, clock: result.clock, now: .now))
      } catch {
        guard !Task.isCancelled, self.groupEpoch == expected else { return }
        // Network failures age the last point honestly. Permission, membership,
        // expiry and malformed replies clear every point immediately.
        if (error as? CarPlayGroupFailure) == .denied {
          self.clearGroup()
          NotificationCenter.default.post(name: Notification.Name("BendboundCarPlayStateChanged"), object: nil)
          return
        }
        if error is DecodingError || (error as? CarPlayGroupFailure) == .invalid {
          self.groupSnapshot = nil; self.groupClock = nil; self.map?.showGroup([])
        }
      }
      if self.groupEpoch == expected { self.cancelGroupRead() }
    }
  }

  private var appearance: CarPlayAppearance { CarPlayAppearance(library.appearance) }

  private func applyAppearance() {
    // Public template styling hooks only. The map and its annotations are ours;
    // CarPlay retains the interactive layer and adapts it to the vehicle.
    window?.tintColor = appearance.action
    map?.applyAppearance(appearance, motorcycle: library.motorcycle ?? "adventure")
    dashboardMap?.applyAppearance(appearance, motorcycle: library.motorcycle ?? "adventure")
    template?.guidanceBackgroundColor = appearance.surface
    template?.tripEstimateStyle = .dark
  }

  private var routeColor: UIColor {
    let number = UInt32(library.color.dropFirst(), radix: 16) ?? 0xec3347
    return UIColor(red: CGFloat((number >> 16) & 255) / 255, green: CGFloat((number >> 8) & 255) / 255, blue: CGFloat(number & 255) / 255, alpha: 1)
  }
  private func change(_ action: String) {
    revision += 1; command = action; pendingActions.append(currentState(), revision: revision)
    NotificationCenter.default.post(name: Notification.Name("BendboundCarPlayStateChanged"), object: nil)
  }

  private func updateButtons() {
    guard let template else { return }
    let search = CPBarButton(title: "Search") { [weak self] _ in self?.showSearch() }
    let routes = CPBarButton(title: "Routes") { [weak self] _ in self?.showRoutes() }
    let mute = CPBarButton(image: UIImage(systemName: library.voice ? "speaker.wave.2" : "speaker.slash") ?? UIImage()) { [weak self] _ in
      guard let self else { return }
      self.library.voice.toggle()
      if !self.library.voice { self.speech.stopSpeaking(at: .immediate) }
      self.change("voice")
      self.updateButtons()
    }
    template.leadingNavigationBarButtons = [routes, search]
    if active != nil {
      let end = CPBarButton(title: "End") { [weak self] _ in self?.confirmEnd() }
      template.trailingNavigationBarButtons = [mute, end]
    } else { template.trailingNavigationBarButtons = [mute] }
    let recenter = CPMapButton { [weak self] _ in self?.map?.recenter() }
    recenter.image = UIImage(systemName: "location.fill")
    let overview = CPMapButton { [weak self] _ in self?.map?.showOverview() }
    overview.image = UIImage(systemName: "map")
    template.mapButtons = [recenter, overview]
    // Voice is a standard bar control; no custom tappable views under templates.
  }

  private func freshStart() -> CarPlayPoint? {
    guard let fix = lastFix, abs(fix.timestamp.timeIntervalSinceNow) < 10, fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 50 else { return nil }
    return .init(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude)
  }

  private func endWorkExecution() {
    workTimeout?.cancel(); workTimeout = nil
    workTask?.cancel(); workTask = nil
    if workBackgroundTask != .invalid {
      UIApplication.shared.endBackgroundTask(workBackgroundTask)
      workBackgroundTask = .invalid
    }
  }

  private func cancelWork() {
    endWorkExecution()
    work = nil
    let completion = workCompletion; workCompletion = nil
    completion?(nil)
  }

  private func finishWork(_ id: String, result: CarPlayWorkResult) {
    guard work?.id == id else { return } // Late results cannot replace a newer search.
    endWorkExecution(); work = nil
    let completion = workCompletion; workCompletion = nil
    completion?(result)
  }

  private func requestWork(_ request: CarPlayWork, completion: @escaping (CarPlayWorkResult?) -> Void) {
    cancelWork()
    work = request; workCompletion = completion
    // A bounded lease lets an in-flight user request finish when the phone locks
    // or the scene changes. No permanent background task or phone timer is used.
    workBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "CarPlay destination request") { [weak self] in
      self?.finishWork(request.id, result: .init(places: nil, route: nil, error: "The request was interrupted. Please try again."))
    }
    let profile = ["fast", "winding", "twisty"].contains(library.routingProfile ?? "") ? library.routingProfile! : "winding"
    let avoidMotorways = library.avoidMotorways ?? true
    workTask = Task { @MainActor [weak self] in
      guard let self else { return }
      do {
        let result = try await self.searchClient.execute(request, profile: profile, avoidMotorways: avoidMotorways)
        guard !Task.isCancelled else { return }
        self.finishWork(request.id, result: result)
      } catch {
        guard !Task.isCancelled else { return }
        self.finishWork(request.id, result: .init(places: nil, route: nil, error: error.localizedDescription))
      }
    }
    workTimeout = Task { @MainActor [weak self] in
      do { try await Task.sleep(nanoseconds: 35_000_000_000) } catch { return }
      self?.finishWork(request.id, result: .init(places: nil, route: nil, error: "The request took too long. Please try again."))
    }
  }

  func completeRequest(_ id: String, json: String) throws {
    // Compatibility with older JS bundles. Current searches run entirely native.
    guard work?.id == id else { return }
    finishWork(id, result: try JSONDecoder().decode(CarPlayWorkResult.self, from: Data(json.utf8)))
  }

  private func showSearch() {
    guard let interface else { return }
    guard active == nil, !recording else { showError("End your current ride before choosing a new destination."); return }
    guard freshStart() != nil else {
      startLocation()
      showError("Waiting for GPS. Allow location access on iPhone, then try Search again.")
      return
    }
    let search = CPSearchTemplate()
    search.delegate = self
    searchTemplate = search; searchItems = []; submitSearchWhenReady = false
    interface.pushTemplate(search, animated: true, completion: { _, _ in })
  }

  public func searchTemplate(_ searchTemplate: CPSearchTemplate, updatedSearchText searchText: String, completionHandler: @escaping ([CPListItem]) -> Void) {
    searchDebounce?.cancel()
    searchCompletion?([]); searchCompletion = nil
    cancelWork(); searchItems = []; submitSearchWhenReady = false
    let query = String(searchText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
    guard query.count >= 2, let center = freshStart() else { completionHandler([]); return }
    searchCompletion = completionHandler
    searchDebounce = Task { @MainActor [weak self, weak searchTemplate] in
      do { try await Task.sleep(nanoseconds: 400_000_000) } catch { return }
      guard let self, let searchTemplate, self.interface?.topTemplate === searchTemplate else {
        self?.searchCompletion?([]); self?.searchCompletion = nil
        return
      }
      self.searchCompletion = nil
      self.requestWork(.init(id: UUID().uuidString, kind: "search", center: center, query: query, destination: nil)) { [weak self, weak searchTemplate] result in
        guard let self, let searchTemplate, self.interface?.topTemplate === searchTemplate, let result else { completionHandler([]); return }
        let items: [CPListItem]
        if let error = result.error {
          let message = CPListItem(text: "Search unavailable", detailText: error); message.isEnabled = false
          items = [message]
        } else {
          items = (result.places ?? []).filter { $0.point.valid && !$0.name.isEmpty }.prefix(8).map { place in
            let item = CPListItem(text: place.name, detailText: place.address)
            item.userInfo = place
            item.handler = { [weak self] selected, done in
              guard let self, let item = selected as? CPListItem else { done(); return }
              self.selectSearchResult(item, completion: done)
            }
            return item
          }
        }
        self.searchItems = items
        completionHandler(items)
        if self.submitSearchWhenReady {
          self.submitSearchWhenReady = false
          self.showSearchResults()
        }
      }
    }
  }

  public func searchTemplate(_ searchTemplate: CPSearchTemplate, selectedResult item: CPListItem, completionHandler: @escaping () -> Void) {
    selectSearchResult(item, completion: completionHandler)
  }

  public func searchTemplateSearchButtonPressed(_ searchTemplate: CPSearchTemplate) {
    if searchCompletion != nil || work?.kind == "search" {
      submitSearchWhenReady = true
    } else if !searchItems.isEmpty { showSearchResults() }
  }

  private func showSearchResults() {
    guard let interface, interface.topTemplate === searchTemplate else { return }
    let list = CPListTemplate(title: "Search results", sections: [CPListSection(items: searchItems)])
    list.emptyViewTitleVariants = ["No places found"]
    list.emptyViewSubtitleVariants = ["Go back and try a different address or place."]
    interface.pushTemplate(list, animated: true, completion: { _, _ in })
  }

  private func selectSearchResult(_ item: CPListItem, completion: @escaping () -> Void) {
    guard let destination = item.userInfo as? CarPlayPlace, let center = freshStart(), active == nil, !recording else {
      completion(); showError("A fresh GPS fix and no active ride are needed to plan this route."); return
    }
    let origin = interface?.topTemplate
    requestWork(.init(id: UUID().uuidString, kind: "route", center: center, query: nil, destination: destination)) { [weak self, weak origin] result in
      guard let self, let origin, self.interface?.topTemplate === origin, let result else { completion(); return }
      completion()
      guard self.active == nil, !self.recording else { return }
      guard let route = result.route, route.valid else { self.showError(result.error ?? "No usable route was found. Try another destination."); return }
      self.searchedRoute = route
      self.preview(route)
    }
  }

  private func showRoutes() {
    guard let interface else { return }
    if recording { showError("Finish your current recording on iPhone before choosing a route."); return }
    let items = routeItems()
    let list = CPListTemplate(title: "Bendbound routes", sections: [CPListSection(items: items)])
    list.userInfo = "bendbound-routes"
    list.emptyViewTitleVariants = ["No routes ready"]
    list.emptyViewSubtitleVariants = ["Use Search, or save a route with turn instructions on iPhone."]
    interface.pushTemplate(list, animated: true, completion: { _, _ in })
  }

  private func routeItems() -> [CPListItem] {
    return library.routes.prefix(CPListTemplate.maximumItemCount).map { route in
      let item = CPListItem(text: route.title, detailText: "\(Int(route.distanceKm.rounded())) km · \(Int(route.durationMin.rounded())) min · \(route.profile.capitalized)", image: appearance.routeThumbnail(route, color: routeColor))
      item.handler = { [weak self] _, completion in
        self?.preview(route)
        completion()
      }
      return item
    }
  }

  private func trip(_ route: CarPlayRoute) -> CPTrip {
    let first = route.route[0].coordinate, last = route.route[route.route.count - 1].coordinate
    let origin = MKMapItem(placemark: MKPlacemark(coordinate: first)); origin.name = "Route start"
    let destination = MKMapItem(placemark: MKPlacemark(coordinate: last)); destination.name = route.title
    let choice = CPRouteChoice(summaryVariants: ["\(Int(route.durationMin.rounded())) min"], additionalInformationVariants: ["\(Int(route.distanceKm.rounded())) km"], selectionSummaryVariants: [route.title])
    choice.userInfo = route.id
    let trip = CPTrip(origin: origin, destination: destination, routeChoices: [choice])
    trip.userInfo = route.id
    return trip
  }

  private func returnToMap(completion: @escaping (Bool) -> Void) {
    guard let interface, let template, interface.rootTemplate === template else { completion(false); return }
    carPlayReturnToRoot(root: template as CPTemplate, top: interface.topTemplate, pop: { done in
      interface.popToRootTemplate(animated: false) { success, _ in done(success) }
    }) { [weak self, weak interface] success in
      guard let self, let interface, self.interface === interface else { completion(false); return }
      completion(success && interface.topTemplate === template)
    }
  }

  private func preview(_ route: CarPlayRoute) {
    guard interface != nil, template != nil else { return }
    if pendingActivationId != nil { return }
    if active != nil && active?.id != route.id { showError("End the current navigation before starting another route."); return }
    templateTransitionRevision += 1
    let revision = templateTransitionRevision
    returnToMap { [weak self] success in
      guard let self, self.templateTransitionRevision == revision else { return }
      guard success, let template = self.template else { self.showError("Could not open the route preview. Please try again."); return }
      self.map?.overview = true
      self.map?.show(route, color: self.routeColor)
      let trip = self.trip(route)
      template.showTripPreviews([trip], textConfiguration: CPTripPreviewTextConfiguration(startButtonTitle: "Start ride", additionalRoutesButtonTitle: "Routes", overviewButtonTitle: "Overview"))
      template.updateEstimates(CPTravelEstimates(distanceRemaining: Measurement(value: route.distanceKm, unit: .kilometers), timeRemaining: route.durationMin * 60), for: trip)
    }
  }

  public func mapTemplate(_ mapTemplate: CPMapTemplate, startedTrip trip: CPTrip, using routeChoice: CPRouteChoice) {
    guard let id = trip.userInfo as? String, let route = library.routes.first(where: { $0.id == id }) ?? (searchedRoute?.id == id ? searchedRoute : nil) else { return }
    let authorization = locationManager.authorizationStatus
    guard authorization == .authorizedAlways || authorization == .authorizedWhenInUse else {
      showError("Open Bendbound on iPhone and allow location access before starting navigation.")
      return
    }
    activate(route, notifyPhone: true)
  }

  private func activate(_ route: CarPlayRoute, notifyPhone: Bool) {
    // Keep the cached phone ride synchronized while no car display is attached.
    guard interface != nil else { beginNavigation(route, notifyPhone: notifyPhone); return }
    if pendingActivationId == route.id { return }
    pendingActivationId = route.id
    templateTransitionRevision += 1
    let revision = templateTransitionRevision
    returnToMap { [weak self] success in
      guard let self, self.templateTransitionRevision == revision else { return }
      self.pendingActivationId = nil
      guard success else { self.showError("Could not start navigation. Please try again."); return }
      self.beginNavigation(route, notifyPhone: notifyPhone)
    }
  }

  private func beginNavigation(_ route: CarPlayRoute, notifyPhone: Bool) {
    if active?.id == route.id, session != nil {
      setPaused(false, notifyPhone: false)
      if notifyPhone { change("start") }
      updateButtons()
      return
    }
    let changed = active?.id != route.id
    if changed {
      cancelWork()
      searchDebounce?.cancel(); searchDebounce = nil
      searchCompletion?([]); searchCompletion = nil
    }
    if changed { session?.cancelTrip(); session = nil; progress = nil; spoken.removeAll(); arrived = false; offRoute = false; lostGPS = false }
    active = route
    distances = route.distances
    paused = false
    map?.overview = false
    map?.show(route, color: routeColor)
    dashboardMap?.show(route, color: routeColor)
    template?.hideTripPreviews()
    turns = route.maneuvers.enumerated().filter { $0.element.type > 3 }.map { index, turn in
      let maneuver = CPManeuver()
      maneuver.instructionVariants = [turn.instruction]
      maneuver.symbolImage = UIImage(systemName: turn.symbol)
      maneuver.dashboardSymbolImage = maneuver.symbolImage
      maneuver.notificationSymbolImage = maneuver.symbolImage
      maneuver.dashboardInstructionVariants = [turn.instruction]
      maneuver.notificationInstructionVariants = [turn.instruction]
      let end = distances[turn.beginShapeIndex]
      maneuver.initialTravelEstimates = CPTravelEstimates(distanceRemaining: Measurement(value: end, unit: .meters), timeRemaining: carPlayTravelSeconds(route, distances: distances, from: 0, to: end))
      return (index, maneuver)
    }
    let arrival = CPManeuver()
    arrival.instructionVariants = ["Arrive at \(route.title)"]
    arrival.symbolImage = UIImage(systemName: "flag.checkered")
    arrival.initialTravelEstimates = CPTravelEstimates(distanceRemaining: Measurement(value: distances.last ?? 0, unit: .meters), timeRemaining: route.durationMin * 60)
    fallbackArrival = arrival
    if let template, session == nil {
      let created = template.startNavigationSession(for: trip(route))
      session = created; shownTurns = []; registeredManeuvers = []
      register(turns.map(\.1), in: created)
      created.upcomingManeuvers = Array(turns.prefix(2).map(\.1))
      guidancePaused = false
      if lastFix == nil || abs(lastFix!.timestamp.timeIntervalSinceNow) >= 10 {
        created.pauseTrip(for: .loading, description: "Acquiring GPS")
        guidancePaused = true
      }
    }
    if notifyPhone { change("start") }
    updateButtons()
    if interface != nil { startLocation() }
    if let lastFix { updateGuidance(lastFix) }
  }

  private func setPaused(_ value: Bool, notifyPhone: Bool) {
    guard paused != value else { return }
    paused = value
    if value {
      if !guidancePaused { session?.pauseTrip(for: .loading, description: "Navigation paused") }
      guidancePaused = true; speech.stopSpeaking(at: .immediate)
    }
    else {
      lostGPS = false
      if let lastFix { updateGuidance(lastFix) }
      checkFreshness()
    }
    if notifyPhone { change(value ? "pause" : "resume") }
    updateButtons()
  }

  private func confirmEnd() {
    let keep = CPAlertAction(title: "Continue", style: .cancel) { [weak self] _ in self?.interface?.dismissTemplate(animated: true, completion: { _, _ in }) }
    let end = CPAlertAction(title: "Save ride", style: .default) { [weak self] _ in
      self?.interface?.dismissTemplate(animated: true, completion: { _, _ in })
      self?.stop(notifyPhone: true)
    }
    let discard = CPAlertAction(title: "Discard", style: .destructive) { [weak self] _ in
      self?.interface?.dismissTemplate(animated: true, completion: { _, _ in })
      self?.stop(notifyPhone: true, discard: true)
    }
    interface?.presentTemplate(CPAlertTemplate(titleVariants: ["End this navigation?"], actions: [end, discard, keep]), animated: true, completion: { _, _ in })
  }

  private func stop(notifyPhone: Bool, discard: Bool = false) {
    templateTransitionRevision += 1; pendingActivationId = nil
    session?.finishTrip(); session = nil
    active = nil; progress = nil; turns = []; arrived = false
    fallbackArrival = nil; registeredManeuvers = []; guidancePaused = false
    speech.stopSpeaking(at: .immediate)
    map?.show(nil, color: routeColor)
    dashboardMap?.show(nil, color: routeColor)
    if notifyPhone { change(discard ? "discard" : "end") }
    updateButtons()
  }

  func showError(_ message: String) {
    guard let interface, interface.presentedTemplate == nil else { return }
    let action = CPAlertAction(title: "OK", style: .default) { [weak self] _ in self?.interface?.dismissTemplate(animated: true, completion: { _, _ in }) }
    interface.presentTemplate(CPAlertTemplate(titleVariants: [message], actions: [action]), animated: true, completion: { _, _ in })
  }

  private func startLocation() {
    guard [.authorizedAlways, .authorizedWhenInUse].contains(locationManager.authorizationStatus) else { return }
    locationManager.allowsBackgroundLocationUpdates = locationManager.authorizationStatus == .authorizedAlways
    locationManager.startUpdatingLocation()
  }
  nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    Task { @MainActor [weak self] in if let self, self.interface != nil || self.dashboardMap != nil { self.startLocation() } }
  }
  nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    Task { @MainActor [weak self] in self?.receive(locations) }
  }
  private func receive(_ locations: [CLLocation]) {
    guard let fix = locations.last, CLLocationCoordinate2DIsValid(fix.coordinate), fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 50,
          abs(fix.timestamp.timeIntervalSinceNow) < 10 else { return }
    lastFix = fix
    map?.update(fix)
    dashboardMap?.update(fix)
    updateGuidance(fix)
  }
  nonisolated public func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    Task { @MainActor [weak self] in self?.checkFreshness(); self?.updateGroup() }
  }
  private func checkFreshness() {
    guard active != nil, !paused, !arrived, let session else { return }
    if lastFix == nil || abs(lastFix!.timestamp.timeIntervalSinceNow) > 10 {
      guard !lostGPS else { return }
      lostGPS = true
      if !guidancePaused { session.pauseTrip(for: .loading, description: "Waiting for GPS") }
      guidancePaused = true
      speech.stopSpeaking(at: .immediate)
    }
  }

  private func register(_ maneuvers: [CPManeuver], in session: CPNavigationSession) {
    let new = maneuvers.filter { registeredManeuvers.insert(ObjectIdentifier($0)).inserted }
    if #available(iOS 17.4, *), !new.isEmpty { session.add(new) }
  }

  private func updateGuidance(_ fix: CLLocation) {
    guard let route = active, var session = self.session, !paused, !arrived, abs(fix.timestamp.timeIntervalSinceNow) < 10 else { return }
    let next = carPlayProgress(route, distances: distances, location: fix.coordinate, hint: progress?.index)
    if next.offRouteMetres > 150 {
      if !guidancePaused {
        session.pauseTrip(for: .loading, description: "Off route — return when safe")
      }
      guidancePaused = true
      if !offRoute { say("You are off route. Return to the highlighted route when it is safe.") }
      offRoute = true
      return
    }
    offRoute = false; lostGPS = false; progress = next
    let remaining = max(0, distances.last! - next.metres)
    let remainingTime = carPlayTravelSeconds(route, distances: distances, from: next.metres, to: distances.last!)
    let upcoming = turns.filter { distances[route.maneuvers[$0.0].beginShapeIndex] >= next.metres - 8 || (route.maneuvers[$0.0].isArrival && route.maneuvers[$0.0].beginShapeIndex >= route.route.count - 2) }.prefix(2)
    // Imported routes without an explicit terminal maneuver still expose arrival.
    var maneuvers = upcoming.map(\.1)
    if maneuvers.isEmpty {
      if let arrival = fallbackArrival { maneuvers = [arrival] }
    }
    let indices = upcoming.map(\.0)
    for (index, maneuver) in upcoming {
      let turn = route.maneuvers[index]
      let metres = max(0, distances[turn.beginShapeIndex] - next.metres)
      let seconds = carPlayTravelSeconds(route, distances: distances, from: next.metres, to: distances[turn.beginShapeIndex])
      let estimate = CPTravelEstimates(distanceRemaining: Measurement(value: metres, unit: .meters), timeRemaining: seconds)
      maneuver.initialTravelEstimates = estimate
      session.updateEstimates(estimate, for: maneuver)
    }
    let journey = CPTravelEstimates(distanceRemaining: Measurement(value: remaining, unit: .meters), timeRemaining: remainingTime)
    if guidancePaused, let template {
      let trip = session.trip
      session.cancelTrip()
      session = template.startNavigationSession(for: trip)
      self.session = session
      registeredManeuvers = []; shownTurns = []
      register(turns.map(\.1), in: session)
      guidancePaused = false
    }
    if let arrival = fallbackArrival { arrival.initialTravelEstimates = journey }
    register(maneuvers, in: session)
    if shownTurns != indices || session.upcomingManeuvers.isEmpty {
      session.upcomingManeuvers = maneuvers
      shownTurns = indices
    }
    template?.updateEstimates(journey, for: session.trip)
    if let (index, _) = upcoming.first {
      let turn = route.maneuvers[index]
      let metres = max(0, distances[turn.beginShapeIndex] - next.metres)
      let stage = metres < 40 ? 2 : metres < 300 ? 1 : 0
      let key = "\(route.id):\(index):\(stage)"
      if stage > 0 && !spoken.contains(key) {
        spoken.insert(key)
        say(stage == 2 ? (turn.spokenInstruction ?? turn.instruction) : "In \(Int((metres / 50).rounded()) * 50) metres. \(turn.spokenInstruction ?? turn.instruction)")
      }
    }
    let destination = route.route.last!.coordinate
    let toDestination = fix.distance(from: CLLocation(latitude: destination.latitude, longitude: destination.longitude))
    if remaining < 25 && toDestination < 40 {
      arrived = true
      say("You have arrived at \(route.title).")
      session.finishTrip()
      // Keep the recorder available until the rider explicitly ends/saves it.
      showError("You have arrived. End navigation to save your ride.")
    }
  }

  private func say(_ text: String) {
    guard interface != nil, library.voice, !paused, !speech.isSpeaking else { return }
    do {
      try AVAudioSession.sharedInstance().setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
      try AVAudioSession.sharedInstance().setActive(true)
      let utterance = AVSpeechUtterance(string: text)
      utterance.voice = AVSpeechSynthesisVoice(language: "en-GB")
      speech.speak(utterance)
    } catch { /* Visual guidance remains available if the audio route fails. */ }
  }
  nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  nonisolated public func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  public func mapTemplateDidBeginPanGesture(_ mapTemplate: CPMapTemplate) { map?.beginPan() }
  public func mapTemplate(_ mapTemplate: CPMapTemplate, didEndPanGestureWithVelocity velocity: CGPoint) { map?.endPan() }
  public func mapTemplateDidCancelNavigation(_ mapTemplate: CPMapTemplate) { stop(notifyPhone: true) }
  public func mapTemplate(_ mapTemplate: CPMapTemplate, didUpdatePanGestureWithTranslation translation: CGPoint, velocity: CGPoint) {
    map?.panGesture(translation)
  }
}
