import CoreLocation
import Foundation
import MWDATCore
import MWDATDisplay
import MWDATInputs
import MWDATMotion
import Observation
import UIKit

struct GlassesSnapshot {
  var isFlying: Bool
  var climbRate: Double
  var altitude: Double
  var groundSpeedKmh: Double
  var flightElapsed: TimeInterval
  var gpsAccuracy: Double?
  var barometerAvailable: Bool
  var summary: FlightSummary?
  var glideRatio: Double?
  var heightAboveTakeoff: Double
  var windSpeedKmh: Double?
  var windFromDeg: Double?
  var distanceKm: Double
  var coordinate: CLLocationCoordinate2D?
  var courseDeg: Double?
  var takeoffCoordinate: CLLocationCoordinate2D?
  var track: [CLLocationCoordinate2D]
  var gpsAltitude: Double?
  var gForce: Double
  var maxClimb: Double
  var maxSink: Double
  /// Climb-rate samples (m/s) for the lens sparkline, oldest first.
  var climbHistory: [Double]
  /// Barometric-altitude samples (m) for the switchable lens curve.
  var altitudeHistory: [Double]
}

@Observable
@MainActor
final class GlassesModel {
  private(set) var isRegistered: Bool = false
  private(set) var deviceReady: Bool = false
  private(set) var deviceSummary: String = "No device"
  private(set) var donStateText: String = "—"
  private(set) var hasActiveDevice: Bool = false
  private(set) var displayConnected: Bool = false
  private(set) var requiresDATAppUpdate: Bool = false
  /// True once the app has been registered for >~10 s with still no
  /// device discovered — the stale-registration trap (see FIX-v1.2.2.md).
  private(set) var noDeviceWarning: Bool = false
  private(set) var isResettingConnection: Bool = false
  var errorMessage: String?

  var snapshotProvider: (() -> GlassesSnapshot)?
  var onStartFlight: (() -> Void)?
  var onStopFlight: (() -> Void)?
  var onCalibrate: (() -> Void)?
  var onDismissSummary: (() -> Void)?

  /// Lens screen: 0 = instruments, 1 = data, 2 = map (v1.3.0 three-screen
  /// layout per the approved V4). Switched by swiping when the
  /// experimental Inputs capability is attached
  /// (see attachInputs).
  private(set) var lensScreen: Int = 0
  func showMap() { lensScreen = 2; lastRenderedScreenKey = "" }
  func showData() { lensScreen = 1; lastRenderedScreenKey = "" }
  func showInstruments() { lensScreen = 0; lastRenderedScreenKey = "" }
  func nextScreen() {
    lensScreen = (lensScreen + 1) % 3
    lastRenderedScreenKey = ""
  }
  func previousScreen() {
    lensScreen = (lensScreen + 2) % 3
    lastRenderedScreenKey = ""
  }

  /// Screen-1 curve toggle: false = climb-rate curve, true = altitude
  /// history (v1.5.1, per the finalized preview's switchable curve).
  private(set) var lensShowsAltitudeCurve: Bool = false
  func toggleLensCurve() {
    lensShowsAltitudeCurve.toggle()
    lastRenderedScreenKey = ""
  }

  /// Glasses battery level (%), read from the DAT device in
  /// refreshDeviceState. nil while the device reports 0 / nothing —
  /// 0 means "not known yet", never a real reading (the official
  /// sample maps it out the same way). Screen 2 shows the number
  /// only, per the finalized preview.
  private(set) var batteryLevel: Int?

  /// Heading the wearer faces, degrees clockwise from magnetic
  /// north, from the glasses' own Motion stream (v1.5.1). nil until
  /// the Motion capability delivers usable samples — the map then
  /// falls back to GPS course / north-up.
  private(set) var glassesHeadingDeg: Double?

  /// Phone UI language; the lens screens follow it. Set from
  /// LynxVarioApp out of VarioSettings.
  var languageProvider: (() -> AppLanguage)?
  var language: AppLanguage { languageProvider?() ?? .zh }
  func tx(_ zh: String, _ en: String) -> String { language == .en ? en : zh }

  @ObservationIgnored private let hudMap = LensVectorCache()
  @ObservationIgnored private var headingLastSeen: Date?
  /// Only called by the simulator target; production never ships a demo region.
  func seedHUDMapForPreview(_ tile: LensVectorTile) { hudMap.seedForPreview(tile); lastRenderedScreenKey = "" }

