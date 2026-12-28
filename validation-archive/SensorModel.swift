import CoreLocation
import CoreMotion
import Foundation
import Observation

@Observable
@MainActor
final class SensorModel: NSObject {
  private(set) var relativeAltitude: Double = 0
  private(set) var climbRate: Double = 0
  private(set) var pressureKpa: Double = 0
  private(set) var gpsAltitude: Double = 0
  private(set) var gpsSpeedKmh: Double = 0
  private(set) var gpsAccuracy: Double = -1
  private(set) var altimeterAvailable: Bool = CMAltimeter.isRelativeAltitudeAvailable()

  @ObservationIgnored private let altimeter = CMAltimeter()
  @ObservationIgnored private let locationManager = CLLocationManager()
  @ObservationIgnored private var altitudeSamples: [(time: Date, altitude: Double)] = []

  override init() {
    super.init()
    locationManager.delegate = self
    locationManager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    locationManager.allowsBackgroundLocationUpdates = true
    locationManager.pausesLocationUpdatesAutomatically = false
  }

  func start() {
    locationManager.requestAlwaysAuthorization()
    locationManager.startUpdatingLocation()
    if altimeterAvailable {
      altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
        guard let self, let data else { return }
        Task { @MainActor in
          self.relativeAltitude = data.relativeAltitude.doubleValue
          self.pressureKpa = data.pressure.doubleValue
          self.updateClimbRate(altitude: data.relativeAltitude.doubleValue)
        }
      }
    }
  }

  func stop() {
    locationManager.stopUpdatingLocation()
    altimeter.stopRelativeAltitudeUpdates()
  }

  private func updateClimbRate(altitude: Double) {
    let now = Date()
    altitudeSamples.append((time: now, altitude: altitude))
    altitudeSamples.removeAll { now.timeIntervalSince($0.time) > 3.0 }
    guard let first = altitudeSamples.first, let last = altitudeSamples.last else { return }
    let dt = last.time.timeIntervalSince(first.time)
    if dt > 0.5 {
      climbRate = (last.altitude - first.altitude) / dt
    }
  }
}

extension SensorModel: CLLocationManagerDelegate {
  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    guard let location = locations.last else { return }
    Task { @MainActor in
      self.gpsAltitude = location.altitude
      self.gpsSpeedKmh = max(0, location.speed) * 3.6
      self.gpsAccuracy = location.horizontalAccuracy
    }
  }
}
