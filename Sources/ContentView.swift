import SwiftUI

// v1.5.0 (build 18): phone UI redesigned to match the approved
// 「软件预览」 Space preview (Lynx Vario tab), which the user signed
// off on 2026-12-26. Fixed dark theme: the screen background is the
// preview's three-stop vertical gradient (#0F172A -> #111827 55% ->
// #1E1B4B); the connection card uses its 135° slate->indigo gradient
// (#1E293B -> #312E81); stat tiles are #1B2129 cards whose top color
// bar is picked by tile ordinal (3-color cycle #38BDF8/#A78BFA/
// #34D399 on the narrow layout, 5-color cycle adding #FBBF24/
// #F472B6 on the wide Duo layout, exactly like the preview's CSS);
// the start-flight button uses the preview's rose->orange gradient
// (#E11D48 -> #EA580C); on the wide layout the hero numbers and the
// climb chart sit side by side like the preview's Duo demo.
// All data, actions and the width breakpoint (>= 500 pt -> 5
// columns) are unchanged from v1.4.x, and GlassesModel (lens
// screens, de-jitter fix) is untouched.

// MARK: - Preview palette (values copied from the Space preview CSS)

extension Color {
  init(hex: UInt32) {
    self.init(
      .sRGB,
      red: Double((hex >> 16) & 0xFF) / 255,
      green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255,
      opacity: 1
    )
  }
}

enum VarioTheme {
  static let textPrimary = Color(hex: 0xF2F5F7)
  static let labelGray = Color(hex: 0x8B99A8)
  static let valueLight = Color(hex: 0xCFE0EE)
  static let accent = Color(hex: 0x0891B2)
  static let cardFill = Color(hex: 0x1B2129)
  static let cardBorder = Color(hex: 0x2A333F)
  static let divider = Color(hex: 0x262E38)
  static let screenTop = Color(hex: 0x0F172A)

  static let screenGradient = LinearGradient(
    stops: [
      Gradient.Stop(color: Color(hex: 0x0F172A), location: 0),
      Gradient.Stop(color: Color(hex: 0x111827), location: 0.55),
      Gradient.Stop(color: Color(hex: 0x1E1B4B), location: 1),
    ],
    startPoint: .top,
    endPoint: .bottom
  )

  static let connectionGradient = LinearGradient(
    colors: [Color(hex: 0x1E293B), Color(hex: 0x312E81)],
    startPoint: .topLeading,
    endPoint: .bottomTrailing
  )

  static let flyGradient = LinearGradient(
    colors: [Color(hex: 0xE11D48), Color(hex: 0xEA580C)],
    startPoint: .leading,
    endPoint: .trailing
  )

  // Tile top-bar colors by ordinal: 3-color cycle on the narrow
  // (folded / regular iPhone) grid, 5-color cycle on the wide Duo
  // grid — the preview's Duo rule cycles 5 colors regardless of the
  // folded state, so color follows the tile's position, not its
  // data type.
  static let tileAccentsNarrow: [Color] = [
    Color(hex: 0x38BDF8), Color(hex: 0xA78BFA), Color(hex: 0x34D399),
  ]
  static let tileAccentsWide: [Color] = [
    Color(hex: 0x38BDF8), Color(hex: 0xA78BFA), Color(hex: 0x34D399),
    Color(hex: 0xFBBF24), Color(hex: 0xF472B6),
  ]
}

/// Row chrome for the card-style rows: transparent background so the
/// screen gradient shows around the cards, no separators.
struct CardRow: ViewModifier {
  func body(content: Content) -> some View {
    content
      .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
      .listRowBackground(Color.clear)
      .listRowSeparator(.hidden)
  }
}

/// The preview's settings-card look: #1B2129 fill, 1 pt #2A333F
/// border, 12 pt corners.
private struct SettingsCardStyle: ViewModifier {
  func body(content: Content) -> some View {
    content
      .background(VarioTheme.cardFill, in: RoundedRectangle(cornerRadius: 12))
      .overlay {
        RoundedRectangle(cornerRadius: 12)
          .strokeBorder(VarioTheme.cardBorder, lineWidth: 1)
      }
  }
}

private extension View {
  func settingsCard() -> some View {
    modifier(SettingsCardStyle())
  }
}

struct ContentView: View {
  let vario: VarioModel
  let audio: VarioAudio
  let glasses: GlassesModel

  // v1.5.1: the main screen shows data only; every setting lives in
  // the panel behind the bottom 「设置」 button.
  @State private var showSettings = false
  @State private var calibrateText = ""

  private var lang: AppLanguage { vario.settings.language }
  private func tx(_ zh: String, _ en: String) -> String { lang == .en ? en : zh }

