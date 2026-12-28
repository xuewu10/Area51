import CoreLocation
import Foundation
import MapKit
import UIKit

/// Map tiles for the lens map screen.
///
/// Per the user's decision (2026-12-06): Apple MapKit only, no Google
/// Maps API. MKMapSnapshotter renders a real Apple Maps image centred on
/// the current position on every refresh (live call, no API key needed),
/// and we draw the track, takeoff marker, distance rings and course arrow
/// over it. The DAT lens can only show an image, so this rendered image
/// is what gets pushed to the lens.
/// Pre-formatted readout strings drawn over the big lens map
/// (v1.5.1). Formatting/localization happens in GlassesModel; the
/// renderer only draws.
struct LensMapOverlay {
  var topLeftLines: [String]
  var headingText: String
  var bottomLeft: String
  var bottomRight: String?
}

enum LensMapRenderer {
  static func makeMapImage(center: CLLocationCoordinate2D,
                           track: [CLLocationCoordinate2D],
                           takeoff: CLLocationCoordinate2D?,
                           courseDeg: Double?) async -> UIImage? {
    return await mapKitMap(center: center, track: track, takeoff: takeoff, courseDeg: courseDeg)
  }

  /// v1.5.1 big-map variant for the finalized lens screen 3: a
  /// satellite image fills nearly the whole lens, the map is rotated
  /// heading-up when a heading is known (glasses Motion bearing, or
  /// GPS course as fallback), and the readouts are drawn INTO the
  /// image as small overlays instead of taking their own rows.
  /// Satellite tiles come from the same MapKit snapshot mechanism as
  /// the street map (the build-12 decision); no imagery is bundled
  /// with the app — see NOTES-v1.5.1.
  static func makeLensMapImage(center: CLLocationCoordinate2D,
                               track: [CLLocationCoordinate2D],
                               takeoff: CLLocationCoordinate2D?,
                               courseDeg: Double?,
                               headingDeg: Double?,
                               overlay: LensMapOverlay) async -> UIImage? {
    let options = MKMapSnapshotter.Options()
    options.size = CGSize(width: 560, height: 470)
    options.mapType = .satellite
    options.showsBuildings = false
    if let headingDeg {
      options.camera = MKMapCamera(
        lookingAtCenter: center,
        fromDistance: 2200,
        pitch: 0,
        heading: headingDeg
      )
    } else {
      options.region = MKCoordinateRegion(center: center, latitudinalMeters: 2000, longitudinalMeters: 2000)
    }
    let snapshotter = MKMapSnapshotter(options: options)
    guard let snapshot = try? await snapshotter.start() else { return nil }
    let base = snapshot.image
    let renderer = UIGraphicsImageRenderer(size: base.size)
    return renderer.image { _ in
      base.draw(at: .zero)
      drawOverlays(point: { snapshot.point(for: $0) },
                   size: base.size, center: center, track: track,
                   takeoff: takeoff, courseDeg: courseDeg, compassLetters: false)
      drawLensOverlays(size: base.size, headingDeg: headingDeg, overlay: overlay)
    }
  }

