import CoreLocation
import CoreMotion
import Foundation
import Observation

struct TrackPoint: Codable {
  var time: Date
  var latitude: Double
  var longitude: Double
  var gpsAltitude: Double
  var baroAltitude: Double
  var climbRate: Double
  var groundSpeedKmh: Double
  var validFix: Bool
}

struct FlightSummary: Identifiable, Hashable {
  var id: String { fileName }
  var fileName: String
  var startTime: Date
  var duration: TimeInterval
  var maxClimb: Double
  var maxSink: Double
  var altitudeGain: Double
  var distanceKm: Double
}

@Observable
@MainActor
final class VarioModel: NSObject {
  // Live sensor state
  private(set) var barometerAvailable: Bool = CMAltimeter.isRelativeAltitudeAvailable()
  private(set) var climbRate: Double = 0
  private(set) var baroAltitude: Double = 0
  private(set) var relativeAltitude: Double = 0
  private(set) var pressureKpa: Double = 0
  private(set) var gpsAltitude: Double?
  private(set) var groundSpeedKmh: Double = 0
  private(set) var gpsAccuracy: Double?
  private(set) var locationAuthorized: Bool = false
  private(set) var calibrated: Bool = false

  // Derived flight data (Flyskyhy-style)
  private(set) var glideRatio: Double?
  private(set) var windSpeedKmh: Double?
  /// Direction the wind blows FROM, degrees true.
  private(set) var windFromDeg: Double?
  /// Height above the takeoff point (barometric), metres.
  private(set) var heightAboveTakeoff: Double = 0
  private(set) var gForce: Double = 1.0
  /// Rolling climb-rate history for the dashboard graph (last ~90 s).
  private(set) var climbHistory: [(t: TimeInterval, v: Double)] = []
  /// Rolling barometric-altitude history (last ~90 s), for the phone
  /// altitude-history chart and the lens screen-1 switchable curve.
  private(set) var altitudeHistory: [(t: TimeInterval, v: Double)] = []
  /// Rolling GPS ground-speed history (last ~90 s), for the phone
  /// ground-speed chart.
  private(set) var groundSpeedHistory: [(t: TimeInterval, v: Double)] = []

  /// Airspeed estimate: GPS ground speed corrected by the headwind
  /// component of the estimated wind (same formula the lens data
  /// screen has used since v1.3.0). There is no pitot/air-data
  /// source on the phone, so this stays an estimate and the UI
  /// labels it 估算 / est. Needs course + wind; nil without them.
  var airspeedEstimateKmh: Double? {
    guard let wind = windSpeedKmh, let from = windFromDeg, let course = courseDeg else { return nil }
    let rad = (course - from) * Double.pi / 180
    return max(0, groundSpeedKmh + wind * cos(rad))
  }

  /// Distance to the takeoff point, km. The app has no landing-site
  /// database; the takeoff point is the only landing reference it
  /// knows, and the "nearest landing" readouts are computed against
  /// it (documented in NOTES-v1.5.1). Nil until a flight is running
  /// with a known position and takeoff point.
  var landingDistanceKm: Double? {
    guard isFlying, let here = lastLocation, let takeoff = takeoffCoordinate else { return nil }
    let target = CLLocation(latitude: takeoff.latitude, longitude: takeoff.longitude)
    return here.distance(from: target) / 1000
  }

  /// Glide ratio needed to reach the takeoff point from the current
  /// height above it. Value only; nil when it cannot be computed.
  var glideToLanding: Double? {
    guard let distanceKm = landingDistanceKm, heightAboveTakeoff >= 10 else { return nil }
    return distanceKm * 1000 / heightAboveTakeoff
  }

  /// Effective LSQ window: the sensitivity level's base window scaled
  /// by the barometric-sensitivity slider (100 % → 0.5×, 75 % →
  /// 0.75×, 0 % → 1.5×).
  var effectiveWindow: Double {
    settings.sensitivity.window * (1.5 - settings.baroSensitivity / 100)
  }

  @ObservationIgnored private var groundAltAtStart: Double?
  @ObservationIgnored private var velocitySamples: [(courseDeg: Double, speedMs: Double, t: TimeInterval)] = []
  @ObservationIgnored private let motionManager = CMMotionManager()