  // v1.4.1: dashboard grid column count is driven by the actual view
  // width, NOT by horizontalSizeClass. On the iPhone Duo the unfolded
  // portrait window still reports .compact (verified on device with
  // build 15, 2026-12-26), so the v1.4.0 size-class switch never fired
  // and the grid stayed at 3 columns when unfolded. Every current
  // iPhone is <= 440 pt wide in portrait while the unfolded Duo is far
  // wider, so 500 pt is a safe threshold: 3 columns below it (unchanged
  // from v1.3.0 on every iPhone, Duo folded included), 5 above it.
  private func dashboardColumns(for width: CGFloat) -> [GridItem] {
    let count = width >= 500 ? 5 : 3
    return Array(repeating: GridItem(.flexible()), count: count)
  }

  private var appVersion: String {
    let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
    let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?"
    return "v\(short) (build \(build))"
  }

  var body: some View {
    NavigationStack {
      GeometryReader { proxy in
      List {
        // Connection card pinned to the top (v1.3.0, approved preview;
        // v1.5.0 restyles it with the preview's gradient card): status
        // dot + one-line status, device line, three state chips, and
        // connect / disconnect / reset all live in this card.
        Section {
          connectionCard
            .modifier(CardRow())
        }

        Section {
          infoCard(width: proxy.size.width)
            .modifier(CardRow())
        }

        Section {
          heroAndChart(width: proxy.size.width)
            .modifier(CardRow())
          altitudeChartCard
            .modifier(CardRow())
          tilesGrid(width: proxy.size.width)
            .modifier(CardRow())
          speedChartCard
            .modifier(CardRow())

          if vario.isFlying {
            VStack(spacing: 0) {
              infoRow("最大上升 / 下沉", String(format: "%+.1f / %+.1f m/s", vario.maxClimb, vario.maxSink))
              cardDivider
              infoRow("高度增益", String(format: "%.0f m", vario.altitudeGain))
            }
            .padding(.horizontal, 13)
            .settingsCard()
            .modifier(CardRow())
          }
          if !vario.barometerAvailable {
            Text("此设备没有气压计，升降率不可用。")
              .foregroundStyle(Color(hex: 0xFF9D94))
              .modifier(CardRow())
          }
        } header: {
          sectionHeader(tx("飞行仪表", "Flight instruments"))
        }

        // Bluetooth + clock + heading status row (finalized
        // preview's bottom status strip).
        Section {
          statusRow
            .modifier(CardRow())
        }

        Section {
          VStack(spacing: 10) {
            if vario.isFlying {
              FlyButton(title: tx("结束飞行", "End flight")) {
                vario.stopFlight()
              }
            } else {
              FlyButton(title: tx("开始飞行", "Start flight")) {
                vario.startFlight()
              }
            }
          }
          .modifier(CardRow())
        } header: {
          sectionHeader(tx("飞行", "Flight"))
        }

        settingsButtonSection

        if showSettings {
          languageSettingsSection
          calibrateSettingsSection
          soundSettingsSection
          sensitivitySettingsSection
        }

        Section {
          if vario.recorder.flights.isEmpty {
            Text("还没有飞行记录")
              .foregroundStyle(VarioTheme.labelGray)
              .modifier(CardRow())
          }
          ForEach(vario.recorder.flights) { flight in
            // v1.5.1: tapping a record opens the track replay (2D +
            // 3D); the IGC share action moved into the replay view.
            NavigationLink {
              FlightReplayView(recorder: vario.recorder, flight: flight, language: lang)
            } label: {
              HStack {
                VStack(alignment: .leading, spacing: 2) {
                  Text(flight.startTime.formatted(date: .abbreviated, time: .shortened))
                    .foregroundStyle(VarioTheme.textPrimary)
                  Text(String(format: "%@ · %@ %+.1f · %.1f km", clock(flight.duration), tx("上升", "climb"), flight.maxClimb, flight.distanceKm))
                    .font(.caption)
                    .foregroundStyle(VarioTheme.labelGray)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                  .font(.title3)
                  .foregroundStyle(Color(hex: 0x38BDF8))
              }
            }
            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
            .listRowBackground(
              RoundedRectangle(cornerRadius: 12)
                .fill(VarioTheme.cardFill)
                .padding(.vertical, 1)
            )
            .listRowSeparator(.hidden)
          }
          .onDelete { offsets in
            for index in offsets {
              vario.recorder.delete(vario.recorder.flights[index])
            }
          }
        } header: {
          sectionHeader(tx("飞行记录", "Flight records"))
        }
      }
      .listStyle(.plain)
      .scrollContentBackground(.hidden)
      .background(VarioTheme.screenGradient)
      .tint(VarioTheme.accent)
      .navigationTitle("Lynx Vario")
      .toolbarBackground(VarioTheme.screenTop, for: .navigationBar)
      .toolbarBackground(.visible, for: .navigationBar)
      .toolbarColorScheme(.dark, for: .navigationBar)
      .alert("出错了", isPresented: Binding(
        get: { glasses.errorMessage != nil || audio.errorMessage != nil },
        set: { if !$0 { glasses.errorMessage = nil; audio.errorMessage = nil } }
      )) {
        Button("好") {
          glasses.errorMessage = nil
          audio.errorMessage = nil
        }
      } message: {
        Text(glasses.errorMessage ?? audio.errorMessage ?? "")
      }
      .sheet(item: Binding(
        get: { vario.lastSummary },
        set: { if $0 == nil { vario.dismissSummary() } }
      )) { summary in
        VStack(spacing: 16) {
          Text("飞行结束")
            .font(.title2.bold())
          Text(String(format: "时长 %@ · 最大上升 %+.1f m/s · 最大下沉 %+.1f m/s", clock(summary.duration), summary.maxClimb, summary.maxSink))
          Text(String(format: "高度增益 %.0f m · 距离 %.1f km", summary.altitudeGain, summary.distanceKm))
          ShareLink(item: vario.recorder.fileURL(for: summary)) {
            Label("导出 IGC", systemImage: "square.and.arrow.up")
          }
          Button("完成") {
            vario.dismissSummary()
          }
          .buttonStyle(.borderedProminent)
        }
        .padding()
        .presentationDetents([.medium])
      }
      }
    }
    .preferredColorScheme(.dark)
  }

  // MARK: - Status row, history charts, settings (v1.5.1)

  /// Bluetooth state + live clock + GPS-course heading, the
  /// finalized preview's status strip under the data tiles.
  private var statusRow: some View {
    HStack(spacing: 8) {
      Image(systemName: "antenna.radiowaves.left.and.right")
        .foregroundStyle(glasses.displayConnected ? Color(hex: 0x4ADE80) : VarioTheme.labelGray)
      Text(glasses.displayConnected ? tx("蓝牙已连接", "Bluetooth connected") : tx("蓝牙未连接", "Bluetooth off"))
        .font(.subheadline)
        .foregroundStyle(VarioTheme.textPrimary)
      Spacer()
      TimelineView(.periodic(from: .now, by: 1)) { context in
        Text(context.date, format: .dateTime.hour().minute().second())
          .font(.subheadline.weight(.semibold).monospacedDigit())
          .foregroundStyle(VarioTheme.textPrimary)
      }
      Spacer()
      Image(systemName: "location.north.line.fill")
        .foregroundStyle(VarioTheme.accent)
      Text(headingText)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(VarioTheme.textPrimary)
    }
    .padding(13)
    .settingsCard()
  }

  private var headingText: String {
    guard let course = vario.courseDeg else { return "—" }
    return String(format: "%.0f° %@", course, GlassesModel.compass8(course, language: lang))
  }

  /// Altitude-history chart under the hero numbers: sky-blue trace
  /// with the window's min/max labelled (preview screen-1 curve in
  /// its altitude mode, phone-side).
  private var altitudeChartCard: some View {
    VStack(spacing: 4) {
      HStack {
        Text(tx("高度历史", "Altitude history"))
          .font(.caption.weight(.semibold))
          .foregroundStyle(VarioTheme.labelGray)
        Spacer()
        if let maxAlt = vario.altitudeHistory.map(\.v).max() {
          Text(String(format: "MAX %.0f m", maxAlt))
            .font(.caption2)
            .foregroundStyle(Color(hex: 0x38BDF8))
        }
      }
      AutoTraceGraph(history: vario.altitudeHistory, color: Color(hex: 0x38BDF8))
        .frame(height: 54)
      HStack {
        Text(String(format: "%.0f m", vario.altitudeHistory.map(\.v).min() ?? 0))
          .font(.caption2)
          .foregroundStyle(VarioTheme.labelGray)
        Spacer()
        Text(String(format: "%.0f m", vario.altitudeHistory.last?.v ?? vario.baroAltitude))
          .font(.caption2)
          .foregroundStyle(VarioTheme.labelGray)
      }
    }
    .padding(10)
    .background(Color(hex: 0x161C23), in: RoundedRectangle(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(Color(hex: 0x28313C), lineWidth: 1)
    }
  }

  /// Ground-speed history chart, paired with the climb chart in the
  /// preview's bottom dual-chart area.
  private var speedChartCard: some View {
    VStack(spacing: 4) {
      HStack {
        Text(tx("地速历史", "Ground speed history"))
          .font(.caption.weight(.semibold))
          .foregroundStyle(VarioTheme.labelGray)
        Spacer()
        Text(String(format: "%.0f km/h", vario.groundSpeedKmh))
          .font(.caption2.weight(.bold))
          .foregroundStyle(Color(hex: 0xFACC15))
      }
      AutoTraceGraph(history: vario.groundSpeedHistory, color: Color(hex: 0xFACC15))
        .frame(height: 54)
    }
    .padding(10)
    .background(Color(hex: 0x161C23), in: RoundedRectangle(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(Color(hex: 0x28313C), lineWidth: 1)
    }
  }

  /// The bottom 「设置」 button: the only way into the settings
  /// panel; the main screen itself carries data only.
  private var settingsButtonSection: some View {
    Section {
      Button {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
          showSettings.toggle()
        }
      } label: {
        HStack(spacing: 10) {
          Image(systemName: "gearshape.fill")
            .foregroundStyle(VarioTheme.accent)
          Text(tx("设置", "Settings"))
            .font(.headline)
            .foregroundStyle(VarioTheme.textPrimary)
          Spacer()
          Image(systemName: showSettings ? "chevron.up" : "chevron.down")
            .font(.caption.weight(.bold))
            .foregroundStyle(VarioTheme.labelGray)
        }
        .padding(13)
        .settingsCard()
      }
      .buttonStyle(.plain)
      .modifier(CardRow())
    }
  }

  private var languageSettingsSection: some View {
    Section {
      VStack(alignment: .leading, spacing: 10) {
        Picker(tx("界面语言", "Language"), selection: Binding(
          get: { vario.settings.language },
          set: { vario.settings.language = $0 }
        )) {
          ForEach(AppLanguage.allCases) { language in
            Text(language == .zh ? "中文" : "English").tag(language)
          }
        }
        .pickerStyle(.segmented)
        Text(tx("英文用 Flyskyhy 的原词：Altitude / Ground speed / Glide ratio…",
                "English uses Flyskyhy's own terms: Altitude / Ground speed / Glide ratio…"))
          .font(.caption)
          .foregroundStyle(VarioTheme.labelGray)
      }
      .padding(13)
      .settingsCard()
      .modifier(CardRow())
    } header: {
      sectionHeader(tx("语言", "Language"))
    }
  }

  private var calibrateSettingsSection: some View {
    Section {
      VStack(spacing: 10) {
        CardButton(title: tx("校准高度（对齐 GPS）", "Calibrate altitude (align to GPS)")) {
          vario.calibrateToGPS()
        }
        .disabled(vario.gpsAltitude == nil)
        HStack(spacing: 10) {
          TextField(tx("已知高度（米）", "Known altitude (m)"), text: $calibrateText)
            .keyboardType(.numbersAndPunctuation)
            .foregroundStyle(VarioTheme.textPrimary)
            .padding(10)
            .background(Color(hex: 0x161C23), in: RoundedRectangle(cornerRadius: 10))
            .overlay {
              RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(hex: 0x28313C), lineWidth: 1)
            }
          Button(tx("应用校准", "Apply")) {
            if let target = Double(calibrateText) {
              vario.calibrateAltitude(to: target)
            }
          }
          .buttonStyle(.bordered)
          .tint(VarioTheme.accent)
        }
      }
      .padding(13)
      .settingsCard()
      .modifier(CardRow())
    } header: {
      sectionHeader(tx("校准", "Calibration"))
    }
  }

  private var soundSettingsSection: some View {
    Section {
      VStack(spacing: 0) {
        infoRow(tx("输出设备", "Output"), audio.outputRoute)
        cardDivider
        HStack {
          Text(tx("声音总开关", "Sound"))
            .font(.subheadline)
            .foregroundStyle(VarioTheme.textPrimary)
          Spacer()
          Toggle(tx("声音总开关", "Sound"), isOn: Binding(
            get: { vario.settings.audioEnabled },
            set: { vario.settings.audioEnabled = $0 }
          ))
          .labelsHidden()
          .tint(Color(hex: 0x34D399))
        }
        .padding(.vertical, 6)
        if vario.settings.audioEnabled {
          cardDivider
          HStack {
            Text(tx("音量", "Volume"))
              .font(.subheadline)
              .foregroundStyle(VarioTheme.textPrimary)
            Slider(value: Binding(
              get: { vario.settings.volume },
              set: { vario.settings.volume = $0 }
            ), in: 0...1)
          }
          .padding(.vertical, 8)
          cardDivider
          HStack {
            Text(tx("上升音", "Climb tone"))
              .font(.subheadline)
              .foregroundStyle(VarioTheme.textPrimary)
            Spacer()
            Toggle(tx("上升音", "Climb tone"), isOn: Binding(
              get: { vario.settings.climbToneEnabled },
              set: { vario.settings.climbToneEnabled = $0 }
            ))
            .labelsHidden()
            .tint(Color(hex: 0x34D399))
          }
          .padding(.vertical, 6)
          if vario.settings.climbToneEnabled {
            CardButton(title: tx("试听上升音", "Preview climb tone")) {
              vario.previewClimbTone()
            }
            .padding(.vertical, 4)
          }
          cardDivider
          HStack {
            Text(tx("下降音", "Sink tone"))
              .font(.subheadline)
              .foregroundStyle(VarioTheme.textPrimary)
            Spacer()
            Toggle(tx("下降音", "Sink tone"), isOn: Binding(
              get: { vario.settings.sinkToneEnabled },
              set: { vario.settings.sinkToneEnabled = $0 }
            ))
            .labelsHidden()
            .tint(Color(hex: 0x34D399))
          }
          .padding(.vertical, 6)
          if vario.settings.sinkToneEnabled {
            VStack(alignment: .leading, spacing: 8) {
              Text(tx("下降阈值（m/s）", "Sink threshold (m/s)"))
                .font(.subheadline)
                .foregroundStyle(VarioTheme.textPrimary)
              Picker(tx("下降阈值", "Sink threshold"), selection: Binding(
                get: { vario.settings.sinkThreshold },
                set: { vario.settings.sinkThreshold = $0 }
              )) {
                Text("-1.0").tag(-1.0)
                Text("-1.5").tag(-1.5)
                Text("-2.0").tag(-2.0)
                Text("-2.5").tag(-2.5)
              }
              .pickerStyle(.segmented)
            }
            .padding(.vertical, 6)
          }
          cardDivider
          VStack(alignment: .leading, spacing: 8) {
            Text(tx("死区（不发声区间）", "Dead band (silent zone)"))
              .font(.subheadline)
              .foregroundStyle(VarioTheme.textPrimary)
            Picker(tx("死区", "Dead band"), selection: Binding(
              get: { vario.settings.deadBand },
              set: { vario.settings.deadBand = $0 }
            )) {
              ForEach(VarioSettings.DeadBand.allCases) { band in
                Text(band == .narrow ? tx("窄", "Narrow") : (band == .wide ? tx("宽", "Wide") : tx("标准", "Standard"))).tag(band)
              }
            }
            .pickerStyle(.segmented)
          }
          .padding(.vertical, 6)
        }
      }
      .padding(.horizontal, 13)
      .settingsCard()
      .modifier(CardRow())
    } header: {
      sectionHeader(tx("声音", "Sound"))
    }
  }

  private var sensitivitySettingsSection: some View {
    Section {
      VStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 8) {
          Text(tx("升降率灵敏度", "Lift sensitivity"))
            .font(.subheadline)
            .foregroundStyle(VarioTheme.textPrimary)
          Picker(tx("升降率灵敏度", "Lift sensitivity"), selection: Binding(
            get: { vario.settings.sensitivity },
            set: { vario.settings.sensitivity = $0 }
          )) {
            ForEach(VarioSettings.Sensitivity.allCases) { level in
              Text(level == .low ? tx("低", "Low") : (level == .high ? tx("高", "High") : tx("中", "Medium"))).tag(level)
            }
          }
          .pickerStyle(.segmented)
        }
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text(tx("气压计灵敏度", "Barometer sensitivity"))
              .font(.subheadline)
              .foregroundStyle(VarioTheme.textPrimary)
            Spacer()
            Text("\(Int(vario.settings.baroSensitivity))")
              .font(.subheadline.weight(.bold))
              .foregroundStyle(VarioTheme.accent)
          }
          Slider(value: Binding(
            get: { vario.settings.baroSensitivity },
            set: { vario.settings.baroSensitivity = $0 }
          ), in: 0...100, step: 1)
          Text(tx("与升降率档位共同决定计算窗口（当前约 \(String(format: "%.2f", vario.effectiveWindow)) 秒）。",
                  "Together with the lift level it sets the window (now ≈ \(String(format: "%.2f", vario.effectiveWindow)) s)."))
            .font(.caption)
            .foregroundStyle(VarioTheme.labelGray)
        }
        VStack(alignment: .leading, spacing: 8) {
          Text(tx("平滑阻尼", "Smoothing"))
            .font(.subheadline)
            .foregroundStyle(VarioTheme.textPrimary)
          Picker(tx("平滑阻尼", "Smoothing"), selection: Binding(
            get: { vario.settings.smoothing },
            set: { vario.settings.smoothing = $0 }
          )) {
            ForEach(VarioSettings.Smoothing.allCases) { level in
              Text(level.label).tag(level)
            }
          }
          .pickerStyle(.segmented)
        }
        VStack(alignment: .leading, spacing: 8) {
          Text(tx("镜片刷新率", "Lens refresh rate"))
            .font(.subheadline)
            .foregroundStyle(VarioTheme.textPrimary)
          Picker(tx("镜片刷新率", "Lens refresh rate"), selection: Binding(
            get: { vario.settings.displayRateHz },
            set: { vario.settings.displayRateHz = $0; glasses.displayRateHz = $0 }
          )) {
            Text("5 Hz").tag(5.0)
            Text("10 Hz").tag(10.0)
          }
          .pickerStyle(.segmented)
        }
      }
      .padding(13)
      .settingsCard()
      .modifier(CardRow())
    } header: {
      sectionHeader(tx("灵敏度", "Sensitivity"))
    }
  }

  // MARK: - Cards and rows

  /// The top connection card, restyled after the preview: 135°
  /// slate->indigo gradient, 16 pt corners, #475569 border, dark
  /// chip buttons inside.
  private var connectionCard: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(spacing: 8) {
        Circle()
          .fill(statusDotColor)
          .frame(width: 10, height: 10)
          .shadow(color: statusDotColor.opacity(0.5), radius: 4)
        Text(connectionStatusText)
          .font(.headline)
          .foregroundStyle(VarioTheme.textPrimary)
      }
      Text(glasses.deviceSummary)
        .font(.caption)
        .foregroundStyle(Color(hex: 0x9FB0BF))
      HStack(spacing: 6) {
        TagChip(text: compatChipText)
        TagChip(text: donChipText)
        TagChip(text: glasses.displayConnected ? "镜片会话已建立" : "镜片会话未建立")
      }
      VStack(spacing: 8) {
        if !glasses.isRegistered {
          CardButton(title: "连接眼镜（注册）") {
            glasses.register()
          }
        } else if glasses.displayConnected {
          CardButton(title: "断开镜片", danger: true) {
            glasses.disconnect()
          }
        } else {
          CardButton(title: "建立镜片会话") {
            glasses.connect()
          }
          .disabled(!glasses.deviceReady)
        }
        // Always available: escape hatch for a stale registration
        // that reports 已注册 but never discovers a device.
        CardButton(title: "重置连接（重新注册）") {
          glasses.resetConnection()
        }
        .disabled(glasses.isResettingConnection)
        if glasses.requiresDATAppUpdate {
          CardButton(title: "更新眼镜 DAT 程序") {
            glasses.openDATGlassesAppUpdate()
          }
        }
      }
      if glasses.noDeviceWarning {
        Text("已注册但没发现眼镜，可以点上面的重置按钮重新注册。")
          .font(.footnote)
          .foregroundStyle(Color(hex: 0xFBBF24))
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(VarioTheme.connectionGradient, in: RoundedRectangle(cornerRadius: 16))
    .overlay {
      RoundedRectangle(cornerRadius: 16)
        .strokeBorder(Color(hex: 0x475569), lineWidth: 1)
    }
  }

  private var statusDotColor: Color {
    if glasses.displayConnected { return Color(hex: 0x059669) }
    if glasses.deviceReady { return Color(hex: 0xFBBF24) }
    return Color(hex: 0x8B99A8)
  }

  /// Version / diagnostics card in the settings-card style.
  private func infoCard(width: CGFloat) -> some View {
    VStack(spacing: 0) {
      infoRow(tx("版本", "Version"), appVersion)
      cardDivider
      infoRow(tx("窗口宽度", "Window width"), "\(Int(width)) pt")
      cardDivider
      infoRow(tx("启动状态", "Startup"), vario.startupStage)
    }
    .padding(.horizontal, 13)
    .settingsCard()
  }

  private func infoRow(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label)
        .foregroundStyle(VarioTheme.labelGray)
      Spacer()
      Text(value)
        .foregroundStyle(VarioTheme.valueLight)
    }
    .font(.subheadline)
    .padding(.vertical, 10)
  }

  private var cardDivider: some View {
    Rectangle()
      .fill(VarioTheme.divider)
      .frame(height: 1)
  }

  private func sectionHeader(_ title: String) -> some View {
    HStack(spacing: 7) {
      Circle()
        .fill(VarioTheme.accent)
        .frame(width: 8, height: 8)
      Text(title)
        .font(.subheadline.weight(.bold))
        .foregroundStyle(VarioTheme.textPrimary)
    }
  }

  /// Hero numbers + climb chart. On the wide Duo layout they sit
  /// side by side (preview: 1fr : 1.15fr); below 500 pt they stack.
  @ViewBuilder
  private func heroAndChart(width: CGFloat) -> some View {
    if width >= 500 {
      HStack(alignment: .top, spacing: 12) {
        heroNumbers
        chartCard
          .frame(maxWidth: .infinity)
      }
    } else {
      VStack(spacing: 12) {
        heroNumbers
        chartCard
      }
    }
  }

  private var heroNumbers: some View {
    HStack(alignment: .firstTextBaseline, spacing: 16) {
      VStack(spacing: 0) {
        Text(String(format: "%+.1f", vario.climbRate))
          .font(.system(size: 64, weight: .bold, design: .rounded))
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .foregroundStyle(climbColor)
        Text(tx("升降率 m/s", "Climb rate m/s"))
          .font(.caption)
          .foregroundStyle(VarioTheme.labelGray)
      }
      Spacer()
      VStack(spacing: 0) {
        Text(String(format: "%.0f", vario.baroAltitude))
          .font(.system(size: 44, weight: .semibold, design: .rounded))
          .monospacedDigit()
          .lineLimit(1)
          .minimumScaleFactor(0.5)
          .foregroundStyle(Color(hex: 0xFFFFFF))
        Text(tx("气压高度 m", "Altitude m"))
          .font(.caption)
          .foregroundStyle(VarioTheme.labelGray)
      }
    }
    .frame(maxWidth: .infinity)
  }

  /// Semantic climb color kept from v1.4.x, mapped onto the preview
  /// palette: bright green #4ADE80 (the preview's chart color) for
  /// climb, soft red for sink alarm, near-white otherwise.
  private var climbColor: Color {
    if vario.climbRate >= 0.05 { return Color(hex: 0x4ADE80) }
    if vario.climbRate <= vario.settings.sinkThreshold { return Color(hex: 0xF87171) }
    return VarioTheme.textPrimary
  }

  private var chartCard: some View {
    ClimbGraph(history: vario.climbHistory)
      .frame(height: 64)
      .padding(10)
      .background(Color(hex: 0x161C23), in: RoundedRectangle(cornerRadius: 12))
      .overlay {
        RoundedRectangle(cornerRadius: 12)
          .strokeBorder(Color(hex: 0x28313C), lineWidth: 1)
      }
  }

  private func tilesGrid(width: CGFloat) -> some View {
    // v1.5.1: the tile set completed per the Flyskyhy reference —
    // air-speed estimate, nearest landing (takeoff point) and the
    // glide needed to reach it join the build-18 nine. Accent bars
    // keep the build-18 ordinal colour cycle.
    let tiles: [(label: String, value: String, unit: String)] = [
      (tx("地速", "Ground speed"), String(format: "%.0f", vario.groundSpeedKmh), "km/h"),
      (tx("风速", "Wind speed"), vario.windSpeedKmh.map { String(format: "%.0f", $0) } ?? "—", "km/h"),
      (tx("空速（估）", "Air speed (est.)"), vario.airspeedEstimateKmh.map { String(format: "%.0f", $0) } ?? "—", "km/h"),
      (tx("G 力", "G force"), String(format: "%.1f", vario.gForce), "G"),
      (tx("滑翔比", "Glide ratio"), vario.glideRatio.map { String(format: "%.1f", $0) } ?? "—", ""),
      (tx("离地高度", "Height AGL"), String(format: "%.0f", vario.heightAboveTakeoff), "m"),
      (tx("最近降落场", "Nearest landing"), vario.landingDistanceKm.map { String(format: "%.1f", $0) } ?? "—", "km"),
      (tx("到降落点滑翔比", "Glide to landing"), vario.glideToLanding.map { String(format: "%.1f", $0) } ?? "—", ""),
      (tx("已飞距离", "Distance"), String(format: "%.1f", vario.flightDistanceMeters / 1000), "km"),
      (tx("飞行时长", "Flight time"), clock(vario.flightElapsed), ""),
      (tx("GPS 精度", "GPS accuracy"), vario.gpsAccuracy.map { String(format: "±%.0f", $0) } ?? "—", "m"),
      (tx("风向", "Wind from"), windCompass, ""),
    ]
    let accents = width >= 500 ? VarioTheme.tileAccentsWide : VarioTheme.tileAccentsNarrow
    return LazyVGrid(columns: dashboardColumns(for: width), spacing: 8) {
      ForEach(Array(tiles.enumerated()), id: \.offset) { index, tile in
        StatTile(
          label: tile.label,
          value: tile.value,
          unit: tile.unit,
          accent: accents[index % accents.count]
        )
      }
    }
  }

  /// One-line connection status for the top card.
  private var connectionStatusText: String {
    if glasses.displayConnected { return "眼镜已连接" }
    if glasses.deviceReady { return "眼镜已就绪" }
    if glasses.isRegistered { return "已注册 · 未发现眼镜" }
    return "眼镜未连接"
  }

  private var compatChipText: String {
    if glasses.deviceSummary == "No device" { return "兼容性 —" }
    return glasses.deviceReady ? "兼容性正常" : "兼容性待确认"
  }

  private var donChipText: String {
    let don = glasses.donStateText.lowercased()
    if don.contains("donned") { return "佩戴中" }
    if don.contains("doffed") { return "未佩戴" }
    return "佩戴 —"
  }

  private var windCompass: String {
    guard let from = vario.windFromDeg else { return "—" }
    return String(format: "%.0f° %@", from, GlassesModel.compass8(from, language: lang))
  }

  private func clock(_ interval: TimeInterval) -> String {
    let total = Int(interval)
    return String(format: "%02d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
  }
}