  /// Small readout overlays on the big map: climb/altitude/AGL block
  /// top-left, front marker + heading readout top-center, ground
  /// speed bottom-left, landing distance bottom-right, and the
  /// N/E/S/W letters placed by heading (the letter for direction d
  /// sits at screen angle d − heading, so the letter ahead of the
  /// wearer is at the top).
  private static func drawLensOverlays(size: CGSize, headingDeg: Double?, overlay: LensMapOverlay) {
    let white: [NSAttributedString.Key: Any] = [
      .font: UIFont.boldSystemFont(ofSize: 21),
      .foregroundColor: UIColor.white,
    ]
    let small: [NSAttributedString.Key: Any] = [
      .font: UIFont.boldSystemFont(ofSize: 19),
      .foregroundColor: UIColor.white,
    ]
    // Top-left readout block on a translucent backing.
    let blockW: CGFloat = 196
    let blockH = CGFloat(overlay.topLeftLines.count) * 27 + 12
    let block = UIBezierPath(roundedRect: CGRect(x: 8, y: 8, width: blockW, height: blockH), cornerRadius: 10)
    UIColor.black.withAlphaComponent(0.45).setFill()
    block.fill()
    for (i, line) in overlay.topLeftLines.enumerated() {
      (line as NSString).draw(at: CGPoint(x: 18, y: 13 + CGFloat(i) * 27), withAttributes: white)
    }
    // Front marker + heading readout, top-center.
    let heading = ("▼ " + overlay.headingText) as NSString
    let headingSize = heading.size(withAttributes: white)
    let hx = size.width / 2 - headingSize.width / 2
    let hBack = UIBezierPath(roundedRect: CGRect(x: hx - 8, y: 8, width: headingSize.width + 16, height: 33), cornerRadius: 10)
    UIColor.black.withAlphaComponent(0.45).setFill()
    hBack.fill()
    heading.draw(at: CGPoint(x: hx, y: 12), withAttributes: white)
    // Bottom-left ground speed.
    let bl = overlay.bottomLeft as NSString
    let blSize = bl.size(withAttributes: small)
    let blBack = UIBezierPath(roundedRect: CGRect(x: 8, y: size.height - 39, width: blSize.width + 16, height: 31), cornerRadius: 9)
    UIColor.black.withAlphaComponent(0.45).setFill()
    blBack.fill()
    bl.draw(at: CGPoint(x: 16, y: size.height - 34), withAttributes: small)
    // Bottom-right landing distance.
    if let brText = overlay.bottomRight {
      let br = brText as NSString
      let brSize = br.size(withAttributes: small)
      let brX = size.width - brSize.width - 24
      let brBack = UIBezierPath(roundedRect: CGRect(x: brX - 8, y: size.height - 39, width: brSize.width + 16, height: 31), cornerRadius: 9)
      UIColor.black.withAlphaComponent(0.45).setFill()
      brBack.fill()
      br.draw(at: CGPoint(x: brX, y: size.height - 34), withAttributes: small)
    }
    // Compass letters placed by heading.
    let headingDegValue = headingDeg ?? 0
    let radius = min(size.width, size.height) / 2 - 26
    let centerPt = CGPoint(x: size.width / 2, y: size.height / 2)
    for (letter, dir) in [("N", 0.0), ("E", 90.0), ("S", 180.0), ("W", 270.0)] {
      let a = (dir - headingDegValue) * Double.pi / 180
      let p = CGPoint(
        x: centerPt.x + radius * CGFloat(sin(a)),
        y: centerPt.y - radius * CGFloat(cos(a))
      )
      let s = (letter as NSString).size(withAttributes: white)
      (letter as NSString).draw(
        at: CGPoint(x: p.x - s.width / 2, y: p.y - s.height / 2),
        withAttributes: white
      )
    }
  }

  private static func mapKitMap(center: CLLocationCoordinate2D,
                                track: [CLLocationCoordinate2D],
                                takeoff: CLLocationCoordinate2D?,
                                courseDeg: Double?) async -> UIImage? {
    let options = MKMapSnapshotter.Options()
    options.size = CGSize(width: 560, height: 400)
    options.region = MKCoordinateRegion(center: center, latitudinalMeters: 2000, longitudinalMeters: 2000)
    options.mapType = .standard
    options.showsBuildings = false
    let snapshotter = MKMapSnapshotter(options: options)
    guard let snapshot = try? await snapshotter.start() else { return nil }
    let base = snapshot.image
    let renderer = UIGraphicsImageRenderer(size: base.size)
    return renderer.image { _ in
      base.draw(at: .zero)
      drawOverlays(point: { snapshot.point(for: $0) },
                   size: base.size, center: center, track: track,
                   takeoff: takeoff, courseDeg: courseDeg)
    }
  }

  // MARK: - Overlays drawn on the MapKit image (track, rings, markers)

  private static func drawOverlays(point: (CLLocationCoordinate2D) -> CGPoint,
                                   size: CGSize,
                                   center: CLLocationCoordinate2D,
                                   track: [CLLocationCoordinate2D],
                                   takeoff: CLLocationCoordinate2D?,
                                   courseDeg: Double?,
                                   compassLetters: Bool = true) {
    let centerPt = point(center)
    // Distance rings: 500 m and 1000 m around current position.
    let north500 = CLLocationCoordinate2D(latitude: center.latitude + 500.0 / 111_320.0,
                                          longitude: center.longitude)
    let r500 = abs(point(north500).y - centerPt.y)
    drawRings(centerPt: centerPt, radius500: r500)
    // Track.
    if track.count > 1 {
      let path = UIBezierPath()
      path.move(to: point(track[0]))
      for p in track.dropFirst() { path.addLine(to: point(p)) }
      path.lineWidth = 3
      UIColor.red.withAlphaComponent(0.8).setStroke()
      path.stroke()
    }
    // Takeoff marker.
    if let takeoff {
      let tp = point(takeoff)
      UIColor.systemGreen.setFill()
      UIBezierPath(ovalIn: CGRect(x: tp.x - 7, y: tp.y - 7, width: 14, height: 14)).fill()
    }
    // Current position dot.
    UIColor.systemBlue.setFill()
    UIBezierPath(ovalIn: CGRect(x: centerPt.x - 8, y: centerPt.y - 8, width: 16, height: 16)).fill()
    UIColor.white.setStroke()
    let dot = UIBezierPath(ovalIn: CGRect(x: centerPt.x - 8, y: centerPt.y - 8, width: 16, height: 16))
    dot.lineWidth = 2.5
    dot.stroke()
    drawCourseArrow(centerPt: centerPt, courseDeg: courseDeg)
    if compassLetters {
      drawCompassLetters(size: size)
    }
  }

