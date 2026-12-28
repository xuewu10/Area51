import Foundation
import MWDATCore
import MWDATDisplay
import Observation

enum VarioTestError: Error {
  case displayNotReady
}

struct RateResult: Identifiable {
  let id = UUID()
  let targetHz: Double
  let sent: Int
  let failed: Int
  let avgMs: Double
  let p95Ms: Double
  let maxMs: Double
  let achievedHz: Double
}

@Observable
@MainActor
final class DisplayTestModel {
  private(set) var isConnected: Bool = false
  private(set) var isSweeping: Bool = false
  private(set) var isLive: Bool = false
  private(set) var results: [RateResult] = []
  private(set) var liveCounter: Int = 0
  private(set) var requiresDATAppUpdate: Bool = false
  /// Known display-capable device id, used as a SpecificDeviceSelector
  /// fallback when the auto selector reports no eligible device.
  var fallbackDeviceId: DeviceIdentifier?
  var errorMessage: String?

  @ObservationIgnored private let wearables: WearablesInterface
  @ObservationIgnored private var session: DeviceSession?
  @ObservationIgnored private var display: Display?
  @ObservationIgnored private var stateToken: AnyListenerToken?
  @ObservationIgnored private var sessionStateTask: Task<Void, Never>?
  @ObservationIgnored private var sessionErrorTask: Task<Void, Never>?
  @ObservationIgnored private var displayStateTask: Task<Void, Never>?
  @ObservationIgnored private var readinessTask: Task<Void, Never>?
  @ObservationIgnored private var sweepTask: Task<Void, Never>?
  @ObservationIgnored private var liveTask: Task<Void, Never>?
  @ObservationIgnored private var pendingReady: CheckedContinuation<Bool, Never>?

  init(wearables: WearablesInterface) {
    self.wearables = wearables
  }

  // MARK: - Session lifecycle

  func connect() async {
    guard session == nil else { return }
    errorMessage = nil
    requiresDATAppUpdate = false
    do {
      let newSession = try createSessionWithFallback()
      session = newSession

      sessionStateTask = Task { [weak self] in
        for await state in newSession.stateStream() {
          guard let self, !Task.isCancelled else { return }
          switch state {
          case .started:
            self.setupDisplay(on: newSession)
          case .stopping:
            self.isConnected = false
          case .stopped:
            self.teardown()
          case .starting, .idle, .paused:
            break
          @unknown default:
            break
          }
        }
      }
      sessionErrorTask = Task { [weak self] in
        for await error in newSession.errorStream() {
          guard let self, !Task.isCancelled else { return }
          self.requiresDATAppUpdate = error == .datAppOnTheGlassesUpdateRequired
          self.errorMessage = error.localizedDescription
        }
      }
      startReadinessTimeout()
      try newSession.start()
    } catch DeviceSessionError.datAppOnTheGlassesUpdateRequired {
      requiresDATAppUpdate = true
      errorMessage = DeviceSessionError.datAppOnTheGlassesUpdateRequired.localizedDescription
      pendingReady?.resume(returning: false)
      pendingReady = nil
      teardown()
    } catch {
      errorMessage = "Failed to create session: \(error.localizedDescription)"
      pendingReady?.resume(returning: false)
      pendingReady = nil
      teardown()
    }
  }

  /// Try the auto selector first; if it reports no eligible device but we
  /// know a display-capable device id, retry against that specific device.
  private func createSessionWithFallback() throws -> DeviceSession {
    let autoSelector = AutoDeviceSelector(wearables: wearables, filter: { $0.supportsDisplay() })
    do {
      return try wearables.createSession(deviceSelector: autoSelector)
    } catch {
      guard let fallbackDeviceId else { throw error }
      return try wearables.createSession(
        deviceSelector: SpecificDeviceSelector(device: fallbackDeviceId)
      )
    }
  }

  func disconnect() {
    sweepTask?.cancel()
    liveTask?.cancel()
    isSweeping = false
    isLive = false
    if let display {
      display.stop()
    } else {
      session?.stop()
    }
  }

  private func setupDisplay(on session: DeviceSession) {
    guard display == nil else { return }
    do {
      let capability = try session.addDisplay()
      let (stream, continuation) = AsyncStream.makeStream(of: DisplayState.self)
      stateToken = capability.statePublisher.listen { state in
        continuation.yield(state)
      }
      displayStateTask = Task { [weak self] in
        for await state in stream {
          guard let self, !Task.isCancelled else { return }
          switch state {
          case .started:
            self.readinessTask?.cancel()
            self.isConnected = true
            self.pendingReady?.resume(returning: true)
            self.pendingReady = nil
          case .stopping, .stopped:
            self.isConnected = false
          case .starting:
            break
          @unknown default:
            break
          }
        }
      }
      capability.start()
      display = capability
    } catch {
      errorMessage = "Failed to start display: \(error.localizedDescription)"
      session.stop()
    }
  }

  private func startReadinessTimeout() {
    readinessTask?.cancel()
    readinessTask = Task { [weak self] in
      try? await Task.sleep(for: .seconds(15))
      guard let self, !Task.isCancelled, !self.isConnected else { return }
      self.errorMessage = "Timed out waiting for the display to become ready."
      self.pendingReady?.resume(returning: false)
      self.pendingReady = nil
      self.session?.stop()
    }
  }