/// Dark chip button used inside the connection card and for
/// secondary actions (the preview's .conn-btns style); the danger
/// variant is used for disconnect.
private struct CardButton: View {
  let title: String
  var danger: Bool = false
  let action: () -> Void

  @Environment(\.isEnabled) private var isEnabled

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(danger ? Color(hex: 0xFF9D94) : Color(hex: 0xEEF2F5))
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(hex: 0x242C36), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
          RoundedRectangle(cornerRadius: 10)
            .strokeBorder(danger ? Color(hex: 0x5A3532) : Color(hex: 0x3A4552), lineWidth: 1)
        }
    }
    .buttonStyle(.plain)
    .opacity(isEnabled ? 1 : 0.45)
  }
}

/// The preview's primary flight button: rose->orange horizontal
/// gradient, white bold text, 14 pt corners, soft red shadow.
private struct FlyButton: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(.system(size: 19, weight: .bold))
        .tracking(1)
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(VarioTheme.flyGradient, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: Color(hex: 0xE11D48).opacity(0.35), radius: 10, x: 0, y: 6)
    }
    .buttonStyle(.plain)
  }
}

/// Small pill label used by the connection card's state chips.
struct TagChip: View {
  let text: String

  var body: some View {
    Text(text)
      .font(.caption)
      .foregroundStyle(Color(hex: 0xB9C4CF))
      .padding(.horizontal, 9)
      .padding(.vertical, 3)
      .background(Color(hex: 0x242C36), in: Capsule())
  }
}

