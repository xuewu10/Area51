import CoreLocation
import Foundation
import UIKit

/// Shared native 600×600 renderer for the DAT transport and simulator snapshots.
/// No demo data is embedded in the production renderer.
@MainActor
enum LensHUDRenderer {
  private static let size = CGSize(width: 600, height: 600)
  private static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> UIColor {
    UIColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
  }
  private static let blue = rgb(0x2584FF)
  private static let white = rgb(0xF7FBFF)
  private static let muted = rgb(0xAAB7C3)
  private static let label = rgb(0xA6DCFF)
  private static let green = rgb(0x55E599)
  private static let red = rgb(0xED786F)
  private static let gold = rgb(0xFFB866)
  private static func tx(_ lang: AppLanguage, _ zh: String, _ en: String) -> String { lang == .en ? en : zh }
  private static func number(_ n: Double?, _ fmt: String = "%.0f") -> String {
    guard let n, n.isFinite else { return "—" }
    return String(format: fmt, n)
  }
  private static func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max / 2) else { return "—" }
    let t = Int(seconds)
    return String(format: "%02d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
  }
  private static func compass(_ d: Double?) -> String {
    guard let d, d.isFinite else { return "—" }
    let n = (d.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    return ["N", "NE", "E", "SE", "S", "SW", "W", "NW"][Int((n / 45).rounded()) % 8]
  }
  private static func distance(_ a: CLLocationCoordinate2D?, _ b: CLLocationCoordinate2D?) -> Double? {
    guard let a, let b, CLLocationCoordinate2DIsValid(a), CLLocationCoordinate2DIsValid(b) else { return nil }
    return CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1000
  }
  private static func airspeed(_ s: GlassesSnapshot) -> Double? {
    guard let wind = s.windSpeedKmh, let from = s.windFromDeg, let course = s.courseDeg,
      wind.isFinite, from.isFinite, course.isFinite, s.groundSpeedKmh.isFinite else { return nil }
    return max(0, s.groundSpeedKmh + wind * cos((course - from) * .pi / 180))
  }
  private static func render(_ body: (CGContext) -> Void) -> UIImage {
    let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
    return UIGraphicsImageRenderer(size: size, format: f).image { ctx in
      UIColor.black.setFill(); ctx.fill(CGRect(origin: .zero, size: size)); body(ctx.cgContext)
    }
  }
  /// Coordinates use the same typographic baseline as the approved SVG.
  private static func text(_ c: CGContext, _ s: String, _ x: CGFloat, _ y: CGFloat, _ px: CGFloat,
                           color: UIColor = white, bold: Bool = false, glow: Bool = false,
                           align: NSTextAlignment = .left, maxWidth: CGFloat = 560) {
    var font = UIFont.monospacedDigitSystemFont(ofSize: px, weight: bold ? .semibold : .medium)
    func width(_ f: UIFont) -> CGFloat { (s as NSString).size(withAttributes: [.font: f]).width }
    let w = width(font)
    if w > maxWidth { font = font.withSize(max(11, px * maxWidth / w)) }
    let fitted = width(font)
    let left = align == .center ? x - fitted / 2 : align == .right ? x - fitted : x
    let p = CGPoint(x: left, y: y - font.ascender)
    var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    if glow {
      attrs[.strokeColor] = blue
      attrs[.strokeWidth] = -max(1.4, min(5, 180 / font.pointSize))
      c.saveGState(); c.setShadow(offset: .zero, blur: 11, color: rgb(0x1267FF, 0.85).cgColor)
      (s as NSString).draw(at: p, withAttributes: attrs); c.restoreGState()
      c.saveGState(); c.setShadow(offset: .zero, blur: 4, color: rgb(0x4BAAFF, 0.95).cgColor)
      (s as NSString).draw(at: p, withAttributes: attrs); c.restoreGState()
    } else { (s as NSString).draw(at: p, withAttributes: attrs) }
  }
  private static func line(_ c: CGContext, _ a: CGPoint, _ b: CGPoint, _ color: UIColor, _ width: CGFloat = 1.6) {
    c.saveGState(); c.setStrokeColor(color.cgColor); c.setLineWidth(width); c.setLineCap(.round)
    c.move(to: a); c.addLine(to: b); c.strokePath(); c.restoreGState()
  }
  private static func rect(_ r: CGRect, _ fill: UIColor, _ stroke: UIColor? = nil, _ radius: CGFloat = 13, _ width: CGFloat = 1.9) {
    let p = UIBezierPath(roundedRect: r, cornerRadius: radius); fill.setFill(); p.fill()
    if let stroke { stroke.setStroke(); p.lineWidth = width; p.stroke() }
  }
  private static func corners(_ c: CGContext) {
    c.saveGState(); c.setShadow(offset: .zero, blur: 6, color: blue.cgColor); c.setStrokeColor(blue.cgColor); c.setLineWidth(2.4); c.setLineCap(.round)
    for (x,y,dx,dy) in [(CGFloat(10),CGFloat(10),CGFloat(15),CGFloat(15)), (590,10,-15,15), (10,590,15,-15), (590,590,-15,-15)] {
      c.move(to: CGPoint(x:x,y:y+dy)); c.addLine(to: CGPoint(x:x,y:y)); c.addLine(to: CGPoint(x:x+dx,y:y))
    }; c.strokePath(); c.restoreGState()
  }
  private static func status(_ c: CGContext, battery: Int?, linked: Bool) {
    if linked {
      let p = UIBezierPath(); p.move(to: CGPoint(x:447,y:30)); p.addLine(to: CGPoint(x:447,y:22));p.addLine(to: CGPoint(x:456,y:30));p.addLine(to: CGPoint(x:447,y:38));p.addLine(to: CGPoint(x:447,y:30));p.move(to:CGPoint(x:440,y:23));p.addLine(to:CGPoint(x:456,y:37));p.move(to:CGPoint(x:440,y:37));p.addLine(to:CGPoint(x:456,y:23));p.lineWidth=2.5;muted.setStroke();p.stroke()
    }
    rect(CGRect(x:476,y:23,width:34,height:17), .clear, muted, 3, 2)
    rect(CGRect(x:513,y:27,width:2,height:9), muted, nil, 1)
    if let battery { rect(CGRect(x:479,y:26,width:28*CGFloat(max(0,min(100,battery)))/100,height:11), muted, nil, 1) }
    text(c, battery.map { "\($0)%" } ?? "—", 524, 39, 22, color: muted, bold: true, maxWidth: 61)
  }
  static func instruments(_ s: GlassesSnapshot, lang: AppLanguage, battery: Int?, linked: Bool, altitudeCurve: Bool) -> UIImage {
    render { c in
      corners(c); status(c,battery:battery,linked:linked); text(c,clock(s.flightElapsed),24,40,20,color:muted)
      text(c,tx(lang,"升降率","VARIO"),25,88,22,color:label,bold:true)
      let climb = s.barometerAvailable ? number(s.climbRate,"%+.1f") : "—"
      text(c,climb,23,198,124,bold:true,glow:true,maxWidth:334)
      text(c,"m/s",367,190,40,color:muted,bold:true,maxWidth:105)
      if s.barometerAvailable, s.climbRate.isFinite, abs(s.climbRate) >= 0.1 {
        let up = s.climbRate >= 0; let p = UIBezierPath(); p.move(to:CGPoint(x:531,y:up ? 180 : 139)); p.addLine(to:CGPoint(x:556,y:up ? 139 : 180)); p.addLine(to:CGPoint(x:581,y:up ? 180 : 139)); p.close(); c.saveGState(); c.setShadow(offset:.zero,blur:7,color:(up ? green : red).cgColor); (up ? green : red).setFill(); p.fill(); c.restoreGState()
      }
      line(c,CGPoint(x:24,y:223),CGPoint(x:576,y:223),rgb(0x206275))
      text(c,tx(lang,"高度","ALTITUDE"),25,260,22,color:label,bold:true)
      text(c,number(s.barometerAvailable ? s.altitude : nil)+" m",24,321,62,bold:true,glow:true,maxWidth:365)
      text(c,tx(lang,"相对起飞点","REL ALT"),405,260,22,color:label,bold:true,maxWidth:170)
      // The source reports height above takeoff, not terrain clearance.
      text(c,number(s.barometerAvailable && s.isFlying ? s.heightAboveTakeoff : nil)+" m",405,321,55,bold:true,glow:true,maxWidth:170)
      rect(CGRect(x:24,y:340,width:552,height:138),rgb(0x081B24),blue,14,2.3)
      text(c,altitudeCurve ? tx(lang,"高度历史","ALTITUDE HISTORY") : tx(lang,"升降率历史","LIFT HISTORY"),40,370,20,color:label,bold:true,maxWidth:410)
      text(c,altitudeCurve ? "m" : "m/s",558,370,20,color:muted,align:.right)
      chart(c,history:altitudeCurve ? s.altitudeHistory : s.climbHistory,altitude:altitudeCurve)
      text(c,tx(lang,"地速","GROUND SPEED"),26,514,20,color:muted)
      text(c,number(s.coordinate != nil ? s.groundSpeedKmh : nil)+" km/h",26,553,38,bold:true,glow:true,maxWidth:250)
      line(c,CGPoint(x:290,y:496),CGPoint(x:290,y:550),rgb(0x206275))
      text(c,tx(lang,"滑翔比","GLIDE RATIO"),330,514,20,color:muted)
      text(c,number(s.glideRatio,"%.1f"),330,553,38,bold:true,glow:true,maxWidth:244)
    }
  }
  private static func chart(_ c: CGContext, history: [Double], altitude: Bool) {
    let v = Array(history.filter(\.isFinite).suffix(120)); guard v.count > 1 else { return }
    let lo = altitude ? (v.min() ?? 0) - 5 : -3; let hi = altitude ? (v.max() ?? 0) + 5 : 3
    func point(_ i: Int) -> CGPoint { CGPoint(x:42 + CGFloat(i) * 516 / CGFloat(v.count-1), y:451 - CGFloat((max(lo,min(hi,v[i]))-lo)/(hi-lo)) * 68) }
    if !altitude { c.saveGState(); c.setLineDash(phase:0,lengths:[5,5]); c.setStrokeColor(rgb(0x346475).cgColor); c.move(to:CGPoint(x:40,y:417)); c.addLine(to:CGPoint(x:560,y:417)); c.strokePath(); c.restoreGState() }
    for i in 1..<v.count { line(c,point(i-1),point(i),altitude ? blue : v[i] >= 0 ? green : v[i] <= -2 ? red : gold,3.5) }
    let last = point(v.count-1); (altitude ? blue : v.last! >= 0 ? green : red).setFill(); UIBezierPath(ovalIn:CGRect(x:last.x-5,y:last.y-5,width:10,height:10)).fill()
    text(c,number(lo),40,461,15,color:muted); text(c,number(hi),560,461,15,color:muted,align:.right)
  }
  static func data(_ s: GlassesSnapshot, lang: AppLanguage, battery: Int?, linked: Bool) -> UIImage {
    render { c in
      corners(c); status(c,battery:battery,linked:linked); text(c,tx(lang,"飞行数据","FLIGHT DATA"),25,40,25,color:label,bold:true,maxWidth:350)
      let tiles: [(String,String,UIColor)] = [
        (tx(lang,"风速 / 风向","WIND / FROM"),number(s.windSpeedKmh)+" km/h  "+compass(s.windFromDeg),blue),
        (tx(lang,"空速（估）","AIRSPEED (EST.)"),number(airspeed(s))+" km/h",blue),
        (tx(lang,"已飞距离","DISTANCE"),number(s.isFlying ? s.distanceKm : nil,"%.1f")+" km",blue),
        (tx(lang,"距起飞点（非降落场）","TO TAKEOFF"),number(distance(s.coordinate,s.takeoffCoordinate),"%.1f")+" km",gold),
        (tx(lang,"最大上升","MAX CLIMB"),number(s.isFlying && s.barometerAvailable ? s.maxClimb : nil,"%+.1f")+" m/s",green),
        (tx(lang,"最大下沉","MAX SINK"),number(s.isFlying && s.barometerAvailable ? s.maxSink : nil,"%+.1f")+" m/s",red)
      ]
      for (i,t) in tiles.enumerated() {
        let x: CGFloat = i % 2 == 0 ? 24 : 310; let y = CGFloat(68+(i/2)*125)
        rect(CGRect(x:x,y:y,width:266,height:111),rgb(0x102535),t.2,15)
        text(c,t.0,x+16,y+31,20,color:label,bold:true,maxWidth:235)
        text(c,t.1,x+16,y+83,44,bold:true,glow:true,maxWidth:234)
      }
      line(c,CGPoint(x:24,y:452),CGPoint(x:576,y:452),rgb(0x206275))
      text(c,tx(lang,"飞行时长","FLIGHT TIME"),24,486,20,color:muted)
      text(c,clock(s.flightElapsed),24,531,35,bold:true,maxWidth:264)
      text(c,tx(lang,"GPS 精度","GPS ACCURACY"),310,486,20,color:muted)
      text(c,s.gpsAccuracy.map { "±"+number($0)+" m" } ?? "—",310,531,35,bold:true,maxWidth:258)
    }
  }
  static func map(_ s: GlassesSnapshot, lang: AppLanguage, heading: Double?, headingFromGlasses: Bool, tile: LensVectorTile?, stale: Bool = false) -> UIImage {
    render { c in
      rgb(0x091D27).setFill(); c.fill(CGRect(origin:.zero,size:size)); let center = CGPoint(x:300,y:313)
      let bearing = heading?.isFinite == true ? heading! : 0
      let angle = bearing * .pi / 180; let scale = 600.0 / 2200.0
      func project(_ p: CLLocationCoordinate2D, relativeTo origin: CLLocationCoordinate2D) -> CGPoint {
        var dlon = p.longitude-origin.longitude; if dlon > 180 { dlon -= 360 }; if dlon < -180 { dlon += 360 }
        let e = dlon*111320*cos(origin.latitude * .pi / 180); let n = (p.latitude-origin.latitude)*111320
        return CGPoint(x:300+(e*cos(angle)-n*sin(angle))*scale,y:313-(n*cos(angle)+e*sin(angle))*scale)
      }
      if let origin = s.coordinate, CLLocationCoordinate2DIsValid(origin) {
        if let tile {
          for f in tile.features where f.points.count >= 2 {
            let p = UIBezierPath(); let points = f.points.map { project($0.coordinate,relativeTo:origin) }; p.move(to:points[0]); for pt in points.dropFirst() { p.addLine(to:pt) }
            switch f.kind {
            case "wood", "forest": if f.closed { p.close(); rgb(0x183D35,0.85).setFill(); p.fill() }
            case "water": if f.closed { p.close(); rgb(0x17374F).setFill(); p.fill() }
            case "grass": if f.closed { p.close(); rgb(0x203E35).setFill(); p.fill() }
            default: break
            }
            let color: UIColor; let width: CGFloat
            switch f.kind {
            case "road": color=rgb(0x5F95CC); width=2.4
            case "stream": color=rgb(0x328FCA); width=1.8
            case "ski": color=rgb(0x77B5AC); width=1.8
            case "path": color=rgb(0x456C83); width=1.2
            default: continue
            }
            color.setStroke(); p.lineWidth=width; p.lineCapStyle = .round; p.stroke()
          }
        }
        for radius in [CGFloat(121),CGFloat(242)] { c.saveGState(); c.setStrokeColor(rgb(0xC9E6DE,0.30).cgColor); c.setLineWidth(1.5); c.setLineDash(phase:0,lengths:[6,8]); c.strokeEllipse(in:CGRect(x:300-radius,y:313-radius,width:radius*2,height:radius*2)); c.restoreGState() }
        let track = s.track.filter(CLLocationCoordinate2DIsValid).suffix(1500).map { project($0,relativeTo:origin) }
        if let first = track.first, track.count>1 {
          let p=UIBezierPath(); p.move(to:first); for pt in track.dropFirst(){p.addLine(to:pt)}; p.lineWidth=8; UIColor.black.withAlphaComponent(0.5).setStroke(); p.stroke(); c.saveGState(); c.setShadow(offset:.zero,blur:5,color:gold.cgColor); gold.setStroke(); p.lineWidth=5; p.lineCapStyle = .round; p.stroke(); c.restoreGState()
        }
        if let takeoff=s.takeoffCoordinate, CLLocationCoordinate2DIsValid(takeoff) { let p=project(takeoff,relativeTo:origin); green.setFill(); UIBezierPath(ovalIn:CGRect(x:p.x-7,y:p.y-7,width:14,height:14)).fill() }
        c.saveGState(); c.translateBy(x:center.x,y:center.y); c.rotate(by:CGFloat(((s.courseDeg?.isFinite == true ? s.courseDeg! : bearing)-bearing) * .pi / 180)); let arrow=UIBezierPath();arrow.move(to:CGPoint(x:0,y:-29));arrow.addLine(to:CGPoint(x:16,y:16));arrow.addLine(to:CGPoint(x:0,y:8));arrow.addLine(to:CGPoint(x:-16,y:16));arrow.close(); c.setShadow(offset:.zero,blur:7,color:blue.cgColor); rgb(0x67D7ED).setFill(); arrow.fill(); white.setStroke();arrow.lineWidth=2;arrow.stroke();c.restoreGState()
      }
      if s.coordinate == nil || tile == nil { text(c,tx(lang,s.coordinate == nil ? "GPS 无信号" : "矢量底图未缓存",s.coordinate == nil ? "NO GPS" : "MAP NOT CACHED"),300,231,23,color:gold,bold:true,align:.center,maxWidth:400) }
      for (name,deg) in [("N",0.0),("E",90.0),("S",180.0),("W",270.0)] { let a=(deg-bearing)*Double.pi/180; text(c,name,300+224*CGFloat(sin(a)),313-207*CGFloat(cos(a))+7,22,bold:true,glow:true,align:.center,maxWidth:50) }
      rect(CGRect(x:14,y:14,width:165,height:113),rgb(0x080E0C,0.88)); rect(CGRect(x:212,y:14,width:176,height:48),rgb(0x080E0C,0.88)); rect(CGRect(x:14,y:518,width:156,height:45),rgb(0x080E0C,0.88)); rect(CGRect(x:401,y:518,width:185,height:45),rgb(0x080E0C,0.88))
      text(c,number(s.barometerAvailable ? s.climbRate : nil,"%+.1f")+" m/s",26,48,29,bold:true,glow:true,maxWidth:142)
      text(c,"ALT "+number(s.barometerAvailable ? s.altitude : nil),26,80,23,bold:true,glow:true,maxWidth:142)
      text(c,"REL "+number(s.isFlying && s.barometerAvailable ? s.heightAboveTakeoff : nil),26,108,23,bold:true,glow:true,maxWidth:142)
      let normalized = (bearing.truncatingRemainder(dividingBy:360)+360).truncatingRemainder(dividingBy:360)
      let head = heading == nil ? "N ↑" : String(format:"%03d° %@",Int(normalized.rounded())%360,compass(heading))
      text(c,head,300,47,24,bold:true,glow:true,align:.center,maxWidth:170)
      text(c,headingFromGlasses ? "IMU · MAG" : heading == nil ? "NORTH UP" : "GPS CRS",300,78,13,color:muted,align:.center,maxWidth:150)
      text(c,number(s.coordinate != nil ? s.groundSpeedKmh : nil)+" km/h",26,549,23,bold:true,glow:true,maxWidth:135)
      text(c,tx(lang,"起飞点 ","TAKEOFF ")+number(distance(s.coordinate,s.takeoffCoordinate),"%.1f")+" km",574,549,23,bold:true,glow:true,align:.right,maxWidth:166)
      let credit = tile == nil ? tx(lang,"仅位置与轨迹","POSITION / TRACK ONLY") : "© OpenStreetMap contributors" + (stale ? " · CACHED" : "")
      text(c,credit,585,587,12,color:muted,align:.right,maxWidth:560)
    }
  }
}