  private func teardown() {
    isConnected = false
    isSweeping = false
    isLive = false
    stateToken = nil
    displayStateTask?.cancel()
    displayStateTask = nil
    sessionStateTask?.cancel()
    sessionStateTask = nil
    sessionErrorTask?.cancel()
    sessionErrorTask = nil
    readinessTask?.cancel()
    readinessTask = nil
    display = nil
    session = nil
  }

  func waitUntilReady() async -> Bool {
    if isConnected { return true }
    return await withCheckedContinuation { continuation in
      pendingReady = continuation
    }
  }

  // MARK: - Sending

  private func sendLens(counter: Int, rateHz: Double, avgMs: Double, extraLines: [String]) async throws {
    guard let display else { throw VarioTestError.displayNotReady }
    let view = FlexBox(direction: .column, spacing: 10) {
      FlexBox(direction: .column) {
        Text("VARIO TEST", style: .meta, color: .secondary)
        Text("\(counter)", style: .heading)
        Text(String(format: "%.0f Hz · avg %.0f ms", rateHz, avgMs), style: .body)
        for line in extraLines {
          Text(line, style: .body)
        }
      }
      .padding(24)
      .background(.card)

      FlexBox(direction: .row, spacing: 8, alignment: .center, crossAlignment: .center) {
        ButtonGroup {
          Button(label: "Stop", style: .primary, onClick: { [weak self] in
            Task { @MainActor in
              self?.stopAll()
            }
          })
          .actionRole(.primary)
        }
      }
    }
    try await display.send(view)
  }

  func stopAll() {
    sweepTask?.cancel()
    liveTask?.cancel()
    isSweeping = false
    isLive = false
  }

  // MARK: - Rate sweep

  func runRateSweep() {
    guard !isSweeping else { return }
    results = []
    isSweeping = true
    sweepTask = Task { [weak self] in
      guard let self else { return }
      if !self.isConnected {
        await self.connect()
        let ready = await self.waitUntilReady()
        if !ready {
          self.isSweeping = false
          return
        }
      }
      let clock = ContinuousClock()
      for rate in [1.0, 2.0, 5.0, 10.0, 20.0] {
        if Task.isCancelled { break }
        let interval = Duration.milliseconds(Int(1000.0 / rate))
        var durationsMs: [Double] = []
        var failed = 0
        var counter = 0
        let runStart = clock.now
        var nextSlot = runStart
        while clock.now < runStart.advanced(by: .seconds(10)) {
          if Task.isCancelled { break }
          counter += 1
          let sendStart = clock.now
          do {
            let avg = durationsMs.isEmpty ? 0 : durationsMs.reduce(0, +) / Double(durationsMs.count)
            try await self.sendLens(counter: counter, rateHz: rate, avgMs: avg, extraLines: [])
            let elapsed = sendStart.duration(to: clock.now)
            durationsMs.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
          } catch {
            failed += 1
          }
          nextSlot = nextSlot.advanced(by: interval)
          let now = clock.now
          if nextSlot > now {
            try? await clock.sleep(until: nextSlot)
          } else {
            nextSlot = now
          }
        }
        let totalSeconds = Double(runStart.duration(to: clock.now).components.seconds)
          + Double(runStart.duration(to: clock.now).components.attoseconds) / 1e18
        let sorted = durationsMs.sorted()
        let avg = sorted.isEmpty ? 0 : sorted.reduce(0, +) / Double(sorted.count)
        let p95 = sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))]
        let maxMs = sorted.last ?? 0
        let achieved = totalSeconds > 0 ? Double(durationsMs.count) / totalSeconds : 0
        self.results.append(
          RateResult(
            targetHz: rate,
            sent: durationsMs.count,
            failed: failed,
            avgMs: avg,
            p95Ms: p95,
            maxMs: maxMs,
            achievedHz: achieved
          )
        )
      }
      self.isSweeping = false
    }
  }

  // MARK: - Live sensor mode

  func startLive(sensor: SensorModel) {
    guard !isLive else { return }
    isLive = true
    liveCounter = 0
    liveTask = Task { [weak self] in
      guard let self else { return }
      if !self.isConnected {
        await self.connect()
        let ready = await self.waitUntilReady()
        if !ready {
          self.isLive = false
          return
        }
      }
      let clock = ContinuousClock()
      var nextSlot = clock.now
      while !Task.isCancelled {
        self.liveCounter += 1
        let lines = [
          String(format: "Climb %+.1f m/s", sensor.climbRate),
          String(format: "Alt %.0f m", sensor.gpsAltitude),
          String(format: "Speed %.0f km/h", sensor.gpsSpeedKmh),
        ]
        try? await self.sendLens(counter: self.liveCounter, rateHz: 5, avgMs: 0, extraLines: lines)
        nextSlot = nextSlot.advanced(by: .milliseconds(200))
        let now = clock.now
        if nextSlot > now {
          try? await clock.sleep(until: nextSlot)
        } else {
          nextSlot = now
        }
      }
    }
  }

  func stopLive() {
    liveTask?.cancel()
    isLive = false
  }
}