  // Flight state
  private(set) var isFlying: Bool = false
  /// Last startup step reached, shown in the UI to pinpoint launch issues.
  private(set) var startupStage: String = "未启动"
  private(set) var flightStart: Date?
  private(set) var maxClimb: Double = 0
  private(set) var maxSink: Double = 0
  private(set) var altitudeGain: Double = 0
  private(set) var lastSummary: FlightSummary?

  var flightElapsed: TimeInterval {
    guard let flightStart else { return 0 }
    return Date().timeIntervalSince(flightStart)
  }

  let settings: VarioSettings
  let recorder = FlightRecorder()

  @ObservationIgnored private let altimeter = CMAltimeter()
  @ObservationIgnored private let locationManager = CLLocationManager()
  @ObservationIgnored private var samples: [(t: Double, alt: Double)] = []
  @ObservationIgnored private var lastClimbSampleTime: Double?
  @ObservationIgnored private var altitudeBase: Double = 0
  @ObservationIgnored private var smoothedClimb: Double = 0
  @ObservationIgnored private var lastLocation: CLLocation?
  private(set) var trackCoordinates: [CLLocationCoordinate2D] = []
  private(set) var takeoffCoordinate: CLLocationCoordinate2D?
  var currentCoordinate: CLLocationCoordinate2D? { lastLocation?.coordinate }
  var courseDeg: Double? {
    guard let course = lastLocation?.course, course >= 0 else { return nil }
    return course
  }
  @ObservationIgnored private var lastTrackTime: Date?
  @ObservationIgnored private var flightStartAltitude: Double = 0
  @ObservationIgnored private var flightMaxAltitude: Double = 0
  @ObservationIgnored private(set) var flightDistanceMeters: Double = 0
  @ObservationIgnored private var autoCalibrated = false

  /// Called on every climb update (for audio + glasses).
  var onClimbUpdate: ((Double) -> Void)?

  init(settings: VarioSettings) {
    self.settings = settings
    super.init()
    locationManager.delegate = self
    locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    locationManager.distanceFilter = kCLDistanceFilterNone
    locationManager.activityType = .airborne
    locationManager.pausesLocationUpdatesAutomatically = false
  }

  func startSensors() {
    startupStage = "启动气压计"
    startAltimeter()
    startMotion()
    startupStage = "请求定位授权"
    requestLocation()
  }

