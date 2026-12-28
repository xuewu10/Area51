import CoreLocation
import MWDATCore
import MWDATMockDevice
import SwiftUI
import UIKit

// LynxVarioPreview target ONLY. This file is never compiled into the
// production app: the production target's sources are `Sources/` alone
// (see project.yml), this target has its own sources (`Sources/` minus
// LynxVarioApp.swift, plus `PreviewSources/`), and MWDATMockDevice is
// linked only here.
//
// Purpose: render the REAL DAT lens surface without physical glasses.
// Mock Device Kit pairs a simulated Meta Ray-Ban Display, the app's
// own GlassesModel opens a normal DeviceSession against it and sends
// the three lens screens (fed by a fixed demo flight below), and
// MockDisplayKit.createPreviewView() shows that surface in-app. CI
// (see .github/workflows/build.yml, job `lens-preview`) launches this
// app in the iOS Simulator; the app stages each lens screen, writes a
// PNG snapshot of the 600x600 preview view per screen into Documents,
// and drops a `preview-done.txt` marker the CI script polls for.
//
// API usage mirrors Meta's official DisplayAccess sample
// (facebook/meta-wearables-dat-ios, samples/DisplayAccess) and the
// SDK's mockdevice-testing skill doc: MockDeviceKit.enable() starts
// from a registered, permissions-granted state, pairGlasses(model:
// .metaRayBanDisplay), then powerOn / unfold / don, after which the
// normal Wearables session + addDisplay() flow renders into the mock
// display exactly as it would into real glasses.

@main
struct LensPreviewApp: App {
  // Nothing DAT-related happens in init: touching Wearables.shared
  // before a successful configure() traps inside MWDATCore (run #53
  // crash log: GlassesModel.init -> MWDATCore assertionFailure). All
  // setup lives in LensPreviewScreen.run(), where every step is
  // logged and failures land in the done marker instead of crashing
  // the process.
  var body: some Scene {
    WindowGroup {
      LensPreviewScreen()
    }
  }
}

/// Holds the UIKit preview view so the staging task can snapshot it.
@MainActor
final class PreviewViewBox {
  var view: UIView?
}

private struct MockPreviewRepresentable: UIViewRepresentable {
  let display: any MockDisplayKit
  let box: PreviewViewBox

  func makeUIView(context: Context) -> UIView {
    let view = display.createPreviewView()
    box.view = view
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {}
}

struct LensPreviewScreen: View {
  @State private var mockDisplay: (any MockDisplayKit)?
  @State private var status = "正在启动 Mock Device Kit…"
  @State private var box = PreviewViewBox()

  var body: some View {
    VStack(spacing: 12) {
      Text("Lynx Vario · 眼镜端预览")
        .font(.headline)
      Text("Mock Device Kit · Meta Ray-Ban Display 600×600")
        .font(.footnote)
        .foregroundStyle(.secondary)
      Text(status)
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
        .padding(.horizontal)
      if let mockDisplay {
        // The UIView itself stays at the native 600x600 lens size;
        // the scale only shrinks it visually to fit the phone screen.
        // Snapshots render the view's own bounds, so they come out
        // at full 600x600 regardless of the on-screen scale.
        MockPreviewRepresentable(display: mockDisplay, box: box)
          .frame(width: 600, height: 600)
          .scaleEffect(0.58)
          .frame(width: 348, height: 348)
          .clipped()
      } else {
        ProgressView()
          .frame(width: 348, height: 348)
      }
      Text("截图写入 Documents/lens-screen-*.png，完成后生成 preview-done.txt")
        .font(.caption2)
        .foregroundStyle(.secondary)
    }
    .padding()
    .task {
      await run()
    }
  }

  // MARK: - Staging

