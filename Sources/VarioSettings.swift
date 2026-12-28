import Foundation
import Observation

/// UI language for the phone UI (and the lens screens, which follow
/// it). v1.5.1: added for the finalized preview's 中文/English switch;
/// English labels use the Flyskyhy terms.
enum AppLanguage: String, CaseIterable, Identifiable {
  case zh
  case en

  var id: String { rawValue }
}

@Observable
@MainActor
final class VarioSettings {
  /// Climb-rate sensitivity, three levels per the finalized preview
  /// （低/中/高， default 中）. Before v1.5.1 the levels were named
  /// 极灵敏/标准/平滑 with 极灵敏 as the default; the stored value is
  /// migrated on init （极灵敏→高， 标准→中， 平滑→低）.
  enum Sensitivity: String, CaseIterable, Identifiable {
    case low = "低"
    case medium = "中"
    case high = "高"

    var id: String { rawValue }

    /// Base least-squares window for climb-rate estimation, seconds.
    /// A more sensitive level integrates over a shorter window.
    var window: Double {
      switch self {
      case .high: return 0.4
      case .medium: return 0.8
      case .low: return 1.4
      }
    }
  }

  /// Smoothing （平滑阻尼） time constant for the climb-rate EMA,
  /// seconds. Preview values 0.3 / 0.6 / 1.0 / 1.5, default 0.6.
  enum Smoothing: Double, CaseIterable, Identifiable {
    case s03 = 0.3
    case s06 = 0.6
    case s10 = 1.0
    case s15 = 1.5

    var id: Double { rawValue }
    var label: String { String(format: "%.1f s", rawValue) }
  }

  /// Audio dead band: climb rates below the onset stay silent.
  /// （窄/标准/宽， default 标准. The sink side of the band is the
  /// sink threshold itself.)
  enum DeadBand: String, CaseIterable, Identifiable {
    case narrow = "窄"
    case standard = "标准"
    case wide = "宽"

    var id: String { rawValue }

    /// Climb rate (m/s) at or above which the climb tone starts.
    var climbOnset: Double {
      switch self {
      case .narrow: return 0.1
      case .standard: return 0.2
      case .wide: return 0.3
      }
    }
  }

  var sensitivity: Sensitivity {
    didSet { defaults.set(sensitivity.rawValue, forKey: "sensitivity") }
  }
  /// Barometric sensitivity slider, 0–100 (%), default 75. Scales the
  /// sensitivity window: 100 % → 0.5× (twitchier), 0 % → 1.5×
  /// (smoother). See VarioModel.effectiveWindow.
  var baroSensitivity: Double {
    didSet { defaults.set(baroSensitivity, forKey: "baroSensitivity") }
  }
  var smoothing: Smoothing {
    didSet { defaults.set(smoothing.rawValue, forKey: "smoothingTau") }
  }
  /// Sink tone sounds below this climb rate (m/s, negative). The UI
  /// offers four steps (−1.0/−1.5/−2.0/−2.5); default −2.0 since
  /// v1.5.1 (was −1.5 before).
  var sinkThreshold: Double {
    didSet { defaults.set(sinkThreshold, forKey: "sinkThreshold") }
  }
  var volume: Double {
    didSet { defaults.set(volume, forKey: "volume") }
  }
  var audioEnabled: Bool {
    didSet { defaults.set(audioEnabled, forKey: "audioEnabled") }
  }
  /// Climb beeps on/off (independent of the sink tone), v1.5.1.
  var climbToneEnabled: Bool {
    didSet { defaults.set(climbToneEnabled, forKey: "climbToneEnabled") }
  }
  /// Sink tone on/off (independent of the climb beeps), v1.5.1.
  var sinkToneEnabled: Bool {
    didSet { defaults.set(sinkToneEnabled, forKey: "sinkToneEnabled") }
  }
  var deadBand: DeadBand {
    didSet { defaults.set(deadBand.rawValue, forKey: "deadBand") }
  }
  var language: AppLanguage {
    didSet { defaults.set(language.rawValue, forKey: "language") }
  }
  /// Target glasses display refresh rate on the ground and in flight.
  var displayRateHz: Double {
    didSet { defaults.set(displayRateHz, forKey: "displayRateHz") }
  }

  @ObservationIgnored private let defaults = UserDefaults.standard

  init() {
    // Sensitivity with legacy-name migration (pre-1.5.1 raw values).
    switch defaults.string(forKey: "sensitivity") {
    case "高", "极灵敏": sensitivity = .high
    case "低", "平滑": sensitivity = .low
    default: sensitivity = .medium
    }
    baroSensitivity = defaults.object(forKey: "baroSensitivity") as? Double ?? 75
    smoothing = Smoothing(rawValue: defaults.object(forKey: "smoothingTau") as? Double ?? 0.6) ?? .s06
    sinkThreshold = defaults.object(forKey: "sinkThreshold") as? Double ?? -2.0
    volume = defaults.object(forKey: "volume") as? Double ?? 0.8
    audioEnabled = defaults.object(forKey: "audioEnabled") as? Bool ?? true
    climbToneEnabled = defaults.object(forKey: "climbToneEnabled") as? Bool ?? true
    sinkToneEnabled = defaults.object(forKey: "sinkToneEnabled") as? Bool ?? true
    deadBand = DeadBand(rawValue: defaults.string(forKey: "deadBand") ?? "") ?? .standard
    language = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "") ?? .zh
    // Build 22 honors the requested 10 Hz default on upgrade, then retains later choices.
    if defaults.bool(forKey: "displayRate10HzMigrated") {
      displayRateHz = defaults.object(forKey: "displayRateHz") as? Double == 5 ? 5 : 10
    } else {
      displayRateHz = 10
      defaults.set(10.0, forKey: "displayRateHz")
      defaults.set(true, forKey: "displayRate10HzMigrated")
    }
  }
}