  @ObservationIgnored private let wearables: WearablesInterface
  @ObservationIgnored private var registrationState: RegistrationState
  @ObservationIgnored private var session: DeviceSession?
  @ObservationIgnored private var display: Display?
  @ObservationIgnored private var displayStateTask: Task<Void, Never>?
  @ObservationIgnored private var stateToken: AnyListenerToken?
  @ObservationIgnored private var sessionStateTask: Task<Void, Never>?
  @ObservationIgnored private var sessionErrorTask: Task<Void, Never>?
  @ObservationIgnored private var renderTask: Task<Void, Never>?
  @ObservationIgnored private var registrationTask: Task<Void, Never>?
  @ObservationIgnored private var resetTask: Task<Void, Never>?
  @ObservationIgnored private var noDeviceSince: Date?
  @ObservationIgnored private var deviceTask: Task<Void, Never>?
  @ObservationIgnored private var activeDeviceTask: Task<Void, Never>?
  @ObservationIgnored private var donPollTask: Task<Void, Never>?
  @ObservationIgnored private var readinessTimeoutTask: Task<Void, Never>?
  @ObservationIgnored private var inputs: Inputs?
  @ObservationIgnored private var inputsTask: Task<Void, Never>?
  @ObservationIgnored private var dragAccumulatedX: Double = 0
  @ObservationIgnored private var motion: Motion?
  @ObservationIgnored private var motionTask: Task<Void, Never>?
  @ObservationIgnored private var motionStateToken: AnyListenerToken?
  @ObservationIgnored private var motionErrorToken: AnyListenerToken?
  @ObservationIgnored private var headingFusion = LensHeadingFusion()
  @ObservationIgnored private var headingReference: LensHeadingFusion.Reference?
  @ObservationIgnored private var motionStatus = "unavailable"
  @ObservationIgnored private var lastStartRequest = Date.distantPast
  var lensMotionStatus: String { motionStatus }
  var lensHeadingReference: String { headingReference?.rawValue ?? "none" }
  @ObservationIgnored private var currentDeviceIds: [DeviceIdentifier] = []
  @ObservationIgnored private var linkStateTokens: [DeviceIdentifier: AnyListenerToken] = [:]
  @ObservationIgnored private var compatibilityTokens: [DeviceIdentifier: AnyListenerToken] = [:]
  @ObservationIgnored private var displayDeviceId: DeviceIdentifier?
  @ObservationIgnored private var manualDisconnect = false
  @ObservationIgnored private var lastRenderedScreenKey: String = ""
  @ObservationIgnored private lazy var monitorSelector = AutoDeviceSelector(
    wearables: wearables,
    filter: { $0.supportsDisplay() }
  )

  var displayRateHz: Double = 10

  init() {
    self.wearables = Wearables.shared
    self.registrationState = Wearables.shared.registrationState
  }

  /// Start DAT streams after the UI is up (called from the root view's task).
  func beginObserving() {
    guard registrationTask == nil else { return }
    // Seed from the current value: the state stream may only emit on
    // CHANGE, and an already-registered start (Mock Device Kit starts
    // registered; a real phone usually is too) would otherwise leave
    // isRegistered stuck at false and block auto-connect forever.
    isRegistered = registrationState == .registered
    observe()
  }

  // MARK: - Registration & device tracking