  private func startMotion() {
    guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
    motionManager.deviceMotionUpdateInterval = 0.1
    motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
      guard let motion else { return }
      let gx = motion.gravity.x + motion.userAcceleration.x
      let gy = motion.gravity.y + motion.userAcceleration.y
      let gz = motion.gravity.z + motion.userAcceleration.z
      let g = (gx * gx + gy * gy + gz * gz).squareRoot()
      Task { @MainActor in self?.gForce = g }
    }
  }

  private func startAltimeter() {
    guard CMAltimeter.isRelativeAltitudeAvailable() else {
      barometerAvailable = false
      return
    }
    altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
      guard let self, let data else { return }
      Task { @MainActor in
        self.handleAltitude(relative: data.relativeAltitude.doubleValue, pressure: data.pressure.doubleValue)
      }
    }
  }

  private func handleAltitude(relative: Double, pressure: Double) {
    relativeAltitude = relative
    pressureKpa = pressure
    baroAltitude = altitudeBase + relative

    let now = Date().timeIntervalSinceReferenceDate
    samples.append((t: now, alt: relative))
    samples.removeAll { now - $0.t > 3.0 }

    let raw = leastSquaresSlope(window: effectiveWindow, now: now)
    // EMA smoothing with the settings' time constant （平滑阻尼）;
    // dt-aware so the feel is independent of the altimeter's
    // delivery rate.
    let dt = min(2.0, max(0.05, now - (lastClimbSampleTime ?? now - 0.5)))
    lastClimbSampleTime = now
    let alpha = 1 - exp(-dt / settings.smoothing.rawValue)
    smoothedClimb += (raw - smoothedClimb) * alpha
    climbRate = smoothedClimb
    climbHistory.append((t: now, v: climbRate))
    climbHistory.removeAll { now - $0.t > 90 }
    altitudeHistory.append((t: now, v: baroAltitude))
    altitudeHistory.removeAll { now - $0.t > 90 }
    groundSpeedHistory.append((t: now, v: groundSpeedKmh))
    groundSpeedHistory.removeAll { now - $0.t > 90 }
    if let groundAltAtStart {
      heightAboveTakeoff = baroAltitude - groundAltAtStart
    }
    updateGlide()
    onClimbUpdate?(climbRate)

    if isFlying {
      maxClimb = max(maxClimb, climbRate)
      maxSink = min(maxSink, climbRate)
      flightMaxAltitude = max(flightMaxAltitude, baroAltitude)
      altitudeGain = flightMaxAltitude - flightStartAltitude
      recordTrackPointIfDue()
    }
  }

  /// Slope of altitude vs time over the trailing window. Falls back to the
  /// last few samples when the altimeter delivers sparsely.
  private func leastSquaresSlope(window: Double, now: Double) -> Double {
    var pts = samples.filter { now - $0.t <= window }
    if pts.count < 4 {
      pts = Array(samples.suffix(6))
    }
    guard pts.count >= 2, let first = pts.first, let last = pts.last, last.t - first.t >= 0.15 else {
      return 0
    }
    let n = Double(pts.count)
    let meanT = pts.reduce(0) { $0 + $1.t } / n
    let meanA = pts.reduce(0) { $0 + $1.alt } / n
    var num = 0.0
    var den = 0.0
    for p in pts {
      num += (p.t - meanT) * (p.alt - meanA)
      den += (p.t - meanT) * (p.t - meanT)
    }
    guard den > 0 else { return 0 }
    return num / den
  }

  // MARK: - Calibration

  /// Set barometric altitude to match current GPS altitude.
  func calibrateToGPS() {
    guard let gpsAltitude else { return }
    altitudeBase = gpsAltitude - relativeAltitude
    baroAltitude = altitudeBase + relativeAltitude
    calibrated = true
    autoCalibrated = true
  }

  /// Set the barometric altitude to a known value (the settings
  /// panel's manual calibration field).
  func calibrateAltitude(to target: Double) {
    altitudeBase = target - relativeAltitude
    baroAltitude = target
    calibrated = true
    autoCalibrated = true
  }

  // MARK: - Climb-tone preview

  @ObservationIgnored private var previewEnd = Date.distantPast

  /// True while a climb-tone preview is playing (settings panel's
  /// 试听 button). LynxVarioApp feeds a fixed strong climb rate to
  /// the audio engine during the window.
  var previewingClimbTone: Bool { Date() < previewEnd }

  func previewClimbTone() {
    previewEnd = Date().addingTimeInterval(1.5)
  }

  // MARK: - Flight control

  /// Glide ratio from recent average ground speed vs current sink.
  private func updateGlide() {
    let now = Date().timeIntervalSince1970
    let recent = velocitySamples.filter { now - $0.t <= 6 }
    guard recent.count >= 3 else { glideRatio = nil; return }
    let avgSpeed = recent.reduce(0) { $0 + $1.speedMs } / Double(recent.count)
    if climbRate < -0.2, avgSpeed > 2 {
      glideRatio = avgSpeed / -climbRate
    } else {
      glideRatio = nil
    }
  }

  /// Wind from ground-velocity vectors: with headings spread over a wide
  /// arc, the downwind (max ground speed) and upwind (min ground speed)
  /// samples bracket the wind: wind speed ≈ (max − min) / 2, blowing from
  /// the upwind sample's course direction.
  private func updateWind() {
    let now = Date().timeIntervalSince1970
    velocitySamples.removeAll { now - $0.t > 90 }
    guard velocitySamples.count >= 20 else { return }
    let courses = velocitySamples.map(\.courseDeg)
    guard let minC = courses.min(), let maxC = courses.max(), maxC - minC > 120 else { return }
    guard let fastest = velocitySamples.max(by: { $0.speedMs < $1.speedMs }),
          let slowest = velocitySamples.min(by: { $0.speedMs < $1.speedMs }) else { return }
    let windMs = (fastest.speedMs - slowest.speedMs) / 2
    guard windMs >= 0.5 else { windSpeedKmh = nil; windFromDeg = nil; return }
    windSpeedKmh = windMs * 3.6
    // Wind blows FROM roughly the slowest (upwind-heading) sample's course.
    windFromDeg = slowest.courseDeg
  }

  func startFlight() {
    guard !isFlying else { return }
    if let coord = lastLocation?.coordinate {
      takeoffCoordinate = coord
      trackCoordinates = [coord]
    }
    if !calibrated { calibrateToGPS() }
    isFlying = true
    flightStart = Date()
    maxClimb = 0
    maxSink = 0
    altitudeGain = 0
    flightStartAltitude = baroAltitude
    flightMaxAltitude = baroAltitude
    groundAltAtStart = baroAltitude
    flightDistanceMeters = 0
    lastTrackTime = nil
    recorder.beginFlight(start: flightStart!)
    recordTrackPointIfDue(force: true)
  }

  func stopFlight() {
    guard isFlying, let start = flightStart else { return }
    recordTrackPointIfDue(force: true)
    isFlying = false
    let summary = recorder.finishFlight(
      start: start,
      duration: Date().timeIntervalSince(start),
      maxClimb: maxClimb,
      maxSink: maxSink,
      altitudeGain: altitudeGain,
      distanceKm: flightDistanceMeters / 1000
    )
    lastSummary = summary
    flightStart = nil
  }

  func dismissSummary() {
    lastSummary = nil
  }

  private func recordTrackPointIfDue(force: Bool = false) {
    let now = Date()
    if !force, let last = lastTrackTime, now.timeIntervalSince(last) < 1.0 { return }
    lastTrackTime = now
    let loc = lastLocation
    let point = TrackPoint(
      time: now,
      latitude: loc?.coordinate.latitude ?? 0,
      longitude: loc?.coordinate.longitude ?? 0,
      gpsAltitude: loc?.altitude ?? 0,
      baroAltitude: baroAltitude,
      climbRate: climbRate,
      groundSpeedKmh: groundSpeedKmh,
      validFix: loc != nil && (loc?.horizontalAccuracy ?? -1) >= 0
    )
    recorder.append(point)
  }

  // MARK: - Location

  private func requestLocation() {
    switch locationManager.authorizationStatus {
    case .notDetermined:
      locationManager.requestAlwaysAuthorization()
    case .authorizedAlways, .authorizedWhenInUse:
      locationAuthorized = true
      beginLocationUpdates()
    default:
      locationAuthorized = false
    }
  }

  private func beginLocationUpdates() {
    // Background updates require Always authorization; enabling them under
    // WhenInUse can raise. Only turn them on for Always.
    if locationManager.authorizationStatus == .authorizedAlways {
      locationManager.allowsBackgroundLocationUpdates = true
      locationManager.showsBackgroundLocationIndicator = true
    }
    locationManager.startUpdatingLocation()
    startupStage = "定位已开"
  }
}