/// Small instrument tile for the dashboard grid: dark #1B2129 card
/// with a 3 pt accent bar on top, colored by the tile's ordinal.
struct StatTile: View {
  let label: String
  let value: String
  let unit: String
  let accent: Color

  var body: some View {
    VStack(spacing: 2) {
      HStack(alignment: .firstTextBaseline, spacing: 2) {
        Text(value)
          .font(.system(size: 20, weight: .bold, design: .rounded))
          .monospacedDigit()
          .foregroundStyle(VarioTheme.textPrimary)
        if !unit.isEmpty {
          Text(unit)
            .font(.caption2)
            .foregroundStyle(VarioTheme.labelGray)
        }
      }
      Text(label)
        .font(.caption2)
        .foregroundStyle(VarioTheme.labelGray)
    }
    .frame(maxWidth: .infinity)
    .padding(.top, 10)
    .padding(.bottom, 8)
    .background(VarioTheme.cardFill, in: RoundedRectangle(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12)
        .strokeBorder(VarioTheme.cardBorder, lineWidth: 1)
    }
    .overlay(alignment: .top) {
      RoundedRectangle(cornerRadius: 1.5)
        .fill(accent)
        .frame(height: 3)
        .padding(.horizontal, 14)
        .padding(.top, 1)
    }
  }
}

