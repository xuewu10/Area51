import MWDATCore
import SwiftUI

@main
struct VarioValidationApp: App {
  @State private var wearablesModel: WearablesModel
  @State private var displayModel: DisplayTestModel
  @State private var sensorModel = SensorModel()
  @State private var audio = AudioBeep()

  init() {
    do {
      try Wearables.configure()
    } catch {
      NSLog("[VarioValidation] Wearables.configure failed: \(error)")
    }
    let wearables = Wearables.shared
    _wearablesModel = State(wrappedValue: WearablesModel(wearables: wearables))
    _displayModel = State(wrappedValue: DisplayTestModel(wearables: wearables))
  }

  var body: some Scene {
    WindowGroup {
      ContentView(
        wearablesModel: wearablesModel,
        displayModel: displayModel,
        sensorModel: sensorModel,
        audio: audio
      )
      .onOpenURL { url in
        Task {
          do {
            _ = try await Wearables.shared.handleUrl(url)
          } catch {
            NSLog("[VarioValidation] handleUrl failed: \(error)")
          }
        }
      }
    }
  }
}