extension VarioModel: CLLocationManagerDelegate {
  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let status = manager.authorizationStatus
    Task { @MainActor in
      switch status {
      case .authorizedAlways, .authorizedWhenInUse:
        locationAuthorized = true
        beginLocationUpdates()
      default:
        locationAuthorized = false
      }
    }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let loc = locations.last else { return }
    Task { @MainActor in
      if let prev = lastLocation, isFlying, loc.horizontalAccuracy >= 0, prev.horizontalAccuracy >= 0 {
        flightDistanceMeters += loc.distance(from: prev)
      }
      lastLocation = loc
      if takeoffCoordinate == nil {
        takeoffCoordinate = loc.coordinate
      }
      if let lastTrack = trackCoordinates.last {
        let lastCL = CLLocation(latitude: lastTrack.latitude, longitude: lastTrack.longitude)
        if loc.distance(from: lastCL) > 15 {
          trackCoordinates.append(loc.coordinate)
          if trackCoordinates.count > 500 { trackCoordinates.removeFirst(trackCoordinates.count - 500) }
        }
      } else {
        trackCoordinates.append(loc.coordinate)
      }
      if loc.horizontalAccuracy >= 0 {
        gpsAccuracy = loc.horizontalAccuracy
        gpsAltitude = loc.altitude
        if !autoCalibrated, loc.horizontalAccuracy <= 10 {
          calibrateToGPS()
        }
      }
      groundSpeedKmh = max(0, loc.speed) * 3.6
      if loc.speed >= 3, loc.course >= 0 {
        velocitySamples.append((courseDeg: loc.course, speedMs: loc.speed, t: Date().timeIntervalSince1970))
        updateWind()
      }
      updateGlide()
    }
  }
}