  private func observe() {
    registrationTask = Task { [weak self] in
      guard let wearables = self?.wearables else { return }
      for await state in wearables.registrationStateStream() {
        guard let self, !Task.isCancelled else { return }
        self.registrationState = state
        self.isRegistered = state == .registered
        if state == .registered {
          self.autoConnectIfPossible()
        }
      }
    }
    deviceTask = Task { [weak self] in
      guard let wearables = self?.wearables else { return }
      for await deviceIds in wearables.devicesStream() {
        guard let self, !Task.isCancelled else { return }
        self.currentDeviceIds = deviceIds
        self.reconcileDeviceListeners(deviceIds: deviceIds)
        self.refreshDeviceState()
      }
    }
    activeDeviceTask = Task { [weak self] in
      guard let self else { return }
      for await deviceId in monitorSelector.activeDeviceStream() {
        guard !Task.isCancelled else { return }
        self.hasActiveDevice = deviceId != nil
        if deviceId != nil {
          self.autoConnectIfPossible()
        }
      }
    }
    donPollTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        guard let self, !Task.isCancelled else { return }
        self.refreshDeviceState()
        // The poll can be the first place deviceReady flips true
        // (e.g. compatibility resolving after the link-state event);
        // re-check the connect gate here too, not only in the stream
        // handlers.
        self.autoConnectIfPossible()
      }
    }
  }

  private func reconcileDeviceListeners(deviceIds: [DeviceIdentifier]) {
    let deviceSet = Set(deviceIds)
    for deviceId in linkStateTokens.keys where !deviceSet.contains(deviceId) {
      if let token = linkStateTokens.removeValue(forKey: deviceId) {
        Task { await token.cancel() }
      }
    }
    for deviceId in compatibilityTokens.keys where !deviceSet.contains(deviceId) {
      if let token = compatibilityTokens.removeValue(forKey: deviceId) {
        Task { await token.cancel() }
      }
    }
    for deviceId in deviceIds {
      guard let device = wearables.deviceForIdentifier(deviceId) else { continue }
      if linkStateTokens[deviceId] == nil {
        linkStateTokens[deviceId] = device.addLinkStateListener { [weak self] _ in
          Task { @MainActor [weak self] in
            self?.refreshDeviceState()
            self?.autoConnectIfPossible()
          }
        }
      }
      if compatibilityTokens[deviceId] == nil {
        compatibilityTokens[deviceId] = device.addCompatibilityListener { [weak self] _ in
          Task { @MainActor [weak self] in
            self?.refreshDeviceState()
            // Compatibility typically resolves AFTER link state, so
            // this flip is often what turns deviceReady true — the
            // link-state listener already re-checks the gate; do the
            // same here.
            self?.autoConnectIfPossible()
          }
        }
      }
    }
  }

  private func refreshDeviceState() {
    var ready = false
    var summary = "No device"
    var donText = "—"
    var foundId: DeviceIdentifier?
    for deviceId in currentDeviceIds {
      guard let device = wearables.deviceForIdentifier(deviceId) else { continue }
      if device.supportsDisplay() {
        foundId = deviceId
        summary = "\(device.nameOrId()) · \(device.linkState) · \(device.compatibility())"
        donText = String(describing: device.donState)
        // DAT reports batteryLevel 0 while the control channel is
        // still warming up; only a positive value is a real reading.
        let level = device.batteryLevel ?? 0
        batteryLevel = level > 0 ? level : nil
        if device.linkState == .connected && device.compatibility() == .compatible {
          ready = true
        }
      }
    }
    deviceReady = ready
    deviceSummary = summary
    donStateText = donText
    displayDeviceId = foundId
    updateNoDeviceWarning()
  }

  /// Tracks how long we have been registered with zero discovered
  /// devices; past ~10 s the UI offers the reset escape hatch.
  /// Called from refreshDeviceState(), which the 2 s poll keeps alive.
  private func updateNoDeviceWarning() {
    if isRegistered && deviceSummary == "No device" {
      if noDeviceSince == nil { noDeviceSince = Date() }
      if let since = noDeviceSince, Date().timeIntervalSince(since) >= 10 {
        noDeviceWarning = true
      }
    } else {
      noDeviceSince = nil
      noDeviceWarning = false
    }
  }

  func register() {
    guard registrationState != .registering, registrationState != .registered else { return }
    Task {
      do {
        try await wearables.startRegistration()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  /// Escape hatch for a stale registration (v1.2.2; see FIX-v1.2.2.md).
  /// The SDK can keep reporting `.registered` from a cached/old
  /// registration while `devicesStream` stays empty forever — and
  /// `register()` is a no-op in that state, so without this the user has
  /// no way out. This tears down any session, unregisters through the
  /// SDK, waits for the state stream to leave `.registered`, then
  /// registers again from scratch.
  ///
  /// API basis (verified against the official SDK repo,
  /// facebook/meta-wearables-dat-ios — permissions-registration skill
  /// doc, AGENTS.md, and the DisplayAccess sample's
  /// `disconnectGlasses()`): `Wearables.startUnregistration()` is a real
  /// public API, `async throws`, throwing `UnregistrationError`
  /// (`.alreadyUnregistered`, `.configurationInvalid`,
  /// `.metaAINotInstalled`, `.unknown`). Both unregistration and
  /// registration complete through the Meta AI app and return via the
  /// deep-link callback already wired to `handleUrl` in the app entry.
  func resetConnection() {
    guard resetTask == nil else { return }
    resetTask = Task { [weak self] in
      guard let self else { return }
      defer { self.resetTask = nil }
      self.isResettingConnection = true
      defer { self.isResettingConnection = false }
      self.manualDisconnect = false
      self.teardownSession()

      var unregistrationError: Error?
      do {
        try await wearables.startUnregistration()
      } catch {
        // Includes .alreadyUnregistered, which is harmless here — the
        // state check below decides whether the reset can proceed.
        unregistrationError = error
      }

      // Poll the state (kept current by observe()) until it leaves
      // `.registered`, up to ~30 s of active time; the loop is suspended
      // while the user is over in the Meta AI app.
      for _ in 0..<100 {
        if registrationState != .registered { break }
        try? await Task.sleep(for: .milliseconds(300))
      }
      guard registrationState != .registered else {
        errorMessage = unregistrationError?.localizedDescription
          ?? "重置未完成：注册状态还没有清除。请在 Meta AI 里确认注销后，再点一次重置。"
        return
      }
      guard registrationState != .registering else { return }

      do {
        try await wearables.startRegistration()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  func openDATGlassesAppUpdate() {
    Task {
      do {
        try await wearables.openDATGlassesAppUpdate()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  // MARK: - Session

  private func autoConnectIfPossible() {
    guard isRegistered, deviceReady, session == nil, !manualDisconnect else { return }
    connect()
  }

  func connect() {
    manualDisconnect = false
    guard session == nil else { return }
    errorMessage = nil
    do {
      let newSession = try createSessionWithFallback()
      session = newSession

      let stateStream = newSession.stateStream()
      sessionStateTask = Task { [weak self] in
        for await state in stateStream {
          guard let self, !Task.isCancelled, !self.manualDisconnect, self.session === newSession else { return }
          switch state {
          case .started:
            self.requiresDATAppUpdate = false
            await self.setupDisplay(on: newSession)
            guard !Task.isCancelled, !self.manualDisconnect, self.session === newSession else { return }
            self.attachInputs(on: newSession)
            self.attachMotion(on: newSession)
          case .stopping, .stopped:
            self.teardownSession()
          case .starting, .idle, .paused:
            break
          @unknown default:
            break
          }
        }
      }
      let errorStream = newSession.errorStream()
      sessionErrorTask = Task { [weak self] in
        for await error in errorStream {
          guard let self, !Task.isCancelled, !self.manualDisconnect, self.session === newSession else { return }
          if error == .datAppOnTheGlassesUpdateRequired {
            self.requiresDATAppUpdate = true
          }
          self.errorMessage = error.description
        }
      }

      readinessTimeoutTask = Task { [weak self] in
        try? await Task.sleep(for: .seconds(15))
        guard let self, !Task.isCancelled, !self.manualDisconnect, self.session === newSession, !self.displayConnected else { return }
        self.errorMessage = "Timed out waiting for the display to become ready."
        self.teardownSession()
      }

      try newSession.start()
    } catch DeviceSessionError.datAppOnTheGlassesUpdateRequired {
      requiresDATAppUpdate = true
      errorMessage = DeviceSessionError.datAppOnTheGlassesUpdateRequired.description
      session = nil
    } catch {
      errorMessage = "Failed to create session: \(error.localizedDescription)"
      session = nil
    }
  }

  private func createSessionWithFallback() throws -> DeviceSession {
    // Use the long-lived monitor selector, NOT a fresh one: a newly
    // constructed AutoDeviceSelector still has activeDevice == nil
    // for at least one async hop even when a device is connected and
    // compatible, and createSession then throws noEligibleDevice
    // (Meta Discussion #289). monitorSelector has been tracking
    // devicesStream since observe() started.
    do {
      return try wearables.createSession(deviceSelector: monitorSelector)
    } catch {
      guard let displayDeviceId else { throw error }
      return try wearables.createSession(
        deviceSelector: SpecificDeviceSelector(device: displayDeviceId)
      )
    }
  }

  private func setupDisplay(on session: DeviceSession) async {
    guard !manualDisconnect, self.session === session else { return }
    do {
      let capability = try session.addDisplay()
      display = capability
      let (stream, continuation) = AsyncStream.makeStream(of: DisplayState.self)
      stateToken = capability.statePublisher.listen { state in
        continuation.yield(state)
      }
      displayStateTask = Task { [weak self] in
        for await state in stream {
          guard let self, !Task.isCancelled, !self.manualDisconnect, self.display === capability else { return }
          switch state {
          case .started:
            self.displayConnected = true
            self.readinessTimeoutTask?.cancel()
            self.startRendering()
          case .stopping, .stopped:
            self.displayConnected = false
            self.renderTask?.cancel()
          case .starting:
            break
          @unknown default:
            break
          }
        }
      }
      capability.start()
    } catch {
      if !manualDisconnect, self.session === session { errorMessage = "Failed to start display: \(error.localizedDescription)" }
    }
  }

  private func teardownSession() {
    // Stop producers and observers first, then Display, then its parent
    // session. An in-flight send may fail as Bluetooth closes; its old
    // callback must not surface an error or reconnect after manual stop.
    renderTask?.cancel();renderTask=nil
    displayStateTask?.cancel();displayStateTask=nil
    sessionStateTask?.cancel();sessionStateTask=nil
    sessionErrorTask?.cancel();sessionErrorTask=nil
    readinessTimeoutTask?.cancel();readinessTimeoutTask=nil
    if let stateToken { Task { await stateToken.cancel() } };stateToken=nil
    displayConnected=false
    let oldDisplay=display
    let oldSession=session
    display=nil
    detachInputsAndMotion()
    session=nil
    oldDisplay?.stop()
    if let oldSession { oldSession.stop() }
    lastRenderedScreenKey=""
    if manualDisconnect { errorMessage=nil }
  }

  func disconnect() {
    manualDisconnect=true
    teardownSession()
  }

  // MARK: - Inputs & Motion (experimental DAT capabilities, v1.5.1)

  /// Attach the experimental Inputs capability for swipe screen
  /// switching. Per the SDK's inputs skill doc: addInputs returns
  /// nil unless the session is already .started (we are called from
  /// the .started handler), the capability starts itself, and it
  /// must be enabled for this app in Wearables Developer Center —
  /// if it is not, attach fails/nils and the lens keeps its button
  /// switching, unchanged. Dragging left moves to the next screen,
  /// right to the previous (the user's rule from the preview);
  /// .nav left/right maps the same way.
  private func attachInputs(on session: DeviceSession) {
    guard inputs == nil else { return }
    do {
      guard let attached = try session.addInputs(configuration: InputsConfiguration(consumeBack: false)) else {
        return
      }
      inputs = attached
      let events = attached.events
      inputsTask = Task { [weak self] in
        for await event in events {
          guard let self, !Task.isCancelled else { return }
          self.handleInputEvent(event)
        }
      }
    } catch {
      // Experimental capability unavailable: swipes are unavailable.
      // Keep the instrument page; no synthetic gestures or page buttons.
      inputs = nil
    }
  }

  private func handleInputEvent(_ event: InputEvent) {
    switch event {
    case .drag(_, _, _, let dx, _, _, _):
      // A horizontal drag arrives as a stream of deltas; accumulate
      // and switch once per ~40 pt of travel.
      dragAccumulatedX += Double(dx)
      if dragAccumulatedX <= -40 {
        dragAccumulatedX = 0
        nextScreen()
      } else if dragAccumulatedX >= 40 {
        dragAccumulatedX = 0
        previousScreen()
      }
    case .nav(let direction, _, _):
      // The direction enum's exact cases are not something to guess
      // at; match on its description instead ("left"/"right").
      let name = String(describing: direction)
      if name.contains("left") {
        previousScreen()
      } else if name.contains("right") {
        nextScreen()
      }
    case .select:
      if lensScreen == 0, let s=snapshotProvider?() {
        if s.isFlying { toggleLensCurve() }
        else if s.summary == nil { requestStartFlight() }
      }
    default:
      break
    }
  }

  /// Attach the experimental Motion capability for the glasses'
  /// own heading. Per the SDK's motion skill doc: addMotion returns
  /// the capability stopped, so the sample drain is registered
  /// before start(). Samples from anything but the glasses are
  /// dropped (a Neural Band is a different rigid body), and the
  /// bearing is the tilt-compensated construction the official
  /// BirdSpotter sample measures with: glasses frame +X = sky
  /// reaction, +Z = forward; magnetic north, no declination model.
  private func attachMotion(on session: DeviceSession) {
    guard motion == nil else { return }
    do {
      guard let attached = try session.addMotion(configuration: MotionConfiguration(samplingRate: .hz30)) else {
        motionStatus = "unavailable"; return
      }
      motion = attached; motionStatus = "waiting"
      motionStateToken = attached.statePublisher.listen { [weak self] state in
        Task { @MainActor in
          guard let self, !self.manualDisconnect, self.motion === attached else { return }
          switch state {
          case .started: if self.headingLastSeen == nil { self.motionStatus = "waiting" }
          case .starting: self.motionStatus = "waiting"
          case .stopped, .stopping: self.motionStatus = "stopped"
          @unknown default: self.motionStatus = "unknown"
          }
        }
      }
      motionErrorToken = attached.errorPublisher.listen { [weak self] error in
        Task { @MainActor in
          guard let self, !self.manualDisconnect, self.motion === attached else { return }
          self.motionStatus = "error:" + String(describing:error)
        }
      }
      let samples = attached.samples
      motionTask = Task { [weak self] in
        for await sample in samples {
          guard let self, !Task.isCancelled else { return }
          guard sample.source == .glasses else { continue }
          self.motionStatus = "streaming"
          if let reading = self.headingFusion.consume(sample, seedCourse: self.snapshotProvider?().courseDeg) {
            self.glassesHeadingDeg = reading.degrees
            self.headingReference = reading.reference
            self.headingLastSeen = Date()
          }
        }
      }
      attached.start()
    } catch {
      motionStatus = "error:" + String(describing:error); motion = nil
    }
  }

  /// Single ground-only action; native button and Inputs select may
  /// report the same gesture, so debounce and check actual flight state.
  private func requestStartFlight() {
    guard let snapshot=snapshotProvider?(), !snapshot.isFlying, snapshot.summary==nil,
          let start=onStartFlight, Date().timeIntervalSince(lastStartRequest)>1 else { return }
    lastStartRequest=Date();start();lastRenderedScreenKey=""
  }

  private func detachInputsAndMotion() {
    inputsTask?.cancel()
    inputsTask = nil
    motionTask?.cancel()
    motionTask = nil
    if let token = motionStateToken { Task { await token.cancel() } }; motionStateToken=nil
    if let token = motionErrorToken { Task { await token.cancel() } }; motionErrorToken=nil
    headingFusion=LensHeadingFusion(); headingReference=nil; motionStatus="unavailable"
    if inputs != nil {
      try? session?.removeInputs()
      inputs = nil
    }
    if motion != nil {
      motion?.stop()
      try? session?.removeMotion()
      motion = nil
    }
    glassesHeadingDeg = nil
    headingLastSeen = nil
    dragAccumulatedX = 0
  }

  /// Tilt-compensated bearing from one motion sample, degrees
  /// clockwise from magnetic north. Construction (official sample,
  /// measured on a worn pair): up = normalized accelerometer
  /// reaction; north = the field's component perpendicular to up;
  /// east = north × up; the forward axis (+Z) flattened into the
  /// horizontal plane gives the bearing. nil whenever any step has
  /// no answer (freefall, field parallel to gravity, looking
  /// straight up/down).
  private static func bearing(accel: (x: Double, y: Double, z: Double),
                              field: (x: Double, y: Double, z: Double)) -> Double? {
    typealias V = (x: Double, y: Double, z: Double)
    func norm(_ v: V) -> V? {
      let m = (v.x * v.x + v.y * v.y + v.z * v.z).squareRoot()
      guard m > 1e-9 else { return nil }
      return (v.x / m, v.y / m, v.z / m)
    }
    func perp(_ v: V, to axis: V) -> V {
      let d = v.x * axis.x + v.y * axis.y + v.z * axis.z
      return (v.x - d * axis.x, v.y - d * axis.y, v.z - d * axis.z)
    }
    func cross(_ a: V, _ b: V) -> V {
      (a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
    }
    func dot(_ a: V, _ b: V) -> Double { a.x * b.x + a.y * b.y + a.z * b.z }
    guard let up = norm(accel),
          let north = norm(perp(field, to: up)),
          let aim = norm(perp((0, 0, 1), to: up)) else { return nil }
    let east = cross(north, up)
    let degrees = atan2(dot(aim, east), dot(aim, north)) * 180 / Double.pi
    return degrees < 0 ? degrees + 360 : degrees
  }

  // MARK: - Rendering

  private func startRendering() {
    renderTask?.cancel()
    renderTask = Task { [weak self] in
      guard let self else { return }
      // A newly started DAT surface can miss its first asynchronous image.
      // Re-prime at two bounded times even when the instrument data is static.
      var primes = 2
      var nextPrime = Date().addingTimeInterval(1.5)
      let clock = ContinuousClock()
      while !Task.isCancelled {
        let cycleStart = clock.now
        guard let snapshot = self.snapshotProvider?() else {
          try? await Task.sleep(for: .milliseconds(500))
          continue
        }
        // Download only while on the ground. Once flight starts, cancel
        // any outstanding request and render GPS/heading over cached vectors.
        if snapshot.isFlying { self.hudMap.cancelNetwork() }
        else { self.hudMap.refreshNear(snapshot.coordinate) }
        let key = self.screenKey(snapshot)
        // Ground and in-flight share the user-selected target cadence.
        let interval = 1.0 / max(1, min(10, self.displayRateHz))
        let prime = primes > 0 && Date() >= nextPrime
        if prime { primes -= 1; nextPrime = Date().addingTimeInterval(1.5) }
        if (prime || key != self.lastRenderedScreenKey), await self.render(snapshot) {
          self.lastRenderedScreenKey = key
        }
        // Count rendering/transport time in the interval; never queue overlapping sends.
        let remaining = Duration.seconds(interval) - cycleStart.duration(to: clock.now)
        if remaining > .zero { try? await Task.sleep(for: remaining) }
      }
    }
  }

  private func screenKey(_ s: GlassesSnapshot) -> String {
    if s.summary != nil { return "summary" }
    func q(_ x: Double?, _ scale: Double = 1) -> String {
      guard let x, x.isFinite else { return "-" }; return String(format:"%.0f",x*scale)
    }
    let common = [language.rawValue, String(batteryLevel ?? -1), String(displayConnected), String(s.isFlying), String(s.barometerAvailable), q(s.gpsAccuracy), q(s.flightElapsed), q(s.climbRate,10), q(s.altitude), q(s.heightAboveTakeoff), q(s.groundSpeedKmh), q(s.glideRatio,10), q(s.gpsAltitude), q(s.gForce,10)]
    let extra: [String]
    if lensScreen == 2 {
      extra = [q(s.coordinate?.latitude,15000),q(s.coordinate?.longitude,15000),q(effectiveHeadingDeg(s)),lensHeadingReference,motionStatus,String(freshGlassesHeading != nil),q(s.courseDeg),String(hudMap.revision),String(s.track.count),q(s.track.last?.latitude,15000),q(s.track.last?.longitude,15000)]
    } else if lensScreen == 1 {
      extra = [q(s.windSpeedKmh),q(s.windFromDeg),q(s.distanceKm,10),q(s.maxClimb,10),q(s.maxSink,10),q(s.courseDeg),String(Int(Date().timeIntervalSince1970/60))]
    } else {
      let hist = lensShowsAltitudeCurve ? s.altitudeHistory : s.climbHistory
      extra = [String(lensShowsAltitudeCurve),String(hist.count),q(hist.last, lensShowsAltitudeCurve ? 1 : 10)]
    }
    return ([String(lensScreen)] + common + extra).joined(separator:"|")
  }

  private var freshGlassesHeading: Double? {
    guard let h=glassesHeadingDeg, h.isFinite, let date=headingLastSeen, Date().timeIntervalSince(date)<3 else { return nil }
    return h
  }
  private func effectiveHeadingDeg(_ s: GlassesSnapshot) -> Double? { freshGlassesHeading ?? s.courseDeg }
  private func headingSourceText(_ s:GlassesSnapshot)->String {
    if freshGlassesHeading != nil {
      switch headingReference {
      case .magnetic: return tx("眼镜·罗盘","GLASSES MAG")
      case .gyroReferenced: return tx("眼镜·陀螺仪","GLASSES IMU")
      case .gyroRelative: return tx("眼镜·相对转向","GYRO RELATIVE")
      case nil: break
      }
    }
    if motionStatus=="waiting" || motionStatus=="streaming" {return s.courseDeg==nil ? tx("正北·IMU无朝向","NORTH / IMU WAIT") : tx("GPS·IMU等待","GPS / IMU WAIT")}
    return s.courseDeg==nil ? tx("正北·IMU不可用","NORTH / NO IMU") : tx("GPS·IMU不可用","GPS / NO IMU")
  }
  private func render(_ s: GlassesSnapshot) async -> Bool {
    guard let display else { return false }
    do {
      if let summary = s.summary { try await display.send(summaryView(summary)) }
      else {
        let image: UIImage
        switch lensScreen {
        case 2:
          let tile=hudMap.tile(for:s.coordinate)
          image=LensHUDRenderer.map(s,lang:language,heading:effectiveHeadingDeg(s),headingFromGlasses:freshGlassesHeading != nil,tile:tile,stale:tile.map{Date().timeIntervalSince($0.fetchedAt)>86400*7} ?? false,battery:batteryLevel,linked:displayConnected,sourceText:headingSourceText(s),relativeHeading:freshGlassesHeading != nil && headingReference == .gyroRelative)
        case 1: image=LensHUDRenderer.data(s,lang:language,battery:batteryLevel,linked:displayConnected)
        default: image=LensHUDRenderer.instruments(s,lang:language,battery:batteryLevel,linked:displayConnected,altitudeCurve:lensShowsAltitudeCurve,compactForStart:!s.isFlying)
        }
        // DAT native Image is the RGB path. No native text/buttons are
        // inserted into the three HUD screens, preserving the V4 canvas.
        if lensScreen == 0 && !s.isFlying {
          try await display.send(FlexBox(direction:.column,spacing:4,alignment:.center) {
            Image(image:image)
            Button(label:tx("开始飞行","Start flight"),style:.primary,onClick:{ [weak self] in
              Task { @MainActor in self?.requestStartFlight() }
            }).actionRole(.primary)
          })
        } else {
          try await display.send(FlexBox(direction:.column,spacing:0,alignment:.center) { Image(image:image) })
        }
      }
      return true
    } catch {
      if !Task.isCancelled, !manualDisconnect, displayConnected, self.display === display {
        errorMessage = "Display send failed: \(error.localizedDescription)"
      }
      return false
    }
  }

  /// Eight-wind compass label for a degree heading, per UI language.
  static func compass8(_ deg: Double, language: AppLanguage) -> String {
    let dirs = language == .en
      ? ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
      : ["北", "东北", "东", "东南", "南", "西南", "西", "西北"]
    return dirs[Int(((deg + 22.5).truncatingRemainder(dividingBy: 360)) / 45) % 8]
  }

  private func topStatusLine(_ s: GlassesSnapshot) -> String {
    let gps = s.gpsAccuracy.map { String(format: "GPS ±%.0fm", $0) } ?? tx("GPS 无信号", "No GPS")
    if s.isFlying {
      return "\(tx("时长", "Time")) \(Self.clock(s.flightElapsed)) · \(gps)"
    }
    let baro = s.barometerAvailable ? tx("气压 OK", "Baro OK") : tx("气压不可用", "No baro")
    return "\(gps) · \(baro)"
  }

  private func altitudeRow(_ s: GlassesSnapshot) -> String {
    let gps = s.gpsAltitude.map { String(format: "%.0f", $0) } ?? "—"
    return String(format: "%@ %.0f m · GPS %@ m · %@ %.0f m",
                  tx("离地", "AGL"), s.heightAboveTakeoff, gps,
                  tx("气压", "Baro"), s.altitude)
  }

  private func bottomRow(_ s: GlassesSnapshot) -> String {
    let glide = s.glideRatio.map { String(format: "%.1f", $0) } ?? "—"
    return String(format: "%@ %.0f km/h · %@ %@ · G %.1f",
                  tx("地速", "Ground speed"), s.groundSpeedKmh,
                  tx("滑翔比", "Glide"), glide, s.gForce)
  }

  private func windDataLine(_ s: GlassesSnapshot) -> String {
    guard let wind = s.windSpeedKmh, let from = s.windFromDeg else {
      return tx("风速 — · 风向 —", "Wind — · From —")
    }
    let compass = Self.compass8(from, language: language)
    return String(format: "%@ %.0f km/h · %@ %@ %.0f°",
                  tx("风速", "Wind"), wind, tx("风向", "From"), compass, from)
  }

  /// Airspeed estimate: ground speed corrected by the headwind
  /// component of the estimated wind. Needs course + wind; without
  /// them there is no estimate.
  private func airspeedEstimate(_ s: GlassesSnapshot) -> Double? {
    guard let wind = s.windSpeedKmh, let from = s.windFromDeg, let course = s.courseDeg else { return nil }
    let rad = (course - from) * Double.pi / 180
    return max(0, s.groundSpeedKmh + wind * cos(rad))
  }

  private func airspeedLine(_ s: GlassesSnapshot) -> String {
    if let air = airspeedEstimate(s) {
      return String(format: "%@ %.0f km/h%@", tx("空速", "Air speed"), air, tx("（估算值）", " (est.)"))
    }
    return tx("空速 —（估算值）", "Air speed — (est.)")
  }

  /// GPS accuracy line. The old "蓝牙 已连" text is gone from this
  /// screen (v1.5.1): the battery cell below it is number-only, and
  /// the data arriving at all already proves the link is up.
  private func gpsLine(_ s: GlassesSnapshot) -> String {
    s.gpsAccuracy.map { String(format: "%@ ±%.0f m", tx("GPS 精度", "GPS accuracy"), $0) }
      ?? tx("GPS 精度 —", "GPS accuracy —")
  }

  /// UIColor from a 0xRRGGBB literal (lens image rendering only).
  private static func uiColor(_ hex: UInt32) -> UIColor {
    UIColor(
      red: CGFloat((hex >> 16) & 0xFF) / 255,
      green: CGFloat((hex >> 8) & 0xFF) / 255,
      blue: CGFloat(hex & 0xFF) / 255,
      alpha: 1
    )
  }

  /// Semantic sparkline color, same palette as the phone UI (build 18):
  /// bright green when climbing, amber for mild sink, red for strong
  /// sink (≤ −2 m/s, the range the phone treats as sink-alarm territory).
  private static func climbSegmentColor(_ v: Double) -> UIColor {
    if v >= 0 { return uiColor(0x4ADE80) }
    if v > -2 { return uiColor(0xFBBF24) }
    return uiColor(0xF87171)
  }

  /// Climb-rate sparkline rendered as an image (the lens has no chart
  /// primitive). Per-segment semantic colors on a transparent
  /// background, ±3 m/s range. v1.5.1: the trace used to be plain
  /// white; images are the one lens surface with full RGB control —
  /// the DAT Text/Button components only offer the system TextColor
  /// presets (.primary white / .secondary light gray), no custom
  /// colors — so the rich semantic color lives here and in the
  /// primary/secondary text hierarchy on each screen.
  private func climbCurveImage(_ history: [Double]) -> UIImage? {
    let samples = Array(history.suffix(120))
    guard samples.count > 4 else { return nil }
    let size = CGSize(width: 560, height: 110)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { ctx in
      let c = ctx.cgContext
      let range = 3.0
      let step = size.width / CGFloat(samples.count - 1)
      let points: [CGPoint] = samples.enumerated().map { i, v in
        let clamped = max(-range, min(range, v))
        return CGPoint(
          x: CGFloat(i) * step,
          y: size.height / 2 - CGFloat(clamped / range) * (size.height / 2 - 4)
        )
      }
      // Zero line in the phone curve card's slate gray.
      c.setStrokeColor(Self.uiColor(0x39434E).cgColor)
      c.setLineWidth(1)
      c.move(to: CGPoint(x: 0, y: size.height / 2))
      c.addLine(to: CGPoint(x: size.width, y: size.height / 2))
      c.strokePath()
      // Trace: one stroke per segment, colored by the segment's
      // end-sample value so climb/sink read at a glance.
      c.setLineWidth(2.5)
      c.setLineCap(.round)
      c.setLineJoin(.round)
      for i in 1..<points.count {
        c.setStrokeColor(Self.climbSegmentColor(samples[i]).cgColor)
        c.move(to: points[i - 1])
        c.addLine(to: points[i])
        c.strokePath()
      }
      // Latest-sample dot in its segment color.
      if let last = points.last, let v = samples.last {
        c.setFillColor(Self.climbSegmentColor(v).cgColor)
        c.fillEllipse(in: CGRect(x: last.x - 4, y: last.y - 4, width: 8, height: 8))
      }
    }
  }

  private func summaryView(_ summary: FlightSummary) -> some DisplayableView {
    FlexBox(direction: .column, spacing: 12, alignment: .center) {
      Text(tx("飞行结束", "Flight finished"), style: .heading)
      Text("\(tx("时长", "Duration")) \(Self.clock(summary.duration))", style: .body)
      Text(String(format: "%@ %+.1f · %@ %+.1f", tx("最大上升", "Max climb"), summary.maxClimb, tx("最大下沉", "Max sink"), summary.maxSink), style: .body)
      Text(String(format: "%@ %.0f m · %.1f km", tx("高度增益", "Altitude gain"), summary.altitudeGain, summary.distanceKm), style: .body)
      ButtonGroup {
        Button(label: tx("完成", "Done"), style: .primary, iconName: .checkmark, onClick: { [weak self] in
          Task { @MainActor in
            self?.onDismissSummary?()
          }
        })
        .actionRole(.primary)
      }
    }
    .padding(16)
    .background(.card)
  }

  /// Altitude-history curve (screen 1's switchable second curve):
  /// sky-blue trace with the window's min/max drawn in as axis
  /// labels, latest-sample dot — the preview's blue altitude curve,
  /// distinct from the green/amber/red climb curve at a glance.
  private func altitudeCurveImage(_ history: [Double]) -> UIImage? {
    let samples = Array(history.suffix(120))
    guard samples.count > 4, let minV = samples.min(), let maxV = samples.max() else { return nil }
    let size = CGSize(width: 560, height: 110)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { ctx in
      let c = ctx.cgContext
      let span = max(10, maxV - minV)
      let lo = minV - span * 0.1
      let hi = maxV + span * 0.1
      func point(_ i: Int, _ v: Double) -> CGPoint {
        CGPoint(
          x: CGFloat(i) * (size.width / CGFloat(samples.count - 1)),
          y: size.height - 14 - CGFloat((v - lo) / (hi - lo)) * (size.height - 28)
        )
      }
      c.setStrokeColor(Self.uiColor(0x38BDF8).cgColor)
      c.setLineWidth(2.5)
      c.setLineCap(.round)
      c.setLineJoin(.round)
      c.move(to: point(0, samples[0]))
      for i in 1..<samples.count {
        c.addLine(to: point(i, samples[i]))
      }
      c.strokePath()
      if let last = samples.last {
        let p = point(samples.count - 1, last)
        c.setFillColor(Self.uiColor(0x38BDF8).cgColor)
        c.fillEllipse(in: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
      }
      // Axis labels (max at top-left, min at bottom-left, latest
      // value at the right end) drawn into the image.
      let attrs: [NSAttributedString.Key: Any] = [
        .font: UIFont.boldSystemFont(ofSize: 17),
        .foregroundColor: Self.uiColor(0x9FB0BF),
      ]
      (String(format: "%.0f m", maxV) as NSString).draw(at: CGPoint(x: 2, y: 0), withAttributes: attrs)
      (String(format: "%.0f m", minV) as NSString).draw(at: CGPoint(x: 2, y: size.height - 20), withAttributes: attrs)
      if let last = samples.last {
        let text = String(format: "%.0f m", last) as NSString
        let w = text.size(withAttributes: attrs).width
        text.draw(at: CGPoint(x: size.width - w - 2, y: 0), withAttributes: attrs)
      }
    }
  }

  private static func wallClock() -> String {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    return f.string(from: Date())
  }

  private static func clock(_ interval: TimeInterval) -> String {
    let total = Int(interval)
    return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
  }
}