  /// N / E / S / W letters at the image edges (map is north-up).
  private static func drawCompassLetters(size: CGSize) {
    let attrs: [NSAttributedString.Key: Any] = [
      .font: UIFont.boldSystemFont(ofSize: 22),
      .foregroundColor: UIColor.black,
    ]
    let margin: CGFloat = 8
    let letterW: CGFloat = 26
    ("N" as NSString).draw(at: CGPoint(x: size.width / 2 - letterW / 2, y: margin), withAttributes: attrs)
    ("S" as NSString).draw(at: CGPoint(x: size.width / 2 - letterW / 2, y: size.height - 30 - margin), withAttributes: attrs)
    ("W" as NSString).draw(at: CGPoint(x: margin, y: size.height / 2 - 13), withAttributes: attrs)
    ("E" as NSString).draw(at: CGPoint(x: size.width - letterW - margin, y: size.height / 2 - 13), withAttributes: attrs)
  }

  private static func drawRings(centerPt: CGPoint, radius500: CGFloat) {
    guard radius500 > 10 else { return }
    for (radius, label) in [(radius500, "0.5"), (radius500 * 2, "1.0")] {
      let circle = UIBezierPath(ovalIn: CGRect(x: centerPt.x - radius, y: centerPt.y - radius,
                                               width: radius * 2, height: radius * 2))
      circle.lineWidth = 1.5
      UIColor.red.withAlphaComponent(0.55).setStroke()
      circle.stroke()
      let attrs: [NSAttributedString.Key: Any] = [
        .font: UIFont.boldSystemFont(ofSize: 15),
        .foregroundColor: UIColor.red,
      ]
      (label as NSString).draw(at: CGPoint(x: centerPt.x + radius * 0.72, y: centerPt.y - radius * 0.72),
                               withAttributes: attrs)
    }
  }

  private static func drawCourseArrow(centerPt: CGPoint, courseDeg: Double?) {
    guard let courseDeg else { return }
    let rad = courseDeg * Double.pi / 180
    let len: CGFloat = 34
    let tip = CGPoint(x: centerPt.x + len * CGFloat(sin(rad)),
                      y: centerPt.y - len * CGFloat(cos(rad)))
    let arrow = UIBezierPath()
    arrow.move(to: centerPt)
    arrow.addLine(to: tip)
    arrow.lineWidth = 4
    UIColor.systemBlue.setStroke()
    arrow.stroke()
  }

  /// Bearing + distance text from current position to a target.
  static func navLine(from: CLLocationCoordinate2D, to: CLLocationCoordinate2D, label: String) -> String {
    let fromLoc = CLLocation(latitude: from.latitude, longitude: from.longitude)
    let toLoc = CLLocation(latitude: to.latitude, longitude: to.longitude)
    let distKm = fromLoc.distance(from: toLoc) / 1000
    let dLat = (to.latitude - from.latitude) * Double.pi / 180
    let dLon = (to.longitude - from.longitude) * Double.pi / 180
    let lat1 = from.latitude * Double.pi / 180
    let lat2 = to.latitude * Double.pi / 180
    let y = sin(dLon) * cos(lat2)
    let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
    var bearing = atan2(y, x) * 180 / Double.pi
    if bearing < 0 { bearing += 360 }
    let dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    let compass = dirs[Int(((bearing + 22.5).truncatingRemainder(dividingBy: 360)) / 45) % 8]
    let arrows = ["↑", "↗", "→", "↘", "↓", "↙", "←", "↖"]
    let arrow = arrows[Int(((bearing + 22.5).truncatingRemainder(dividingBy: 360)) / 45) % 8]
    return String(format: "%@ %.1f km %@ %@", label, distKm, compass, arrow)
  }
}