  private func run() async {
    let documents = FileManager.default.urls(
      for: .documentDirectory, in: .userDomainMask
    )[0]
    PreviewLog.note("run started", in: documents)
    // Capture the production renderer first, before touching the SDK.
    // These are native iOS-rendered images, not official Mock screenshots.
    // Keep them even if the simulator's DAT registration fails.
    let demoTile: LensVectorTile? = Bundle.main.url(forResource: "demo-vectors", withExtension: "json").flatMap { url in
      (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LensVectorTile.self, from: $0) }
    }
    let demo = DemoFlight.snapshot
    let native: [(String,UIImage)] = [
      ("native-screen-0-instruments", LensHUDRenderer.instruments(demo,lang:.zh,battery:86,linked:true,altitudeCurve:false)),
      ("native-screen-0-altcurve", LensHUDRenderer.instruments(demo,lang:.zh,battery:86,linked:true,altitudeCurve:true)),
      ("native-screen-1-data", LensHUDRenderer.data(demo,lang:.zh,battery:86,linked:true)),
      ("native-screen-2-map", LensHUDRenderer.map(demo,lang:.zh,heading:45,headingFromGlasses:true,tile:demoTile))
    ]
    for (name,image) in native { try? image.pngData()?.write(to: documents.appendingPathComponent("\(name).png"),options:.atomic) }
    PreviewLog.note("native renderer captured; sample vector map: \(demoTile != nil)", in: documents)
    do {
      // 1. Configure FIRST, then enable the mock kit — the order
      //    in Meta's own MockDeviceKitTestCase (setUp: configure,
      //    then enable). Runs #57/#60 trapped inside the
      //    MockDeviceKit call path at the same MWDATCore assertion
      //    offset as run #53's "used before configure" trap when
      //    enable() went first; run #55 survived that order, so it
      //    looks like a race — either way, Meta's order removes it.
      //    In the simulator the first configure() may throw (no
      //    Meta AI app to validate against); if so, retry it after
      //    enable(), when the mock fakes the registered state
      //    configure() needs (that retry path succeeded in #55).
      //    Create GlassesModel only after a configure succeeds —
      //    its init touches Wearables.shared, which traps when the
      //    SDK is unconfigured (run #53).
      status = "正在配置 Wearables…"
      var configured = false
      do {
        try Wearables.configure()
        configured = true
        PreviewLog.note("wearables configured", in: documents)
      } catch {
        PreviewLog.note("configure-first failed: \(error)", in: documents)
      }
      status = "正在启动 Mock Device Kit…"
      PreviewLog.note("enabling mock kit", in: documents)
      MockDeviceKit.shared.enable()
      PreviewLog.note("mock kit enabled", in: documents)
      if !configured {
        do {
          try Wearables.configure()
          PreviewLog.note("wearables configured (after enable)", in: documents)
        } catch {
          PreviewLog.note("configure-after-enable failed: \(error)", in: documents)
          throw error
        }
      }
      // 2. Pair the simulated glasses and bring them to the worn,
      //    connected state BEFORE the model starts observing: the
      //    mock device only enters Wearables' devices stream after
      //    powerOn + unfold (Meta's mockdevice-testing skill), and
      //    Meta's own worked example (Discussion #289) pairs and
      //    powers the device before any selector/session machinery
      //    starts watching.
      status = "正在配对模拟眼镜…"
      PreviewLog.note("pairing mock glasses", in: documents)
      let device = try MockDeviceKit.shared.pairGlasses(model: .metaRayBanDisplay)
      PreviewLog.note("glasses paired", in: documents)
      device.powerOn()
      device.unfold()
      device.don()
      device.setBatteryLevel(86)
      mockDisplay = device.services.display
      PreviewLog.note("mock display assigned", in: documents)

      // 3. Only now create the model and start observing; its
      //    normal DAT flow sees the already-connected mock device,
      //    auto-connect opens the session and starts the display.
      //    Fall back to a manual connect if auto-connect has not
      //    fired after a while.
      let glasses = GlassesModel()
      // Fixed demo flight — no sensors are started in this target,
      // so the lens screens render the same values on every run.
      glasses.snapshotProvider = { DemoFlight.snapshot }
      if let demoTile { glasses.seedHUDMapForPreview(demoTile) }
      glasses.languageProvider = { .zh }
      PreviewLog.note("model created", in: documents)
      glasses.beginObserving()
      PreviewLog.note("observing for display connection", in: documents)
      status = "正在连接模拟眼镜的显示…"
      var waited = 0.0
      var lastStateLog = -5.0
      while !glasses.displayConnected {
        if waited >= 10, glasses.isRegistered, glasses.deviceReady {
          glasses.connect()
        }
        if waited - lastStateLog >= 5 {
          lastStateLog = waited
          PreviewLog.note(
            "wait \(Int(waited))s registered=\(glasses.isRegistered) ready=\(glasses.deviceReady) "
              + "active=\(glasses.hasActiveDevice) summary=\(glasses.deviceSummary) "
              + "don=\(glasses.donStateText) err=\(glasses.errorMessage ?? "nil")",
            in: documents)
        }
        if waited >= 45 {
          throw PreviewError.timedOut(glasses.errorMessage ?? "display never connected")
        }
        try await Task.sleep(for: .milliseconds(250))
        waited += 0.25
      }

      // 4. Stage each lens screen, let it render, snapshot the
      //    600x600 preview view.
      PreviewLog.note("display connected", in: documents)
      status = "显示已连接，正在逐屏截图…"
      let shots: [(file: String, label: String, settle: Double, show: () -> Void)] = [
        ("lens-screen-0-instruments", "仪表", 3.0, { glasses.showInstruments() }),
        ("lens-screen-1-data", "数据", 3.0, { glasses.showData() }),
        // The map screen builds an MKMapSnapshotter image; give it
        // longer to arrive (and to be drawn into the lens image).
        ("lens-screen-2-map", "地图", 7.0, { glasses.showMap() }),
      ]
      var written: [String] = []
      for shot in shots {
        shot.show()
        status = "截图：\(shot.label)"
        try await Task.sleep(for: .seconds(shot.settle))
        if capture(file: shot.file, documents: documents) {
          written.append(shot.file)
          PreviewLog.note("captured \(shot.file)", in: documents)
        } else {
          PreviewLog.note("capture failed \(shot.file)", in: documents)
        }
      }
      // Bonus: screen 1's switchable curve in altitude-history mode.
      glasses.showInstruments()
      glasses.toggleLensCurve()
      try await Task.sleep(for: .seconds(3))
      if capture(file: "lens-screen-0-altcurve", documents: documents) {
        written.append("lens-screen-0-altcurve")
      }

      let marker = "done \(Date())\n" + written.joined(separator: "\n") + "\n"
      try marker.write(
        to: documents.appendingPathComponent("preview-done.txt"),
        atomically: true, encoding: .utf8
      )
      status = "完成：已生成 \(written.count) 张截图"
    } catch {
      PreviewLog.note("failed: \(error.localizedDescription)", in: documents)
      status = "失败：\(error.localizedDescription)"
      let marker = "failed \(Date())\n\(error.localizedDescription)\n"
      try? marker.write(
        to: documents.appendingPathComponent("preview-done.txt"),
        atomically: true, encoding: .utf8
      )
    }
  }

