import Foundation
import MWDATCore
import Observation

@Observable
@MainActor
final class WearablesModel {
  private(set) var registrationState: RegistrationState
  private(set) var displayDeviceReady: Bool = false
  private(set) var deviceSummary: String = "No device"
  private(set) var donStateText: String = "—"
  private(set) var hasActiveDevice: Bool = false
  private(set) var displayDeviceId: DeviceIdentifier?
  private(set) var requiresFirmwareUpdate: Bool = false
  var errorMessage: String?

  var isRegistered: Bool { registrationState == .registered }

  @ObservationIgnored private let wearables: WearablesInterface
  @ObservationIgnored private var registrationTask: Task<Void, Never>?
  @ObservationIgnored private var deviceTask: Task<Void, Never>?
  @ObservationIgnored private var activeDeviceTask: Task<Void, Never>?
  @ObservationIgnored private var donPollTask: Task<Void, Never>?
  @ObservationIgnored private var currentDeviceIds: [DeviceIdentifier] = []
  @ObservationIgnored private var linkStateTokens: [DeviceIdentifier: AnyListenerToken] = [:]
  @ObservationIgnored private var compatibilityTokens: [DeviceIdentifier: AnyListenerToken] = [:]
  @ObservationIgnored private lazy var monitorSelector = AutoDeviceSelector(
    wearables: wearables,
    filter: { $0.supportsDisplay() }
  )

  init(wearables: WearablesInterface) {
    self.wearables = wearables
    self.registrationState = wearables.registrationState
    observe()
  }

  private func observe() {
    registrationTask = Task { [weak self] in
      guard let wearables = self?.wearables else { return }
      for await state in wearables.registrationStateStream() {
        guard let self, !Task.isCancelled else { return }
        self.registrationState = state
      }
    }
    deviceTask = Task { [weak self] in
      guard let wearables = self?.wearables else { return }
      for await deviceIds in wearables.devicesStream() {
        guard let self, !Task.isCancelled else { return }
        self.currentDeviceIds = deviceIds
        self.reconcileDeviceListeners(deviceIds: deviceIds)
        self.refreshDeviceState()
      }
    }
    activeDeviceTask = Task { [weak self] in
      guard let self else { return }
      for await deviceId in monitorSelector.activeDeviceStream() {
        guard !Task.isCancelled else { return }
        self.hasActiveDevice = deviceId != nil
      }
    }
    // donState has no public listener in the samples; poll it for diagnostics.
    donPollTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .seconds(2))
        guard let self, !Task.isCancelled else { return }
        self.refreshDeviceState()
      }
    }
  }

  /// Link-state and compatibility listeners are tied to `Device` instances, so
  /// they must be added when an identifier appears and canceled when it leaves.
  /// Without them the UI never sees link-state changes, because the devices
  /// stream only emits when the identifier list itself changes.
  private func reconcileDeviceListeners(deviceIds: [DeviceIdentifier]) {
    let deviceSet = Set(deviceIds)

    for deviceId in linkStateTokens.keys where !deviceSet.contains(deviceId) {
      if let token = linkStateTokens.removeValue(forKey: deviceId) {
        Task { await token.cancel() }
      }
    }
    for deviceId in compatibilityTokens.keys where !deviceSet.contains(deviceId) {
      if let token = compatibilityTokens.removeValue(forKey: deviceId) {
        Task { await token.cancel() }
      }
    }

    for deviceId in deviceIds {
      guard let device = wearables.deviceForIdentifier(deviceId) else { continue }
      if linkStateTokens[deviceId] == nil {
        linkStateTokens[deviceId] = device.addLinkStateListener { [weak self] _ in
          Task { @MainActor [weak self] in
            self?.refreshDeviceState()
          }
        }
      }
      if compatibilityTokens[deviceId] == nil {
        compatibilityTokens[deviceId] = device.addCompatibilityListener { [weak self] _ in
          Task { @MainActor [weak self] in
            self?.refreshDeviceState()
          }
        }
      }
    }
  }

  private func refreshDeviceState() {
    var ready = false
    var firmware = false
    var summary = "No device"
    var donText = "—"
    var foundDisplayId: DeviceIdentifier?
    for deviceId in currentDeviceIds {
      guard let device = wearables.deviceForIdentifier(deviceId) else { continue }
      if device.compatibility() == .deviceUpdateRequired {
        firmware = true
      }
      if device.supportsDisplay() {
        foundDisplayId = deviceId
        summary = "\(device.nameOrId()) · \(device.linkState) · \(device.compatibility())"
        donText = String(describing: device.donState)
        if device.linkState == .connected && device.compatibility() == .compatible {
          ready = true
        }
      }
    }
    displayDeviceReady = ready
    requiresFirmwareUpdate = firmware
    deviceSummary = summary
    donStateText = donText
    displayDeviceId = foundDisplayId
  }

  func connect() async {
    guard registrationState != .registering, registrationState != .registered else { return }
    do {
      try await wearables.startRegistration()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func disconnect() async {
    do {
      try await wearables.startUnregistration()
    } catch {
      errorMessage = error.localizedDescription
    }
  }

  func openFirmwareUpdate() {
    Task {
      do {
        try await wearables.openFirmwareUpdate()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }

  func openDATGlassesAppUpdate() {
    Task {
      do {
        try await wearables.openDATGlassesAppUpdate()
      } catch {
        errorMessage = error.localizedDescription
      }
    }
  }
}
