import Foundation
import Observation

/// One point of a recorded flight, parsed back from its IGC file
/// for the track-replay view (v1.5.1).
struct ReplayPoint {
  /// Seconds since the first point of the flight.
  var t: TimeInterval
  var latitude: Double
  var longitude: Double
  var baroAltitude: Double
  var gpsAltitude: Double
  var validFix: Bool
}

@Observable
@MainActor
final class FlightRecorder {
  private(set) var flights: [FlightSummary] = []

  @ObservationIgnored private var currentPoints: [TrackPoint] = []
  @ObservationIgnored private var currentFileName: String?

  private var directory: URL {
    let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let dir = docs.appendingPathComponent("Flights", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  init() {
    reloadFlights()
  }

  func beginFlight(start: Date) {
    currentPoints = []
    currentFileName = "flight-\(Self.fileStamp(start)).igc"
  }

  func append(_ point: TrackPoint) {
    currentPoints.append(point)
    // Autosave every 30 points so a crash mid-flight keeps the track.
    if currentPoints.count % 30 == 0 {
      writeCurrentFile()
    }
  }

  func finishFlight(
    start: Date,
    duration: TimeInterval,
    maxClimb: Double,
    maxSink: Double,
    altitudeGain: Double,
    distanceKm: Double
  ) -> FlightSummary? {
    guard let fileName = currentFileName else { return nil }
    writeCurrentFile()
    let summary = FlightSummary(
      fileName: fileName,
      startTime: start,
      duration: duration,
      maxClimb: maxClimb,
      maxSink: maxSink,
      altitudeGain: altitudeGain,
      distanceKm: distanceKm
    )
    saveMeta(summary)
    currentPoints = []
    currentFileName = nil
    reloadFlights()
    return summary
  }

  func fileURL(for flight: FlightSummary) -> URL {
    directory.appendingPathComponent(flight.fileName)
  }

  /// Parse a flight's IGC B-records back into replay points. Only
  /// records with a valid GPS fix and plausible coordinates are
  /// kept. Returns [] when the file cannot be read.
  func loadTrack(for flight: FlightSummary) -> [ReplayPoint] {
    guard let text = try? String(contentsOf: fileURL(for: flight), encoding: .ascii) else { return [] }
    var points: [ReplayPoint] = []
    var firstSeconds: Double?
    for rawLine in text.components(separatedBy: .newlines) {
      let line = rawLine.trimmingCharacters(in: .whitespaces)
      guard line.count >= 35, line.hasPrefix("B") else { continue }
      let chars = Array(line)
      func slice(_ range: Range<Int>) -> String { String(chars[range]) }
      guard let hh = Double(slice(1..<3)), let mm = Double(slice(3..<5)), let ss = Double(slice(5..<7)),
            let latDeg = Double(slice(7..<9)), let latMin = Double(slice(9..<11)), let latThou = Double(slice(11..<14)),
            let lonDeg = Double(slice(15..<18)), let lonMin = Double(slice(18..<20)), let lonThou = Double(slice(20..<23)),
            let pressAlt = Double(slice(25..<30)), let gpsAlt = Double(slice(30..<35)) else { continue }
      var lat = latDeg + (latMin + latThou / 1000) / 60
      if chars[14] == "S" { lat = -lat }
      var lon = lonDeg + (lonMin + lonThou / 1000) / 60
      if chars[23] == "W" { lon = -lon }
      let seconds = hh * 3600 + mm * 60 + ss
      if firstSeconds == nil { firstSeconds = seconds }
      var t = seconds - (firstSeconds ?? seconds)
      if t < 0 { t += 24 * 3600 } // flight crossing UTC midnight
      points.append(ReplayPoint(
        t: t, latitude: lat, longitude: lon,
        baroAltitude: pressAlt, gpsAltitude: gpsAlt,
        validFix: chars[24] == "A"
      ))
    }
    return points.filter { $0.validFix && ($0.latitude != 0 || $0.longitude != 0) }
  }

  func delete(_ flight: FlightSummary) {
    try? FileManager.default.removeItem(at: fileURL(for: flight))
    try? FileManager.default.removeItem(at: metaURL(for: flight.fileName))
    reloadFlights()
  }

  // MARK: - IGC writing

  private func writeCurrentFile() {
    guard let fileName = currentFileName, let first = currentPoints.first else { return }
    var lines: [String] = []
    lines.append("AXXXLYNXVARIO")
    lines.append("HFDTE\(Self.igcDate(first.time))")
    lines.append("HFPLTPILOTINCHARGE:Lynx")
    lines.append("HFGTYGLIDERTYPE:Paraglider")
    lines.append("HFGIDGLIDERID:")
    lines.append("HFDTM100GPSDATUM:WGS-1984")
    lines.append("HFRFWFIRMWAREVERSION:1.0.0")
    lines.append("HFRHWHARDWAREVERSION:iPhone")
    lines.append("HFFTYFRTYPE:Lynx Vario iOS")
    for point in currentPoints {
      lines.append(Self.bRecord(point))
    }
    let text = lines.joined(separator: "\r\n") + "\r\n"
    try? text.write(to: directory.appendingPathComponent(fileName), atomically: true, encoding: .ascii)
  }

  private static func bRecord(_ p: TrackPoint) -> String {
    let time = igcTime(p.time)
    let lat = igcLatitude(p.latitude)
    let lon = igcLongitude(p.longitude)
    let validity = p.validFix ? "A" : "V"
    let pressAlt = igcAltitude(p.baroAltitude)
    let gpsAlt = igcAltitude(p.gpsAltitude)
    return "B\(time)\(lat)\(lon)\(validity)\(pressAlt)\(gpsAlt)"
  }

  private static func igcTime(_ date: Date) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let c = cal.dateComponents([.hour, .minute, .second], from: date)
    return String(format: "%02d%02d%02d", c.hour ?? 0, c.minute ?? 0, c.second ?? 0)
  }

  private static func igcDate(_ date: Date) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let c = cal.dateComponents([.day, .month, .year], from: date)
    return String(format: "%02d%02d%02d", c.day ?? 0, c.month ?? 0, (c.year ?? 0) % 100)
  }