  private func capture(file: String, documents: URL) -> Bool {
    guard let view = box.view else { return false }
    let renderer = UIGraphicsImageRenderer(bounds: view.bounds)
    let image = renderer.image { _ in
      view.drawHierarchy(in: view.bounds, afterScreenUpdates: true)
    }
    guard let data = image.pngData() else { return false }
    do {
      try data.write(to: documents.appendingPathComponent("\(file).png"))
      return true
    } catch {
      return false
    }
  }
}

/// Appends one timestamped line per staging milestone to
/// Documents/preview-progress.txt, so a CI run that never reaches the
/// done marker still shows exactly where the sequence stopped (and a
/// missing file at all means the app died before run() started).
private enum PreviewLog {
  static func note(_ text: String, in documents: URL) {
    let line = "\(Date()) \(text)\n"
    let url = documents.appendingPathComponent("preview-progress.txt")
    if let handle = try? FileHandle(forWritingTo: url) {
      defer { try? handle.close() }
      _ = try? handle.seekToEnd()
      if let data = line.data(using: .utf8) {
        try? handle.write(contentsOf: data)
      }
    } else {
      try? line.write(to: url, atomically: true, encoding: .utf8)
    }
  }
}

private enum PreviewError: LocalizedError {
  case timedOut(String)

  var errorDescription: String? {
    switch self {
    case .timedOut(let detail): return "Timed out waiting for the mock display: \(detail)"
    }
  }
}

// MARK: - Demo flight

/// A fixed, realistic mid-flight snapshot so the lens screens render
/// meaningful values in the simulator (Ski Wentworth area, Nova
/// Scotia). Static on purpose: GlassesModel only re-sends a screen
/// when its displayed values change, so a frozen snapshot yields one
/// clean render per screen switch.
private enum DemoFlight {
  static let snapshot: GlassesSnapshot = {
    let takeoff = CLLocationCoordinate2D(latitude: 45.600, longitude: -63.5607)
    let center = CLLocationCoordinate2D(latitude: 45.610, longitude: -63.5564)
    // A gentle climbing arc from takeoff to the current position.
    var track: [CLLocationCoordinate2D] = []
    track.reserveCapacity(25)
    for i in 0...24 {
      let t = Double(i) / 24
      let lat = takeoff.latitude + (center.latitude - takeoff.latitude) * t
      let lonBase = takeoff.longitude + (center.longitude - takeoff.longitude) * t
      let lon = lonBase + sin(t * .pi) * 0.0012
      track.append(CLLocationCoordinate2D(latitude: lat, longitude: lon))
    }
    var climbHistory: [Double] = []
    climbHistory.reserveCapacity(48)
    for i in 0..<48 {
      let x = Double(i)
      let wave1 = 1.3 * sin(x * 0.55)
      let wave2 = 0.4 * sin(x * 1.7)
      climbHistory.append(1.7 + wave1 + wave2)
    }
    var altitudeHistory: [Double] = []
    altitudeHistory.reserveCapacity(48)
    for i in 0..<48 {
      let fraction = Double(i) / 47
      let curved = pow(fraction, 1.25)
      altitudeHistory.append(445 + (1248 - 445) * curved)
    }
    return GlassesSnapshot(
      isFlying: true,
      climbRate: 1.8,
      altitude: 1248,
      groundSpeedKmh: 38,
      flightElapsed: 1450,
      gpsAccuracy: 4,
      barometerAvailable: true,
      summary: nil,
      glideRatio: 7.5,
      heightAboveTakeoff: 812,
      windSpeedKmh: 12,
      windFromDeg: 315,
      distanceKm: 6.2,
      coordinate: center,
      courseDeg: 45,
      takeoffCoordinate: takeoff,
      track: track,
      gpsAltitude: 1255,
      gForce: 1.1,
      maxClimb: 3.2,
      maxSink: -2.8,
      climbHistory: climbHistory,
      altitudeHistory: altitudeHistory
    )
  }()
}