/// Rolling climb-rate trace, Flyskyhy-style: green above zero, red below.
struct ClimbGraph: View {
  let history: [(t: TimeInterval, v: Double)]

  var body: some View {
    Canvas { context, size in
      guard history.count > 1, let t0 = history.first?.t, let t1 = history.last?.t, t1 > t0 else { return }
      let range = 3.0
      let zeroY = size.height / 2
      func point(_ s: (t: TimeInterval, v: Double)) -> CGPoint {
        let x = (s.t - t0) / (t1 - t0) * size.width
        let clamped = max(-range, min(range, s.v))
        let y = zeroY - clamped / range * (size.height / 2 - 2)
        return CGPoint(x: x, y: y)
      }
      var zeroLine = Path()
      zeroLine.move(to: CGPoint(x: 0, y: zeroY))
      zeroLine.addLine(to: CGPoint(x: size.width, y: zeroY))
      context.stroke(zeroLine, with: .color(Color(hex: 0x39434E)), lineWidth: 1)
      var path = Path()
      path.move(to: point(history[0]))
      for s in history.dropFirst() {
        path.addLine(to: point(s))
      }
      context.stroke(path, with: .color(Color(hex: 0x4ADE80)), lineWidth: 2.5)
    }
  }
}

/// Auto-scaled single-trace graph for the altitude-history and
/// ground-speed cards: the trace fills the card's value range
/// (padded), unlike ClimbGraph's fixed ±3 m/s band.
struct AutoTraceGraph: View {
  let history: [(t: TimeInterval, v: Double)]
  let color: Color

  var body: some View {
    Canvas { context, size in
      guard history.count > 1, let t0 = history.first?.t, let t1 = history.last?.t, t1 > t0 else { return }
      let values = history.map(\.v)
      let lo = values.min() ?? 0
      let hi = values.max() ?? 0
      let span = max(0.5, hi - lo)
      let minV = lo - span * 0.08
      let maxV = hi + span * 0.08
      func point(_ s: (t: TimeInterval, v: Double)) -> CGPoint {
        CGPoint(
          x: (s.t - t0) / (t1 - t0) * size.width,
          y: size.height - (s.v - minV) / (maxV - minV) * size.height
        )
      }
      var area = Path()
      area.move(to: CGPoint(x: 0, y: size.height))
      for s in history { area.addLine(to: point(s)) }
      area.addLine(to: CGPoint(x: size.width, y: size.height))
      area.closeSubpath()
      context.fill(area, with: .color(color.opacity(0.18)))
      var path = Path()
      path.move(to: point(history[0]))
      for s in history.dropFirst() {
        path.addLine(to: point(s))
      }
      context.stroke(path, with: .color(color), lineWidth: 2)
    }
  }
}
