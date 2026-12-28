import CoreLocation
import MapKit
import SwiftUI
import UIKit

// v1.5.1: flight track replay, per the finalized preview — a 2D
// replay (track line on a map, takeoff / highest / landing markers,
// altitude profile, play + progress linked) and a 3D replay (the
// track floating in a tilted space over a satellite ground image,
// playback linked). Data comes from the flight's own IGC file,
// parsed by FlightRecorder.loadTrack.

struct FlightReplayView: View {
  let recorder: FlightRecorder
  let flight: FlightSummary
  let language: AppLanguage

  @State private var points: [ReplayPoint] = []
  @State private var cumulativeKm: [Double] = []
  @State private var progress: Double = 0
  @State private var playing: Bool = false
  @State private var speed: Double = 20
  @State private var mode3D: Bool = false
  @State private var azimuth: Double = 35
  @State private var groundImage: UIImage?
  @State private var cameraPosition = MapCameraPosition.region(
    MKCoordinateRegion(
      center: CLLocationCoordinate2D(latitude: 0, longitude: 0),
      span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05)
    )
  )

  private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

  private func tx(_ zh: String, _ en: String) -> String { language == .en ? en : zh }

  private var duration: Double { points.last?.t ?? 0 }

  private var currentIndex: Int {
    guard !points.isEmpty else { return 0 }
    let target = progress * duration
    var idx = points.firstIndex { $0.t >= target } ?? points.count - 1
    if idx > 0, points[idx].t > target { idx -= 1 }
    return idx
  }

  private var current: ReplayPoint? { points.indices.contains(currentIndex) ? points[currentIndex] : nil }

  private var maxAltIndex: Int {
    points.indices.max(by: { points[$0].baroAltitude < points[$1].baroAltitude }) ?? 0
  }

  var body: some View {
    List {
      Section {
        VStack(spacing: 10) {
          Picker(tx("视角", "View"), selection: $mode3D) {
            Text(tx("二维", "2D")).tag(false)
            Text(tx("三维", "3D")).tag(true)
          }
          .pickerStyle(.segmented)

          if points.isEmpty {
            Text(tx("这条记录没有可回放的轨迹点。", "No replayable track points in this record."))
              .foregroundStyle(VarioTheme.labelGray)
              .frame(maxWidth: .infinity, minHeight: 220)
          } else if mode3D {
            replay3D
          } else {
            replay2D
          }

          profileChart
            .frame(height: 74)
            .padding(8)
            .background(Color(hex: 0x161C23), in: RoundedRectangle(cornerRadius: 12))
            .overlay {
              RoundedRectangle(cornerRadius: 12)
                .strokeBorder(Color(hex: 0x28313C), lineWidth: 1)
            }

          HStack(spacing: 14) {
            Button {
              if progress >= 1 { progress = 0 }
              playing.toggle()
            } label: {
              Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.title3)
            }
            Slider(value: $progress, in: 0...1) { editing in
              if editing { playing = false }
            }
            Picker(tx("速度", "Speed"), selection: $speed) {
              Text("×5").tag(5.0)
              Text("×20").tag(20.0)
              Text("×60").tag(60.0)
            }
            .pickerStyle(.segmented)
            .frame(width: 132)
          }

          HStack {
            readout(tx("时刻", "Time"), clockText(current?.t ?? 0))
            Spacer()
            readout(tx("高度", "Altitude"), current.map { String(format: "%.0f m", $0.baroAltitude) } ?? "—")
            Spacer()
            readout(tx("已飞", "Flown"), String(format: "%.1f km", cumulativeKm.indices.contains(currentIndex) ? cumulativeKm[currentIndex] : 0))
            Spacer()
            readout(tx("总时长", "Total"), clockText(duration))
          }
        }
        .padding(14)
        .background(VarioTheme.cardFill, in: RoundedRectangle(cornerRadius: 16))
        .overlay {
          RoundedRectangle(cornerRadius: 16)
            .strokeBorder(VarioTheme.cardBorder, lineWidth: 1)
        }
        .modifier(CardRow())
      } header: {
        sectionHeader(tx("轨迹回放", "Track replay"))
      }
    }
    .listStyle(.plain)
    .scrollContentBackground(.hidden)
    .background(VarioTheme.screenGradient)
    .tint(VarioTheme.accent)
    .navigationTitle(tx("轨迹回放", "Track replay"))
    .navigationBarTitleDisplayMode(.inline)
    .toolbarBackground(VarioTheme.screenTop, for: .navigationBar)
    .toolbarBackground(.visible, for: .navigationBar)
    .toolbarColorScheme(.dark, for: .navigationBar)
    .toolbar {
      ToolbarItem(placement: .topBarTrailing) {
        ShareLink(item: recorder.fileURL(for: flight)) {
          Image(systemName: "square.and.arrow.up")
        }
      }
    }
    .onReceive(timer) { _ in
      guard playing, duration > 0 else { return }
      progress = min(1, progress + 0.05 * speed / duration)
      if progress >= 1 { playing = false }
    }
    .task {
      loadTrack()
      await loadGroundImage()
    }
  }

  // MARK: - 2D replay

  private var replay2D: some View {
    Map(position: $cameraPosition) {
      MapPolyline(coordinates: drawCoordinates)
        .stroke(Color(hex: 0x4ADE80), lineWidth: 3)
      if let first = points.first {
        marker(coordinate: coord(first), color: Color(hex: 0x34D399), label: tx("起飞", "Takeoff"))
      }
      if points.count > 2 {
        let top = points[maxAltIndex]
        marker(coordinate: coord(top), color: Color(hex: 0xFBBF24), label: tx("最高", "Highest"))
      }
      if let last = points.last, points.count > 1 {
        marker(coordinate: coord(last), color: Color(hex: 0xF87171), label: tx("降落", "Landing"))
      }
      if let current {
        Annotation(tx("当前", "Now"), coordinate: coord(current)) {
          ZStack {
            Circle().fill(Color.white).frame(width: 18, height: 18)
            Circle().fill(Color(hex: 0x38BDF8)).frame(width: 12, height: 12)
          }
        }
      }
    }
    .frame(height: 300)
    .clipShape(RoundedRectangle(cornerRadius: 12))
  }

  private func marker(coordinate: CLLocationCoordinate2D, color: Color, label: String) -> some MapContent {
    Annotation(label, coordinate: coordinate) {
      Circle()
        .fill(color)
        .frame(width: 13, height: 13)
        .overlay { Circle().strokeBorder(Color.white, lineWidth: 2) }
    }
  }

  // MARK: - 3D replay

  private var replay3D: some View {
    GeometryReader { proxy in
      let image = TrackReplay3D.makeImage(
        points: points,
        currentIndex: currentIndex,
        maxAltIndex: maxAltIndex,
        azimuthDeg: azimuth,
        ground: groundImage,
        size: CGSize(width: proxy.size.width, height: 300),
        labels: (takeoff: tx("起飞", "TO"), highest: tx("最高", "MAX"), landing: tx("降落", "LDG"))
      )
      if let image {
        Image(uiImage: image)
          .resizable()
          .frame(height: 300)
          .gesture(
            DragGesture().onChanged { value in
              azimuth = (azimuth + Double(value.translation.width) * 0.2)
                .truncatingRemainder(dividingBy: 360)
            }
          )
      }
    }
    .frame(height: 300)
    .background(Color(hex: 0x0B1120), in: RoundedRectangle(cornerRadius: 12))
    .clipShape(RoundedRectangle(cornerRadius: 12))
  }

  // MARK: - Altitude profile

  private var profileChart: some View {
    Canvas { context, size in
      guard points.count > 1, duration > 0 else { return }
      let alts = points.map(\.baroAltitude)
      let lo = (alts.min() ?? 0) - 10
      let hi = (alts.max() ?? 0) + 10
      func point(_ p: ReplayPoint) -> CGPoint {
        CGPoint(
          x: p.t / duration * size.width,
          y: size.height - (p.baroAltitude - lo) / max(1, hi - lo) * size.height
        )
      }
      var area = Path()
      area.move(to: CGPoint(x: 0, y: size.height))
      for p in points { area.addLine(to: point(p)) }
      area.addLine(to: CGPoint(x: size.width, y: size.height))
      area.closeSubpath()
      context.fill(area, with: .color(Color(hex: 0x38BDF8).opacity(0.25)))
      var line = Path()
      line.move(to: point(points[0]))
      for p in points.dropFirst() { line.addLine(to: point(p)) }
      context.stroke(line, with: .color(Color(hex: 0x38BDF8)), lineWidth: 2)
      // Playback cursor + current point.
      let cx = progress * size.width
      var cursor = Path()
      cursor.move(to: CGPoint(x: cx, y: 0))
      cursor.addLine(to: CGPoint(x: cx, y: size.height))
      context.stroke(cursor, with: .color(Color(hex: 0xFBBF24)), lineWidth: 1.5)
      if let current {
        let p = point(current)
        context.fill(
          Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
          with: .color(Color(hex: 0xFBBF24))
        )
      }
    }
  }

  // MARK: - Helpers

  private func readout(_ label: String, _ value: String) -> some View {
    VStack(spacing: 1) {
      Text(value)
        .font(.subheadline.weight(.bold))
        .foregroundStyle(VarioTheme.textPrimary)
      Text(label)
        .font(.caption2)
        .foregroundStyle(VarioTheme.labelGray)
    }
  }

  private func sectionHeader(_ title: String) -> some View {
    HStack(spacing: 7) {
      Circle().fill(VarioTheme.accent).frame(width: 8, height: 8)
      Text(title)
        .font(.subheadline.weight(.bold))
        .foregroundStyle(VarioTheme.textPrimary)
    }
  }

  private func clockText(_ t: TimeInterval) -> String {
    let total = Int(t)
    return String(format: "%02d:%02d", total / 60, total % 60)
  }

  private func coord(_ p: ReplayPoint) -> CLLocationCoordinate2D {
    CLLocationCoordinate2D(latitude: p.latitude, longitude: p.longitude)
  }

  /// Polyline coordinates, downsampled so the map stays smooth on
  /// long flights.
  private var drawCoordinates: [CLLocationCoordinate2D] {
    let step = max(1, points.count / 800)
    return points.enumerated().filter { $0.offset % step == 0 }.map { coord($0.element) }
  }

  private func loadTrack() {
    points = recorder.loadTrack(for: flight)
    cumulativeKm = []
    var total = 0.0
    for i in points.indices {
      if i > 0 {
        let a = CLLocation(latitude: points[i - 1].latitude, longitude: points[i - 1].longitude)
        let b = CLLocation(latitude: points[i].latitude, longitude: points[i].longitude)
        total += b.distance(from: a) / 1000
      }
      cumulativeKm.append(total)
    }
    progress = 0
    playing = false
    if let first = points.first, let last = points.last {
      let midLat = (first.latitude + last.latitude) / 2
      let midLon = (first.longitude + last.longitude) / 2
      let latSpan = max(0.01, abs(first.latitude - last.latitude) * 1.6)
      let lonSpan = max(0.01, abs(first.longitude - last.longitude) * 1.6)
      cameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: midLat, longitude: midLon),
        span: MKCoordinateSpan(latitudeDelta: latSpan, longitudeDelta: lonSpan)
      ))
    }
  }

  /// Satellite ground for the 3D view: a MapKit satellite snapshot
  /// of the flight's bounding box — the same snapshot mechanism as
  /// the lens map (build-12 decision). Nothing is bundled with the
  /// app; with no cached/reachable tiles the 3D view draws its grid
  /// ground instead (see NOTES-v1.5.1).
  private func loadGroundImage() async {
    guard let first = points.first, let last = points.last else { return }
    let lats = points.map(\.latitude)
    let lons = points.map(\.longitude)
    let region = MKCoordinateRegion(
      center: CLLocationCoordinate2D(
        latitude: ((lats.min() ?? first.latitude) + (lats.max() ?? last.latitude)) / 2,
        longitude: ((lons.min() ?? first.longitude) + (lons.max() ?? last.longitude)) / 2
      ),
      span: MKCoordinateSpan(
        latitudeDelta: max(0.01, (lats.max() ?? 0) - (lats.min() ?? 0)) * 1.3,
        longitudeDelta: max(0.01, (lons.max() ?? 0) - (lons.min() ?? 0)) * 1.3
      )
    )
    let options = MKMapSnapshotter.Options()
    options.region = region
    options.size = CGSize(width: 800, height: 800)
    options.mapType = .satellite
    if let snapshot = try? await MKMapSnapshotter(options: options).start() {
      groundImage = snapshot.image
    }
  }
}

