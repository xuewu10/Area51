import AVFoundation
import Foundation
import Observation

/// Thread-safe parameters read by the audio render callback.
final class VarioToneParams: @unchecked Sendable {
  private let lock = NSLock()
  private var _frequency: Double = 0
  private var _period: Double = 0.5
  private var _duty: Double = 0.5
  private var _continuous: Bool = false
  private var _volume: Double = 0.8
  private var _enabled: Bool = false

  func update(frequency: Double, period: Double, duty: Double, continuous: Bool, volume: Double, enabled: Bool) {
    lock.lock()
    _frequency = frequency
    _period = period
    _duty = duty
    _continuous = continuous
    _volume = volume
    _enabled = enabled
    lock.unlock()
  }

  func snapshot() -> (frequency: Double, period: Double, duty: Double, continuous: Bool, volume: Double, enabled: Bool) {
    lock.lock()
    defer { lock.unlock() }
    return (_frequency, _period, _duty, _continuous, _volume, _enabled)
  }
}

/// Render-thread oscillator state, only touched inside the audio callback.
final class ToneRenderState: @unchecked Sendable {
  var phase: Double = 0
  var gatePhase: Double = 0
  var gateLevel: Double = 0
}

@Observable
@MainActor
final class VarioAudio {
  private(set) var outputRoute: String = "—"
  private(set) var isRunning: Bool = false
  var errorMessage: String?

  @ObservationIgnored private let engine = AVAudioEngine()
  @ObservationIgnored private let params = VarioToneParams()
  @ObservationIgnored private let renderState = ToneRenderState()
  @ObservationIgnored private var sourceNode: AVAudioSourceNode?

  func start() {
    guard !isRunning else { return }
    guard activateSession() else { return }

    // Render at the hardware output sample rate so the mixer never needs a
    // format conversion (a mismatch here raises an uncatchable exception).
    let hardwareRate = engine.outputNode.outputFormat(forBus: 0).sampleRate
    let sampleRate = hardwareRate > 0 ? hardwareRate : 44100
    guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1) else {
      errorMessage = "音频格式创建失败"
      return
    }
    let node = Self.makeSourceNode(format: format, params: params, state: renderState, sampleRate: sampleRate)
    sourceNode = node
    engine.attach(node)
    engine.connect(node, to: engine.mainMixerNode, format: format)
    engine.prepare()
    do {
      try engine.start()
      isRunning = true
    } catch {
      errorMessage = "音频引擎启动失败：\(error.localizedDescription)"
    }
  }

  /// The render block must be created outside the @MainActor context: a
  /// closure formed on the main actor inherits its isolation, and the
  /// runtime traps (SIGTRAP via _swift_task_checkIsolatedSwift) when the
  /// audio render thread calls it. Builds 4-6 crashed exactly this way
  /// (crash log 2026-12-06 10:06, thread 15, closure #1 in start()).
  private nonisolated static func makeSourceNode(
    format: AVAudioFormat, params: VarioToneParams, state: ToneRenderState, sampleRate: Double
  ) -> AVAudioSourceNode {
    AVAudioSourceNode(format: format) { _, _, frameCount, audioBufferList -> OSStatus in
      let p = params.snapshot()
      let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
      guard let buffer = abl.first, let samples = buffer.mData?.assumingMemoryBound(to: Float.self) else {
        return noErr
      }
      for frame in 0..<Int(frameCount) {
        var target = 0.0
        if p.enabled, p.frequency > 0 {
          if p.continuous {
            target = 1.0
          } else {
            state.gatePhase += 1.0 / sampleRate
            if state.gatePhase >= p.period { state.gatePhase -= p.period }
            target = state.gatePhase < p.period * p.duty ? 1.0 : 0.0
          }
        }
        // 4 ms gate smoothing to avoid clicks.
        let step = 1.0 / (0.004 * sampleRate)
        if state.gateLevel < target {
          state.gateLevel = min(target, state.gateLevel + step)
        } else if state.gateLevel > target {
          state.gateLevel = max(target, state.gateLevel - step)
        }
        state.phase += 2 * Double.pi * p.frequency / sampleRate
        if state.phase > 2 * Double.pi { state.phase -= 2 * Double.pi }
        samples[frame] = Float(sin(state.phase) * state.gateLevel * 0.5 * p.volume)
      }
      return noErr
    }
  }

  func stop() {
    engine.stop()
    if let sourceNode {
      engine.detach(sourceNode)
    }
    sourceNode = nil
    isRunning = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }

  /// Map climb rate to classic vario audio: beeps get faster and higher with
  /// climb; steady low tone in sink; silence in the dead band. v1.5.1: the
  /// climb and sink tones have independent switches, and the dead band's
  /// climb onset comes from the settings （窄/标准/宽 → 0.1/0.2/0.3 m/s).
  func update(climbRate: Double, sinkThreshold: Double, climbOnset: Double,
              volume: Double, enabled: Bool, climbEnabled: Bool, sinkEnabled: Bool) {
    if climbEnabled, climbRate >= climbOnset {
      let frequency = min(1800, 550 + 190 * climbRate)
      let period = max(0.11, min(0.55, 0.55 - 0.085 * climbRate))
      params.update(frequency: frequency, period: period, duty: 0.5, continuous: false, volume: volume, enabled: enabled)
    } else if sinkEnabled, climbRate <= sinkThreshold {
      params.update(frequency: 320, period: 1, duty: 1, continuous: true, volume: volume, enabled: enabled)
    } else {
      params.update(frequency: 0, period: 0.5, duty: 0.5, continuous: false, volume: volume, enabled: enabled)
    }
  }

  private func activateSession() -> Bool {
    let session = AVAudioSession.sharedInstance()
    // Bluetooth routes (glasses over HFP/A2DP) can reject some category
    // option combinations with OSStatus -50; walk down to plainer configs.
    let configs: [(AVAudioSession.Category, AVAudioSession.CategoryOptions, String)] = [
      (.playback, [.allowBluetoothA2DP], "playback+A2DP"),
      (.playback, [], "playback"),
      (.playAndRecord, [.allowBluetoothHFP, .allowBluetoothA2DP, .defaultToSpeaker], "playAndRecord+BT"),
      (.ambient, [], "ambient"),
    ]
    var lastError: Error?
    for (category, options, name) in configs {
      do {
        try session.setCategory(category, mode: .default, options: options)
        try session.setActive(true)
        outputRoute = "\(session.currentRoute.outputs.first?.portName ?? "—") · \(name)"
        return true
      } catch {
        lastError = error
      }
    }
    errorMessage = "音频会话启动失败：\(lastError?.localizedDescription ?? "unknown")"
    return false
  }
}