  private static func igcLatitude(_ lat: Double) -> String {
    let hemi = lat >= 0 ? "N" : "S"
    let absLat = abs(lat)
    let deg = Int(absLat)
    let minutes = (absLat - Double(deg)) * 60
    let minInt = Int(minutes)
    let minThousandths = Int((minutes - Double(minInt)) * 1000)
    return String(format: "%02d%02d%03d%@", deg, minInt, minThousandths, hemi)
  }

  private static func igcLongitude(_ lon: Double) -> String {
    let hemi = lon >= 0 ? "E" : "W"
    let absLon = abs(lon)
    let deg = Int(absLon)
    let minutes = (absLon - Double(deg)) * 60
    let minInt = Int(minutes)
    let minThousandths = Int((minutes - Double(minInt)) * 1000)
    return String(format: "%03d%02d%03d%@", deg, minInt, minThousandths, hemi)
  }

  private static func igcAltitude(_ alt: Double) -> String {
    let value = Int(alt.rounded())
    if value < 0 {
      return String(format: "-%04d", min(9999, -value))
    }
    return String(format: "%05d", min(99999, value))
  }

  private static func fileStamp(_ date: Date) -> String {
    let f = DateFormatter()
    f.dateFormat = "yyyyMMdd-HHmmss"
    f.timeZone = TimeZone(secondsFromGMT: 0)
    return f.string(from: date)
  }

  // MARK: - Metadata sidecar

  private struct Meta: Codable {
    var startTime: Date
    var duration: Double
    var maxClimb: Double
    var maxSink: Double
    var altitudeGain: Double
    var distanceKm: Double
  }

  private func metaURL(for fileName: String) -> URL {
    directory.appendingPathComponent(fileName + ".json")
  }

  private func saveMeta(_ summary: FlightSummary) {
    let meta = Meta(
      startTime: summary.startTime,
      duration: summary.duration,
      maxClimb: summary.maxClimb,
      maxSink: summary.maxSink,
      altitudeGain: summary.altitudeGain,
      distanceKm: summary.distanceKm
    )
    if let data = try? JSONEncoder().encode(meta) {
      try? data.write(to: metaURL(for: summary.fileName))
    }
  }

  private func reloadFlights() {
    let fm = FileManager.default
    let files = (try? fm.contentsOfDirectory(atPath: directory.path)) ?? []
    var loaded: [FlightSummary] = []
    for file in files where file.hasSuffix(".igc") {
      if let data = try? Data(contentsOf: metaURL(for: file)),
         let meta = try? JSONDecoder().decode(Meta.self, from: data) {
        loaded.append(FlightSummary(
          fileName: file,
          startTime: meta.startTime,
          duration: meta.duration,
          maxClimb: meta.maxClimb,
          maxSink: meta.maxSink,
          altitudeGain: meta.altitudeGain,
          distanceKm: meta.distanceKm
        ))
      } else if let attrs = try? fm.attributesOfItem(atPath: directory.appendingPathComponent(file).path),
                let created = attrs[.creationDate] as? Date {
        loaded.append(FlightSummary(
          fileName: file,
          startTime: created,
          duration: 0,
          maxClimb: 0,
          maxSink: 0,
          altitudeGain: 0,
          distanceKm: 0
        ))
      }
    }
    flights = loaded.sorted { $0.startTime > $1.startTime }
  }
}
