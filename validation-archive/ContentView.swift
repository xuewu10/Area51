import SwiftUI

struct ContentView: View {
  let wearablesModel: WearablesModel
  let displayModel: DisplayTestModel
  let sensorModel: SensorModel
  let audio: AudioBeep

  private var appVersion: String {
    let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    return "v\(short) (build \(build))"
  }

  var body: some View {
    NavigationStack {
      List {
        Section {
          LabeledContent("版本", value: appVersion)
        }

        Section("眼镜连接") {
          LabeledContent("注册状态", value: wearablesModel.isRegistered ? "已注册" : String(describing: wearablesModel.registrationState))
          LabeledContent("设备", value: wearablesModel.deviceSummary)
          LabeledContent("佩戴状态", value: wearablesModel.donStateText)
          LabeledContent("可用设备", value: wearablesModel.hasActiveDevice ? "有" : "无（未佩戴或显示被占用）")
          LabeledContent("镜片会话", value: displayModel.isConnected ? "已连接" : "未连接")
          if !wearablesModel.isRegistered && wearablesModel.registrationState != .registering {
            Button("连接眼镜（注册）") {
              Task { await wearablesModel.connect() }
            }
          }
          if displayModel.isConnected {
            Button("断开镜片会话", role: .destructive) {
              displayModel.disconnect()
            }
          } else {
            Button("建立镜片会话") {
              Task { await displayModel.connect() }
            }
            .disabled(!wearablesModel.displayDeviceReady)
          }
          if wearablesModel.requiresFirmwareUpdate {
            Button("更新眼镜固件") { wearablesModel.openFirmwareUpdate() }
          }
          if displayModel.requiresDATAppUpdate {
            Button("更新眼镜 DAT 程序") { wearablesModel.openDATGlassesAppUpdate() }
          }
        }

        Section("刷新率测试") {
          Text("依次以 1/2/5/10/20 Hz 向镜片发数字，每档 10 秒，记录每次发送耗时。")
            .font(.footnote)
            .foregroundStyle(.secondary)
          if displayModel.isSweeping {
            HStack {
              ProgressView()
              Text("测试中…看镜片数字")
            }
            Button("停止测试", role: .destructive) { displayModel.stopAll() }
          } else {
            Button("开始刷新率测试") { displayModel.runRateSweep() }
          }
          ForEach(displayModel.results) { result in
            VStack(alignment: .leading, spacing: 2) {
              Text(String(format: "目标 %.0f Hz · 实际 %.1f Hz", result.targetHz, result.achievedHz))
                .font(.headline)
              Text(String(format: "成功 %d · 失败 %d · 平均 %.0f ms · p95 %.0f ms · 最大 %.0f ms",
                          result.sent, result.failed, result.avgMs, result.p95Ms, result.maxMs))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
          }
        }

        Section("传感器（手机）") {
          LabeledContent("气压计", value: sensorModel.altimeterAvailable ? "可用" : "不可用")
          LabeledContent("升降率", value: String(format: "%+.1f m/s", sensorModel.climbRate))
          LabeledContent("相对高度", value: String(format: "%.1f m", sensorModel.relativeAltitude))
          LabeledContent("GPS 高度", value: String(format: "%.0f m", sensorModel.gpsAltitude))
          LabeledContent("GPS 速度", value: String(format: "%.0f km/h", sensorModel.gpsSpeedKmh))
          LabeledContent("GPS 精度", value: sensorModel.gpsAccuracy >= 0 ? String(format: "%.0f m", sensorModel.gpsAccuracy) : "—")
          Button("启动传感器") { sensorModel.start() }
        }

        Section("镜片实时模式") {
          Text("把升降率/高度/速度以 5 Hz 发到镜片。镜片上有 Stop 按钮，捏合手环可停——顺带验证手环点击回传。")
            .font(.footnote)
            .foregroundStyle(.secondary)
          if displayModel.isLive {
            LabeledContent("已发送", value: "\(displayModel.liveCounter) 帧")
            Button("停止实时模式", role: .destructive) { displayModel.stopLive() }
          } else {
            Button("开始实时模式") { displayModel.startLive(sensor: sensorModel) }
          }
        }

        Section("声音测试") {
          LabeledContent("输出设备", value: audio.outputRoute)
          Button("响一声（880 Hz）") { audio.beep() }
          if audio.isPlaying {
            Button("停止 vario 演示", role: .destructive) { audio.stopDemo() }
          } else {
            Button("vario 升降音演示") { audio.varioDemo() }
          }
        }
      }
      .navigationTitle("Vario 验证")
      .onAppear { displayModel.fallbackDeviceId = wearablesModel.displayDeviceId }
      .onChange(of: wearablesModel.displayDeviceId) { _, newValue in
        displayModel.fallbackDeviceId = newValue
      }
      .alert("出错了", isPresented: Binding(
        get: { displayModel.errorMessage != nil || wearablesModel.errorMessage != nil || audio.errorMessage != nil },
        set: { if !$0 { displayModel.errorMessage = nil; wearablesModel.errorMessage = nil; audio.errorMessage = nil } }
      )) {
        Button("好") {
          displayModel.errorMessage = nil
          wearablesModel.errorMessage = nil
          audio.errorMessage = nil
        }
      } message: {
        Text(displayModel.errorMessage ?? wearablesModel.errorMessage ?? audio.errorMessage ?? "")
      }
    }
  }
}
