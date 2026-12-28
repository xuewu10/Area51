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
// SHELL (rebuilt 2026-12-27): the entry now mirrors Meta's official
// DisplayAccess sample app shell (facebook/meta-wearables-dat-ios,
// samples/DisplayAccess) — the same shell our production
// LynxVarioApp already uses — instead of the hand-rolled entry that
// grew out of the run #53/#55/#62 fixes:
//
//   * DisplayAccessApp.init() calls `try Wearables.configure()` in a
//     do/catch whose failure is only logged, then creates its view
//     models (holding Wearables.shared) in init. Meta's
//     MockDeviceKitTestCase (SDK mockdevice-testing skill doc) does
//     the same: `try? Wearables.configure()` BEFORE
//     `MockDeviceKit.shared.enable()`.
//   * MockDeviceKit.enable() is NOT called at launch in the sample:
//     a dedicated manager (LivePhonePreviewManager) owns the kit and
//     enables it from a view-model action, long after the process is
//     up. It then pairs .metaRayBanDisplay, powerOn + don, and polls
//     deviceForIdentifier until linkState == .connected &&
//     compatibility == .compatible before any session work.
//   * The sample target carries an entitlements file
//     (keychain-access-groups); project.yml now mirrors that for
//     this target, and its UIBackgroundModes are the sample's three.
//
// Earlier entries diverged from that shell in exactly the places the
// runs kept dying: no configure attempt before GlassesModel existed
// (run #53: init -> MWDATCore assertionFailure), configure attempted
// only inside the staging task (run #62), and enable() called from
// the root view's first .task with the model created after pairing.
// enable() still trapped intermittently in runs #57/#60/#62/#65 —
// this rebuild removes every remaining structural difference from
// the sample so the next CI run tests the SDK the way Meta ships it.
//
// RUN #70 CORRECTION (same day): the sample shell cannot be followed
// literally in the simulator. Run #70's .ips shows the trap inside
// GlassesModel.init() called from LensPreviewApp.init(): in the
// simulator configure() in init always throws (WearablesError 0 —
// the mock kit is not enabled yet, and only an enabled kit makes
// configure succeed), and creating the model while the SDK is still
// unconfigured asserts in MWDATCore. On real hardware configure()
// succeeds in init, which is why the production app — same shell —
// is unaffected. So for THIS target the model creation moved back
// into the staging flow, in the only order a simulator run has ever
// survived (run #55): enable() → configure() → create model →
// observe. The rest of the sample shell (dedicated mock manager,
// settle before enable, pair + readiness gate, entitlements) is
// unchanged.

@main
struct LensPreviewApp: App {
  private let configureError: String?
  init() {
    let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    PreviewLog.note("app init; signed simulator preview", in: documents)
    // Follow the SDK's documented launch ordering. The prior unsigned run
    // aborted inside MockDeviceKit.enable before configure was reached.
    // An explicit simulator ad-hoc signature carries the sample's entitlements.
    do {
      try Wearables.configure()
      configureError = nil
      PreviewLog.note("wearables configured at launch", in: documents)
    } catch {
      let detail = String(reflecting: error)
      configureError = detail
      PreviewLog.note("configure at launch failed: \(detail)", in: documents)
    }
  }

  var body: some Scene {
    WindowGroup {
      LensPreviewScreen(configureError: configureError)
        .onOpenURL { url in
          guard configureError == nil else { return }
          Task { _ = try? await Wearables.shared.handleUrl(url) }
        }
    }
  }
}

/// Owns the Mock Device Kit side of the staging, mirroring the
/// DisplayAccess sample's LivePhonePreviewManager: a dedicated
/// object holding the kit, separate from both the App entry and the
/// production model, whose enable() runs from the view lifecycle —
/// never from App.init.
@MainActor
final class PreviewMockManager {
  private let kit = MockDeviceKit.shared
  // Access SDK singleton only after successful configure().
  private var wearables: WearablesInterface { Wearables.shared }

  func enable() {
    kit.enable()
  }