/// Renders the 3D replay frame into an image: oblique projection of
/// the track over a ground plane textured with the satellite
/// snapshot (drawn as a parallelogram), markers with drop lines,
/// and the playback position. Pure CoreGraphics, like LensMap.
enum TrackReplay3D {
  static func makeImage(
    points: [ReplayPoint],
    currentIndex: Int,
    maxAltIndex: Int,
    azimuthDeg: Double,
    ground: UIImage?,
    size: CGSize,
    labels: (takeoff: String, highest: String, landing: String)
  ) -> UIImage? {
    guard points.count > 1, size.width > 10, size.height > 10 else { return nil }
    // Ground-plane coordinates in metres: x east, y south (so the
    // satellite image's rows line up: image top = north edge).
    let lat0 = points.map(\.latitude).min() ?? 0
    let lat1 = points.map(\.latitude).max() ?? 0
    let lon0 = points.map(\.longitude).min() ?? 0
    let lon1 = points.map(\.longitude).max() ?? 0
    let midLat = (lat0 + lat1) / 2
    let kx = 111_320.0 * cos(midLat * Double.pi / 180)
    let ky = 110_540.0
    let minAlt = points.map(\.baroAltitude).min() ?? 0
    // Exaggerate the vertical a little so the shape reads; the
    // ground span of a typical flight dwarfs its altitude gain.
    let groundSpan = max((lon1 - lon0) * kx, (lat1 - lat0) * ky, 100)
    let altSpan = max(50, (points.map(\.baroAltitude).max() ?? 0) - minAlt)
    let zScale = groundSpan / altSpan * 0.35

    func plane(_ p: ReplayPoint) -> (x: Double, y: Double, z: Double) {
      ((p.longitude - lon0) * kx, (lat1 - p.latitude) * ky, (p.baroAltitude - minAlt) * zScale)
    }
    let az = azimuthDeg * Double.pi / 180
    let el = 32.0 * Double.pi / 180
    func project(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
      let xr = x * cos(az) - y * sin(az)
      let yr = x * sin(az) + y * cos(az)
      return CGPoint(x: xr, y: -(yr * sin(el)) - z * cos(el))
    }
    // Fit: project the ground corners + all track points, then
    // scale/translate into the view with a margin.
    var corners: [CGPoint] = []
    let gx = (lon1 - lon0) * kx
    let gy = (lat1 - lat0) * ky
    for (cx, cy) in [(0.0, 0.0), (gx, 0.0), (0.0, gy), (gx, gy)] {
      corners.append(project(cx, cy, 0))
    }
    var all = corners
    for p in points {
      let q = plane(p)
      all.append(project(q.x, q.y, q.z))
    }
    let minX = all.map(\.x).min() ?? 0
    let maxX = all.map(\.x).max() ?? 1
    let minY = all.map(\.y).min() ?? 0
    let maxY = all.map(\.y).max() ?? 1
    let scale = min((size.width - 36) / max(1, maxX - minX), (size.height - 36) / max(1, maxY - minY))
    func screen(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
      let p = project(x, y, z)
      return CGPoint(
        x: (p.x - minX) * scale + (size.width - (maxX - minX) * scale) / 2,
        y: (p.y - minY) * scale + (size.height - (maxY - minY) * scale) / 2
      )
    }

    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { ctx in
      let c = ctx.cgContext
      UIColor(red: 0.04, green: 0.07, blue: 0.13, alpha: 1).setFill()
      c.fill(CGRect(origin: .zero, size: size))
      // Ground plane: satellite image as a parallelogram, or a
      // gridded dark plane when no snapshot is available.
      let g00 = screen(0, 0, 0)
      let g10 = screen(gx, 0, 0)
      let g01 = screen(0, gy, 0)
      let g11 = screen(gx, gy, 0)
      let quad = UIBezierPath()
      quad.move(to: g00)
      quad.addLine(to: g10)
      quad.addLine(to: g11)
      quad.addLine(to: g01)
      quad.close()
      if let ground {
        c.saveGState()
        quad.addClip()
        let w = ground.size.width
        let h = ground.size.height
        let transform = CGAffineTransform(
          a: (g10.x - g00.x) / w, b: (g10.y - g00.y) / w,
          c: (g01.x - g00.x) / h, d: (g01.y - g00.y) / h,
          tx: g00.x, ty: g00.y
        )
        c.concatenate(transform)
        ground.draw(at: .zero)
        c.restoreGState()
      } else {
        UIColor(red: 0.10, green: 0.14, blue: 0.20, alpha: 1).setFill()
        quad.fill()
      }
      c.setStrokeColor(UIColor.white.withAlphaComponent(0.35).cgColor)
      c.setLineWidth(1)
      quad.stroke()
      // Drop lines + markers for takeoff / highest / landing.
      func dropMark(_ idx: Int, color: UIColor, label: String) {
        guard points.indices.contains(idx) else { return }
        let q = plane(points[idx])
        let top = screen(q.x, q.y, q.z)
        let base = screen(q.x, q.y, 0)
        c.setStrokeColor(UIColor.white.withAlphaComponent(0.45).cgColor)
        c.setLineWidth(1)
        c.move(to: base)
        c.addLine(to: top)
        c.strokePath()
        color.setFill()
        c.fillEllipse(in: CGRect(x: top.x - 5, y: top.y - 5, width: 10, height: 10))
        let attrs: [NSAttributedString.Key: Any] = [
          .font: UIFont.boldSystemFont(ofSize: 12),
          .foregroundColor: UIColor.white,
        ]
        (label as NSString).draw(at: CGPoint(x: top.x + 8, y: top.y - 7), withAttributes: attrs)
      }
      // Track polyline (downsampled for long flights).
      let step = max(1, points.count / 700)
      c.setStrokeColor(UIColor(red: 0.29, green: 0.87, blue: 0.50, alpha: 1).cgColor)
      c.setLineWidth(2.5)
      c.setLineCap(.round)
      c.setLineJoin(.round)
      var started = false
      for (i, p) in points.enumerated() where i % step == 0 || i == points.count - 1 {
        let q = plane(p)
        let s = screen(q.x, q.y, q.z)
        if !started {
          c.move(to: s)
          started = true
        } else {
          c.addLine(to: s)
        }
      }
      c.strokePath()
      dropMark(0, color: .systemGreen, label: labels.takeoff)
      dropMark(maxAltIndex, color: .systemOrange, label: labels.highest)
      dropMark(points.count - 1, color: .systemRed, label: labels.landing)
      // Playback position: bright dot + drop line.
      if points.indices.contains(currentIndex) {
        let q = plane(points[currentIndex])
        let top = screen(q.x, q.y, q.z)
        let base = screen(q.x, q.y, 0)
        c.setStrokeColor(UIColor.white.withAlphaComponent(0.6).cgColor)
        c.move(to: base)
        c.addLine(to: top)
        c.strokePath()
        UIColor.white.setFill()
        c.fillEllipse(in: CGRect(x: top.x - 6, y: top.y - 6, width: 12, height: 12))
        UIColor(red: 0.22, green: 0.74, blue: 0.97, alpha: 1).setFill()
        c.fillEllipse(in: CGRect(x: top.x - 4, y: top.y - 4, width: 8, height: 8))
      }
    }
  }
}
