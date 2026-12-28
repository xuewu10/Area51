import MWDATCore
import SwiftUI

@main
struct LynxVarioApp: App {
  @State private var settings: VarioSettings
  @State private var vario: VarioModel
  @State private var audio: VarioAudio
  @State private var glasses: GlassesModel

  init() {
    do {
      try Wearables.configure()
    } catch {
      NSLog("[LynxVario] Wearables.configure failed: \(error)")
    }
    let settings = VarioSettings()
    let vario = VarioModel(settings: settings)
    let audio = VarioAudio()
    let glasses = GlassesModel()
    glasses.displayRateHz = settings.displayRateHz

    glasses.snapshotProvider = { [weak vario] in
      guard let vario else {
        return GlassesSnapshot(
          isFlying: false,
          climbRate: 0,
          altitude: 0,
          groundSpeedKmh: 0,
          flightElapsed: 0,
          gpsAccuracy: nil,
          barometerAvailable: false,
          summary: nil,
          glideRatio: nil,
          heightAboveTakeoff: 0,
          windSpeedKmh: nil,
          windFromDeg: nil,
          distanceKm: 0,
          coordinate: nil,
          courseDeg: nil,
          takeoffCoordinate: nil,
          track: [],
          gpsAltitude: nil,
          gForce: 1.0,
          maxClimb: 0,
          maxSink: 0,
          climbHistory: [],
          altitudeHistory: []
        )
      }
      return GlassesSnapshot(
        isFlying: vario.isFlying,
        climbRate: vario.climbRate,
        altitude: vario.baroAltitude,
        groundSpeedKmh: vario.groundSpeedKmh,
        flightElapsed: vario.flightElapsed,
        gpsAccuracy: vario.gpsAccuracy,
        barometerAvailable: vario.barometerAvailable,
        summary: vario.lastSummary,
        glideRatio: vario.glideRatio,
        heightAboveTakeoff: vario.heightAboveTakeoff,
        windSpeedKmh: vario.windSpeedKmh,
        windFromDeg: vario.windFromDeg,
        distanceKm: vario.flightDistanceMeters / 1000,
        coordinate: vario.currentCoordinate,
        courseDeg: vario.courseDeg,
        takeoffCoordinate: vario.takeoffCoordinate,
        track: vario.trackCoordinates,
        gpsAltitude: vario.gpsAltitude,
        gForce: vario.gForce,
        maxClimb: vario.maxClimb,
        maxSink: vario.maxSink,
        climbHistory: vario.climbHistory.map(\.v),
        altitudeHistory: vario.altitudeHistory.map(\.v)
      )
    }
    glasses.onStartFlight = { [weak vario] in vario?.startFlight() }
    glasses.onStopFlight = { [weak vario] in vario?.stopFlight() }
    glasses.onCalibrate = { [weak vario] in vario?.calibrateToGPS() }
    glasses.onDismissSummary = { [weak vario] in vario?.dismissSummary() }

    vario.onClimbUpdate = { [weak audio, weak settings, weak vario] climb in
      guard let settings else { return }
      // Settings-panel preview: feed a fixed strong climb so the
      // pilot hears the beep pattern without flying.
      let effectiveClimb = (vario?.previewingClimbTone == true) ? 2.5 : climb
      audio?.update(
        climbRate: effectiveClimb,
        sinkThreshold: settings.sinkThreshold,
        climbOnset: settings.deadBand.climbOnset,
        volume: settings.volume,
        enabled: settings.audioEnabled,
        climbEnabled: settings.climbToneEnabled,
        sinkEnabled: settings.sinkToneEnabled
      )
    }

    // The lens screens follow the phone UI's language setting.
    glasses.languageProvider = { [weak settings] in settings?.language ?? .zh }

    _settings = State(initialValue: settings)
    _vario = State(initialValue: vario)
    _audio = State(initialValue: audio)
    _glasses = State(initialValue: glasses)
  }

  var body: some Scene {
    WindowGroup {
      ContentView(vario: vario, audio: audio, glasses: glasses)
        .task {
          // Start hardware after the first frame is on screen so a slow or
          // failing subsystem can never take the launch down with it.
          vario.startSensors()
          audio.start()
          glasses.beginObserving()
        }
        .onOpenURL { url in
          Task {
            _ = try? await Wearables.shared.handleUrl(url)
          }
        }
    }
  }
}