  /// Pair the simulated glasses and bring them to the worn,
  /// connected state (the sample's in-app preview flow: powerOn +
  /// don; MockDeviceKitTestCase adds unfold — the device only enters
  /// Wearables' devices stream once powered on and unfolded).
  func pairAndPrepare() throws -> MockGlasses {
    let device = try kit.pairGlasses(model: .metaRayBanDisplay)
    device.powerOn()
    device.unfold()
    device.don()
    device.setBatteryLevel(86)
    return device
  }

  /// The sample's explicit readiness gate: poll deviceForIdentifier
  /// until the device reports linkState == .connected and
  /// compatibility == .compatible (the sample allows 3 s; the
  /// staging below has its own longer session-level wait, so this
  /// gate gets 10 s and its result is logged either way).
  func waitUntilDeviceIsReady(
    _ deviceIdentifier: DeviceIdentifier, timeoutSeconds: Double = 10
  ) async -> Bool {
    let deadline = Date().addingTimeInterval(timeoutSeconds)
    while Date() < deadline {
      if let device = wearables.deviceForIdentifier(deviceIdentifier),
        device.linkState == .connected,
        device.compatibility() == .compatible
      {
        return true
      }
      try? await Task.sleep(for: .milliseconds(50))
    }
    return false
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
  let configureError: String?
  // Created inside run() only after successful launch configuration and pairing.
  @State private var glasses: GlassesModel?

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
    // Only diagnostics: never present these local renderer images as Meta Mock output.
    let demoTile: LensVectorTile? = Bundle.main.url(forResource: "demo-vectors", withExtension: "json").flatMap { url in
      (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(LensVectorTile.self, from: $0) }
    }
    let demo = DemoFlight.snapshot
    let native: [(String,UIImage)] = [
      ("native-screen-0-instruments", LensHUDRenderer.instruments(demo,lang:.zh,battery:86,linked:true,altitudeCurve:false)),
      ("native-screen-0-altcurve", LensHUDRenderer.instruments(demo,lang:.zh,battery:86,linked:true,altitudeCurve:true)),
      ("native-screen-1-data", LensHUDRenderer.data(demo,lang:.zh,battery:86,linked:true)),
      ("native-screen-2-map", LensHUDRenderer.map(demo,lang:.zh,heading:45,headingFromGlasses:true,tile:demoTile,battery:86))
    ]
    for (name,image) in native { if let png=image.pngData(){try? png.write(to:documents.appendingPathComponent("\(name).png"),options:.atomic)} }
    PreviewLog.note("native diagnostics captured; sample map present: \(demoTile != nil)", in: documents)
    do {
      if let configureError { throw PreviewError.timedOut("SDK configure failed before Mock enable: " + configureError) }
      // 1. Settle before touching the kit. In the sample, enable()
      //    happens from a user action seconds after launch, with
      //    configure() long since attempted in App.init; CI has no
      //    user, so the staging gives the process the same breathing
      //    room after its first frame before enabling.
      try await Task.sleep(for: .seconds(2))
      PreviewLog.note("settle done, enabling mock kit", in: documents)
      status = "正在启动 Mock Device Kit…"
      let mock = PreviewMockManager()
      mock.enable()
      PreviewLog.note("mock kit enabled", in: documents)

      // 2. Pair the simulated glasses and bring them to the worn,
      //    connected state BEFORE the model starts observing: the
      //    mock device only enters Wearables' devices stream after
      //    powerOn + unfold (Meta's mockdevice-testing skill), and
      //    the sample pairs and powers the device before any
      //    selector/session machinery starts watching.
      status = "正在配对模拟眼镜…"
      PreviewLog.note("pairing mock glasses", in: documents)
      let device = try mock.pairAndPrepare()
      PreviewLog.note("glasses paired", in: documents)
      mockDisplay = device.services.display
      PreviewLog.note("mock display assigned", in: documents)

      // 3. The sample's readiness gate, logged: linkState
      //    .connected + compatibility .compatible via
      //    deviceForIdentifier. A miss here is not fatal — the
      //    model's own streams below are the second opinion — but
      //    the log line separates "mock never became ready" from
      //    "session gate never opened".
      // SDK was configured successfully at launch; do not reconfigure.
      let ready = await mock.waitUntilDeviceIsReady(device.deviceIdentifier)
      PreviewLog.note("mock device ready=\(ready)", in: documents)

      // 5. Create the model only now: its init touches
      //    Wearables.shared, which asserts while the SDK is
      //    unconfigured (run #70 crash). The demo-flight providers
      //    are attached before observing starts, so the first
      //    render already shows the demo values.
      PreviewLog.note("creating glasses model", in: documents)
      let model = GlassesModel()
      guard model.displayRateHz == 10 else {
        throw PreviewError.timedOut("Expected 10 Hz lens target")
      }
      PreviewLog.note("lens target=\(model.displayRateHz) Hz; glasses motion target=30 Hz", in:documents)
      let flight = PreviewFlightState()
      model.snapshotProvider = {
        var value=DemoFlight.snapshot
        value.isFlying=flight.started
        return value
      }
      model.onStartFlight = {
        flight.started=true; flight.buttonVerified=true
        PreviewLog.note("start flight action received from simulated device", in: documents)
      }
      // Official Mock motion feed, not injected directly into the renderer.
      // Set the complete feed once BEFORE Motion starts. Replacing a running feed
      // did not change the actual Mock output in Build 21.
      device.services.motion.setMotionFeed(makeMockMotionFeed(heading:45))
      if let demoTile { model.seedHUDMapForPreview(demoTile) }
      model.languageProvider = { .zh }
      self.glasses = model
      PreviewLog.note("glasses model created", in: documents)
      let glasses = model

      // 6. Only now start the model observing; its normal DAT flow
      //    sees the already-connected mock device, auto-connect
      //    opens the session and starts the display. Fall back to a
      //    manual connect if auto-connect has not fired after a
      //    while.
      PreviewLog.note("observing for display connection", in: documents)
      glasses.beginObserving()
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

      // 7. Stage each lens screen, let it render, snapshot the
      //    600x600 preview view.
      PreviewLog.note("display connected", in: documents)
      status = "显示已连接，正在逐屏截图…"
      glasses.showInstruments()
      try await Task.sleep(for: .seconds(5))
      guard capture(file:"lens-screen-0-start",documents:documents) else {throw PreviewError.timedOut("Start flight screen was blank")}
      device.services.input.select()
      try await Task.sleep(for: .seconds(2))
      if !flight.started {
        // Native button has the same callback. Some Mock inputs are not
        // delivered; leave an explicit log rather than claiming a tap.
        PreviewLog.note("Mock Inputs select did not activate Start; staged flight only",in:documents)
        flight.started=true
      }
      PreviewLog.note("start button callback verified=\(flight.buttonVerified)",in:documents)
      glasses.showInstruments()
      var written: [String] = ["lens-screen-0-start"]
      // Capture the north-up map early, before the preloaded timed turn.
      glasses.showMap()
      try await Task.sleep(for:.seconds(4))
      if capture(file:"lens-screen-2-map",documents:documents) {
        written.append("lens-screen-2-map")
        PreviewLog.note("captured lens-screen-2-map",in:documents)
      }
      let before=glasses.glassesHeadingDeg
      PreviewLog.note("mock motion streaming=\(device.services.motion.isStreaming), source=\(glasses.lensHeadingReference), before=\(String(describing:before))",in:documents)
      guard let before, abs(before-45)<5 else {
        throw PreviewError.timedOut("Expected stable pre-turn heading near 45 degrees")
      }
      // The single preloaded feed has a stationary interval then a 30 degree
      // clockwise turn. Wait for the observed heading, not a replacement feed.
      var delta=0.0
      for _ in 0..<180 {
        if let heading=glasses.glassesHeadingDeg {
          delta=(heading-before+540).truncatingRemainder(dividingBy:360)-180
          if (26...45).contains(delta) { break }
        }
        try await Task.sleep(for:.milliseconds(250))
      }
      try await Task.sleep(for:.seconds(1))
      if let heading=glasses.glassesHeadingDeg {
        delta=(heading-before+540).truncatingRemainder(dividingBy:360)-180
      }
      PreviewLog.note("mock gyro after=\(String(describing:glasses.glassesHeadingDeg)), delta=\(delta), status=\(glasses.lensMotionStatus), source=\(glasses.lensHeadingReference)",in:documents)
      if (18...45).contains(delta),capture(file:"lens-screen-2-map-turned",documents:documents) {
        written.append("lens-screen-2-map-turned")
        PreviewLog.note("mock gyro verified clockwise turn \(delta) deg; unchanged GPS",in:documents)
      }
      let shots: [(file: String, label: String, settle: Double, show: () -> Void)] = [
        ("lens-screen-0-instruments", "仪表", 5.0, { glasses.showInstruments() }),
        ("lens-screen-1-data", "数据", 3.0, { glasses.showData() }),
      ]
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

      // Switch back to the default curve and capture the actual Mock
      // display once more. The previous run's initial instrument capture
      // was black even though the altitude-history mode worked later.
      glasses.toggleLensCurve()
      glasses.showInstruments()
      try await Task.sleep(for: .seconds(4))
      if capture(file: "lens-screen-0-instruments", documents: documents) {
        if !written.contains("lens-screen-0-instruments") { written.append("lens-screen-0-instruments") }
        PreviewLog.note("captured default lift curve after returning", in: documents)
      }
      let required = ["lens-screen-0-start","lens-screen-0-instruments","lens-screen-0-altcurve","lens-screen-1-data","lens-screen-2-map","lens-screen-2-map-turned"]
      guard required.allSatisfy({ written.contains($0) }) else {
        throw PreviewError.timedOut("Missing or blank official lens frames: " + required.filter{ !written.contains($0) }.joined(separator:", "))
      }

      // Exercise normal manual disconnect in the same real Mock session.
      glasses.disconnect()
      try await Task.sleep(for:.seconds(2))
      guard !glasses.displayConnected,glasses.errorMessage==nil else {throw PreviewError.timedOut("Manual disconnect did not complete cleanly: " + (glasses.errorMessage ?? "still connected"))}
      PreviewLog.note("manual disconnect verified: disconnected, no error",in:documents)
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

  /// 30 Hz sensor replay from the SDK MockMotionKit. +X is vertical on
  /// upright glasses, clockwise yaw is negative rotation about +X.
  private func makeMockMotionFeed(heading:Double)->[MWDATMockDevice.MotionSample] {
    let base=Int64(DispatchTime.now().uptimeNanoseconds)
    let angle=heading*Double.pi/180
    let field=MWDATMockDevice.Vector3(x:0,y:Float(-42*sin(angle)),z:Float(42*cos(angle)))
    let gravity=MWDATMockDevice.Vector3(x:9.81,y:0,z:0)
    let turnStart=30*30, turnEnd=turnStart+30
    return (0..<2700).map { i in
      let rate:Float = (turnStart..<turnEnd).contains(i) ? Float(-Double.pi/6):0
      return MWDATMockDevice.MotionSample(timestampNs:base+Int64(i)*33_333_333,
        accelerometer:gravity,
        gyroscope:MWDATMockDevice.Vector3(x:rate,y:0,z:0),
        magnetometer:i<turnStart ? field:nil,source:.glasses)
    }
  }

  private func capture(file: String, documents: URL) -> Bool {
    guard let view = box.view else { return false }
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 600,height: 600),format:format)
    let image = renderer.image { _ in
      view.drawHierarchy(in: CGRect(x:0,y:0,width:600,height:600), afterScreenUpdates: true)
    }
    // Reject a black/empty official surface instead of letting file size
    // alone pass the release gate. Downsample the actual captured image.
    guard let cg = image.cgImage else { return false }
    var pixels = [UInt8](repeating:0,count:16*16*4)
    let nonblank = pixels.withUnsafeMutableBytes { raw -> Bool in
      guard let canvas = CGContext(data:raw.baseAddress,width:16,height:16,bitsPerComponent:8,bytesPerRow:64,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
      canvas.draw(cg,in:CGRect(x:0,y:0,width:16,height:16))
      var count=0
      for i in stride(from:0,to:raw.count,by:4) { if max(raw[i],max(raw[i+1],raw[i+2])) > 16 { count += 1 } }
      return count > 6
    }
    guard nonblank, let data = image.pngData() else {
      PreviewLog.note("Rejected blank official capture \(file)", in: documents)
      return false
    }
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
@MainActor
private final class PreviewFlightState {
  var started=false
  var buttonVerified=false
}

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
