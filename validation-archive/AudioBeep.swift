import AVFoundation
import Foundation
import Observation

@Observable
@MainActor
final class AudioBeep {
  private(set) var isPlaying: Bool = false
  private(set) var outputRoute: String = "—"
  var errorMessage: String?

  @ObservationIgnored private let engine = AVAudioEngine()
  @ObservationIgnored private let player = AVAudioPlayerNode()
  @ObservationIgnored private var demoTask: Task<Void, Never>?

  /// Buffers must match the player node's output format exactly; scheduling a
  /// mismatched buffer raises an exception and crashes. Pin the player to a
  /// fixed mono format and let the mixer convert to the hardware format.
  @ObservationIgnored private let toneFormat = AVAudioFormat(
    standardFormatWithSampleRate: 44100,
    channels: 1
  )!

  init() {
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: toneFormat)
  }

  private func activateSession() -> Bool {
    let session = AVAudioSession.sharedInstance()
    // Bluetooth routes (glasses over HFP/A2DP) can reject some category
    // option combinations with OSStatus -50; walk down to plainer configs.
    let configs: [(AVAudioSession.Category, AVAudioSession.CategoryOptions, String)] = [
      (.playback, [.allowBluetoothA2DP], "playback+A2DP"),
      (.playback, [], "playback"),
      (.playAndRecord, [.allowBluetooth, .allowBluetoothA2DP, .defaultToSpeaker], "playAndRecord+BT"),
      (.ambient, [], "ambient"),
    ]
    var lastError: Error?
    var activated = false
    for (category, options, name) in configs {
      do {
        try session.setCategory(category, mode: .default, options: options)
        try session.setActive(true)
        outputRoute = "\(session.currentRoute.outputs.first?.portName ?? "—") · \(name)"
        activated = true
        break
      } catch {
        lastError = error
      }
    }
    guard activated else {
      errorMessage = "音频会话启动失败：\(lastError?.localizedDescription ?? "unknown")"
      return false
    }
    if !engine.isRunning {
      engine.prepare()
      do {
        try engine.start()
      } catch {
        errorMessage = "音频引擎启动失败：\(error.localizedDescription)"
        return false
      }
    }
    return true
  }

  private func toneBuffer(frequency: Double, duration: Double) -> AVAudioPCMBuffer? {
    let sampleRate = toneFormat.sampleRate
    let frameCount = AVAudioFrameCount(sampleRate * duration)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: toneFormat, frameCapacity: frameCount) else { return nil }
    buffer.frameLength = frameCount
    guard let samples = buffer.floatChannelData?[0] else { return nil }
    for frame in 0..<Int(frameCount) {
      let t = Double(frame) / sampleRate
      let envelope = min(1.0, min(t, duration - t) * 50)
      samples[frame] = Float(sin(2 * Double.pi * frequency * t) * 0.5 * envelope)
    }
    return buffer
  }

  func beep() {
    guard activateSession() else { return }
    guard let buffer = toneBuffer(frequency: 880, duration: 0.25) else { return }
    Task {
      await player.scheduleBuffer(buffer, at: nil, options: [])
      player.play()
    }
  }

  /// Simulates a vario: beeps get faster and higher as climb increases, then a sink tone.
  func varioDemo() {
    stopDemo()
    guard activateSession() else { return }
    isPlaying = true
    demoTask = Task { [weak self] in
      guard let self else { return }
      let climbSteps: [(freq: Double, gapMs: Int)] = [
        (660, 500), (740, 400), (830, 320), (930, 250), (1040, 190), (1170, 140),
      ]
      for step in climbSteps {
        for _ in 0..<4 {
          if Task.isCancelled { return }
          if let buffer = self.toneBuffer(frequency: step.freq, duration: 0.09) {
            await self.player.scheduleBuffer(buffer, at: nil, options: [])
            self.player.play()
          }
          try? await Task.sleep(for: .milliseconds(step.gapMs))
        }
      }
      if let sink = self.toneBuffer(frequency: 330, duration: 0.8) {
        await self.player.scheduleBuffer(sink, at: nil, options: [])
        self.player.play()
      }
      try? await Task.sleep(for: .seconds(1))
      self.isPlaying = false
    }
  }

  func stopDemo() {
    demoTask?.cancel()
    demoTask = nil
    isPlaying = false
    player.stop()
  }
}
