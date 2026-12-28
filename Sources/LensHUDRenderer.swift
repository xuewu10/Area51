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
  private static let blue = rgb(0x38BDF8)
  private static let purple = rgb(0xA78BFA)
  private static let pink = rgb(0xF472B6)
  private static let yellow = rgb(0xFBBF24)
  private static let orange = rgb(0xFB923C)
  private static let mint = rgb(0x34D399)
  private static let white = rgb(0xF7FBFF)
  private static let muted = rgb(0x93A3B1)
  private static let label = rgb(0xA6DCFF)
  private static let green = rgb(0x4ADE80)
  private static let red = rgb(0xFF9D94)
  private static let gold = rgb(0xFFB866)
  private static func tx(_ lang: AppLanguage, _ zh: String, _ en: String) -> String { lang == .en ? en : zh }
  private static func number(_ n: Double?, _ fmt: String = "%.0f") -> String {
    guard let n, n.isFinite else { return "—" }
    return String(format: fmt, n)
  }
  private static func clock(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0, seconds < Double(Int.max / 2) else { return "—" }
    let t = Int(seconds)
    return t >= 3600 ? String(format: "%02d:%02d:%02d",t/3600,t/60%60,t%60) : String(format:"%02d:%02d",t/60,t%60)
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
  private static func grouped(_ n: Double?) -> String {
    guard let n, n.isFinite else { return "—" }
    let f=NumberFormatter();f.locale=Locale(identifier:"en_US");f.numberStyle = .decimal;f.maximumFractionDigits=0
    return f.string(from:NSNumber(value:n)) ?? number(n)
  }
  private static func dots(_ c: CGContext,_ screen:Int) {
    for i in 0..<3 { (i == screen ? UIColor.white : rgb(0x4A4F57)).setFill(); UIBezierPath(ovalIn:CGRect(x:CGFloat(258+33*i),y:550,width:18,height:18)).fill() }
  }
  private static func status(_ c: CGContext, battery: Int?, linked: Bool, x:CGFloat, y:CGFloat, scale:CGFloat=1) {
    c.saveGState();c.translateBy(x:x,y:y);c.scaleBy(x:scale,y:scale)
    if linked {
      let p=UIBezierPath();p.move(to:CGPoint(x:7,y:0));p.addLine(to:CGPoint(x:18,y:10));p.addLine(to:CGPoint(x:9,y:15));p.addLine(to:CGPoint(x:18,y:22));p.addLine(to:CGPoint(x:7,y:30));p.addLine(to:CGPoint(x:7,y:20));p.addLine(to:CGPoint(x:1,y:15));p.addLine(to:CGPoint(x:7,y:9));p.close();p.lineWidth=2.5;green.setStroke();p.stroke()
    }
    rect(CGRect(x:32,y:5,width:34,height:20),.clear,mint,5,2.4);rect(CGRect(x:68,y:11,width:4,height:8),mint,nil,1)
    if let battery { rect(CGRect(x:36,y:9,width:26*CGFloat(max(0,min(100,battery)))/100,height:12),mint,nil,3) }
    text(c,battery.map{"\($0)%"} ?? "—",78,24,24,color:mint,bold:true,maxWidth:78)
    c.restoreGState()
  }
  private static func dashed(_ c: CGContext,_ y:CGFloat) {
    c.saveGState();c.setLineDash(phase:0,lengths:[5,5]);c.setStrokeColor(rgb(0x53606A).cgColor);c.setLineWidth(1.5);c.move(to:CGPoint(x:29,y:y));c.addLine(to:CGPoint(x:571,y:y));c.strokePath();c.restoreGState()
  }
  private static func compassName(_ d:Double?,lang:AppLanguage)->String {
    guard let d,d.isFinite else {return "—"};if lang == .en {return compass(d)}
    let n=(d.truncatingRemainder(dividingBy:360)+360).truncatingRemainder(dividingBy:360)
    return ["北","东北","东","东南","南","西南","西","西北"][Int((n/45).rounded())%8]
  }
  private static func compassDial(_ c:CGContext,_ x:CGFloat,_ y:CGFloat,_ degrees:Double?,_ radius:CGFloat=22) {
    let ring=UIBezierPath(ovalIn:CGRect(x:x-radius,y:y-radius,width:radius*2,height:radius*2));ring.lineWidth=2;rgb(0x859DB0).setStroke();ring.stroke()
    text(c,"N",x,y-radius+11,13,bold:true,align:.center,maxWidth:20)
    guard let degrees,degrees.isFinite else {return};let a=degrees*Double.pi/180
    line(c,CGPoint(x:x,y:y),CGPoint(x:x+radius*0.72*CGFloat(sin(a)),y:y-radius*0.72*CGFloat(cos(a))),green,3)
  }
  static func instruments(_ s: GlassesSnapshot, lang: AppLanguage, battery: Int?, linked: Bool, altitudeCurve: Bool, compactForStart: Bool = false) -> UIImage {
    let full = render { c in
      text(c,tx(lang,"时长 ","TIME ")+clock(s.flightElapsed),27,51,23,color:white,maxWidth:205)
      text(c,s.gpsAccuracy.map{"GPS ±"+number($0)+"m"} ?? "GPS —",290,51,23,color:white,align:.center,maxWidth:175)
      status(c,battery:battery,linked:linked,x:442,y:27,scale:0.88)
      let climb=number(s.barometerAvailable ? s.climbRate:nil,"%+.1f")
      let climbColor = s.climbRate >= 0 ? green : s.climbRate <= -2 ? red : yellow
      text(c,climb,265,147,88,color:climbColor,bold:true,align:.center,maxWidth:350)
      text(c,"m/s",374,147,34,color:white,bold:true,maxWidth:90)
      text(c,tx(lang,"高度","ALT"),240,205,36,color:white,align:.right,maxWidth:145)
      text(c,grouped(s.barometerAvailable ? s.altitude:nil),251,205,49,color:blue,bold:true,maxWidth:183)
      text(c,"m",412,205,36,color:white,maxWidth:48)
      dashed(c,223)
      let activeV = !altitudeCurve
      rect(CGRect(x:29,y:233,width:133,height:40),activeV ? rgb(0x163F28) : rgb(0x161C23),activeV ? green : rgb(0x3A4552),20,2)
      rect(CGRect(x:174,y:233,width:113,height:40),altitudeCurve ? rgb(0x163047) : rgb(0x161C23),altitudeCurve ? blue : rgb(0x3A4552),20,2)
      text(c,tx(lang,"升降率曲线","LIFT CURVE"),95,260,20,color:activeV ? green:white,bold:true,align:.center,maxWidth:120)
      text(c,tx(lang,"高度历史","ALT HISTORY"),231,260,20,color:altitudeCurve ? blue:white,bold:true,align:.center,maxWidth:105)
      chart(c,history:altitudeCurve ? s.altitudeHistory:s.climbHistory,altitude:altitudeCurve)
      dashed(c,340)
      let alt:[(String,String,UIColor)]=[(tx(lang,"相对起飞点","REL ALT"),grouped(s.isFlying && s.barometerAvailable ? s.heightAboveTakeoff:nil)+" m",mint),(tx(lang,"GPS 高度","GPS ALT"),grouped(s.gpsAltitude)+" m",blue),(tx(lang,"气压高度","BARO ALT"),grouped(s.barometerAvailable ? s.altitude:nil)+" m",purple)]
      for (i,v) in alt.enumerated(){let x=CGFloat(118+i*182);text(c,v.0,x,378,23,color:white,align:.center,maxWidth:170);text(c,v.1,x,425,40,color:v.2,bold:true,align:.center,maxWidth:172)}
      line(c,CGPoint(x:27,y:442),CGPoint(x:573,y:442),rgb(0x34404A),2)
      let bottom:[(String,String,UIColor)]=[(tx(lang,"地速","GROUND SPEED"),number(s.coordinate != nil ? s.groundSpeedKmh:nil)+" km/h",yellow),(tx(lang,"滑翔比","GLIDE RATIO"),number(s.glideRatio,"%.1f"),pink),(tx(lang,"G 力","G FORCE"),number(s.gForce,"%.1f"),orange)]
      for (i,v) in bottom.enumerated(){let x=CGFloat(118+i*182);text(c,v.0,x,479,23,color:white,align:.center,maxWidth:170);text(c,v.1,x,529,42,color:v.2,bold:true,align:.center,maxWidth:172)}
      if !compactForStart { dots(c,0) }
    }
    guard compactForStart else { return full }
    // Ground-only shorter canvas leaves space for the genuine DAT button.
    let f=UIGraphicsImageRendererFormat();f.scale=1;f.opaque=true
    return UIGraphicsImageRenderer(size:CGSize(width:600,height:505),format:f).image { ctx in
      UIColor.black.setFill();ctx.fill(CGRect(x:0,y:0,width:600,height:505))
      full.draw(in:CGRect(x:0,y:0,width:600,height:505*600/540))
    }
  }
  private static func chart(_ c: CGContext, history: [Double], altitude: Bool) {
    let v=Array(history.filter(\.isFinite).suffix(120));guard v.count>1 else {return}
    let lo=altitude ? (v.min() ?? 0)-5 : min(-0.1,v.min() ?? -3);let hi=altitude ? (v.max() ?? 0)+5 : max(0.1,v.max() ?? 3)
    let range=altitude ? number(v.min())+" ~ "+number(v.max())+" m" : number(v.max(),"%+.1f")+" ~ "+number(v.min(),"%+.1f")+" m/s"
    text(c,range,571,261,21,color:white,align:.right,maxWidth:270)
    func point(_ i:Int)->CGPoint { CGPoint(x:29+CGFloat(i)*542/CGFloat(v.count-1),y:330-CGFloat((v[i]-lo)/(hi-lo))*52) }
    let zero=330-CGFloat((0-lo)/(hi-lo))*52
    if !altitude && zero>=278 && zero<=330 {c.saveGState();c.setLineDash(phase:0,lengths:[5,5]);c.setStrokeColor(rgb(0x546571).cgColor);c.move(to:CGPoint(x:29,y:zero));c.addLine(to:CGPoint(x:571,y:zero));c.strokePath();c.restoreGState()}
    for i in 1..<v.count {line(c,point(i-1),point(i),altitude ? blue : v[i]>=0 ? green : v[i]<=(-2) ? red:yellow,4)}
  }
  static func data(_ s: GlassesSnapshot, lang: AppLanguage, battery: Int?, linked: Bool) -> UIImage {
    render { c in
      text(c,tx(lang,"飞行数据","FLIGHT DATA"),27,50,25,color:rgb(0x7DD3FC),bold:true)
      let formatter=DateFormatter();formatter.dateFormat="HH:mm";let time=formatter.string(from:Date())
      let tiles:[(String,String,UIColor)]=[(tx(lang,"风速","WIND SPEED"),number(s.windSpeedKmh)+" km/h",blue),(tx(lang,"风向","WIND FROM"),compassName(s.windFromDeg,lang:lang),white),(tx(lang,"已飞距离","DISTANCE"),number(s.isFlying ? s.distanceKm:nil,"%.1f")+" km",purple),(tx(lang,"飞行时长","FLIGHT TIME"),clock(s.flightElapsed),mint),(tx(lang,"时钟","CLOCK"),time,yellow),(tx(lang,"空速","AIR SPEED"),number(airspeed(s))+" km/h",pink),(tx(lang,"GPS 精度","GPS ACCURACY"),s.gpsAccuracy.map{"±"+number($0)+" m"} ?? "—",rgb(0x7DD3FC)),("","",mint)]
      let tops:[UIColor]=[blue,purple,mint,yellow,pink,blue,purple,mint]
      for (i,t) in tiles.enumerated(){
        let x:CGFloat=i%2==0 ? 27:308;let y=CGFloat(69+i/2*97)
        rect(CGRect(x:x,y:y,width:265,height:87),rgb(0xF0F8FF,0.045),rgb(0x26313A),18,1)
        c.saveGState();let clip=UIBezierPath(roundedRect:CGRect(x:x,y:y,width:265,height:87),cornerRadius:18);clip.addClip();tops[i].setFill();c.fill(CGRect(x:x,y:y,width:265,height:5));c.restoreGState()
        if i==7 {status(c,battery:battery,linked:linked,x:x+18,y:y+24,scale:1.15);continue}
        text(c,t.0,x+16,y+34,21,color:white,maxWidth:230)
        if i==1 {compassDial(c,x+42,y+61,s.windFromDeg);text(c,t.1,x+80,y+75,39,color:white,bold:true,maxWidth:165)}
        else if i==5 {text(c,t.1,x+16,y+75,36,color:t.2,bold:true,maxWidth:127);rect(CGRect(x:x+158,y:y+43,width:90,height:33),rgb(0x262718),yellow,9,1.5);text(c,tx(lang,"估算值","ESTIMATE"),x+203,y+66,20,color:yellow,align:.center,maxWidth:84)}
        else {text(c,t.1,x+16,y+75,36,color:t.2,bold:true,maxWidth:235)}
      }
      line(c,CGPoint(x:27,y:458),CGPoint(x:573,y:458),rgb(0x34404A),2)
      text(c,tx(lang,"最大上升","MAX CLIMB"),27,495,21,color:white,maxWidth:250)
      text(c,number(s.isFlying && s.barometerAvailable ? s.maxClimb:nil,"%+.1f")+" m/s",27,540,36,color:green,bold:true,maxWidth:250)
      text(c,tx(lang,"最大下沉","MAX SINK"),573,495,21,color:white,align:.right,maxWidth:250)
      text(c,number(s.isFlying && s.barometerAvailable ? s.maxSink:nil,"%+.1f")+" m/s",573,540,36,color:red,bold:true,align:.right,maxWidth:250)
      dots(c,1)
    }
  }
  static func map(_ s: GlassesSnapshot, lang: AppLanguage, heading: Double?, headingFromGlasses: Bool, tile: LensVectorTile?, stale: Bool = false, battery: Int? = nil, linked: Bool = true, sourceText: String? = nil, relativeHeading: Bool = false) -> UIImage {
    render { c in
      let frame=CGRect(x:27,y:27,width:546,height:516);let clip=UIBezierPath(roundedRect:frame,cornerRadius:25)
      c.saveGState();clip.addClip();rgb(0x091D27).setFill();c.fill(frame);let center=CGPoint(x:300,y:285)
      let bearing = heading?.isFinite == true ? heading! : 0
      let scale = 546.0 / 2200.0
      func project(_ p: CLLocationCoordinate2D, relativeTo origin: CLLocationCoordinate2D) -> CGPoint {
        var dlon = p.longitude-origin.longitude; if dlon > 180 { dlon -= 360 }; if dlon < -180 { dlon += 360 }
        let e = dlon*111320*cos(origin.latitude * .pi / 180); let n = (p.latitude-origin.latitude)*111320
        return CGPoint(x:300+e*scale,y:285-n*scale)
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
        for radius in [CGFloat(124),CGFloat(248)] { c.saveGState(); c.setStrokeColor(rgb(0xFFFFFF,0.65).cgColor); c.setLineWidth(1.5); c.setLineDash(phase:0,lengths:[6,8]); c.strokeEllipse(in:CGRect(x:300-radius,y:285-radius,width:radius*2,height:radius*2)); c.restoreGState() }
        let track = s.track.filter(CLLocationCoordinate2DIsValid).suffix(1500).map { project($0,relativeTo:origin) }
        if let first = track.first, track.count>1 {
          let p=UIBezierPath(); p.move(to:first); for pt in track.dropFirst(){p.addLine(to:pt)}; p.lineWidth=8; UIColor.black.withAlphaComponent(0.5).setStroke(); p.stroke(); c.saveGState(); c.setShadow(offset:.zero,blur:5,color:gold.cgColor); gold.setStroke(); p.lineWidth=5; p.lineCapStyle = .round; p.stroke(); c.restoreGState()
        }
        if let takeoff=s.takeoffCoordinate, CLLocationCoordinate2DIsValid(takeoff) { let p=project(takeoff,relativeTo:origin); green.setFill(); UIBezierPath(ovalIn:CGRect(x:p.x-7,y:p.y-7,width:14,height:14)).fill() }
        if heading != nil { c.saveGState(); c.translateBy(x:center.x,y:center.y); c.rotate(by:CGFloat(bearing * .pi / 180)); let arrow=UIBezierPath();arrow.move(to:CGPoint(x:0,y:-29));arrow.addLine(to:CGPoint(x:16,y:16));arrow.addLine(to:CGPoint(x:0,y:8));arrow.addLine(to:CGPoint(x:-16,y:16));arrow.close(); c.setShadow(offset:.zero,blur:7,color:blue.cgColor); rgb(0x67D7ED).setFill(); arrow.fill(); white.setStroke();arrow.lineWidth=2;arrow.stroke();c.restoreGState() } else { blue.setFill();UIBezierPath(ovalIn:CGRect(x:center.x-8,y:center.y-8,width:16,height:16)).fill() }
      }
      if s.coordinate == nil || tile == nil {text(c,tx(lang,s.coordinate == nil ? "GPS 无信号":"矢量底图未缓存",s.coordinate == nil ? "NO GPS":"MAP NOT CACHED"),300,238,23,color:yellow,bold:true,align:.center,maxWidth:400)}
      for (name,x,y) in [("N",CGFloat(300),CGFloat(129)),("E",529,295),("S",300,438),("W",71,295)] {text(c,name,x,y,28,color:name=="N" ? red:white,bold:true,align:.center,maxWidth:40)}
      rect(CGRect(x:347,y:330,width:60,height:36),rgb(0x101C25,0.86),rgb(0xB8D1D1),18,1);text(c,"0.5",377,356,20,bold:true,align:.center)
      rect(CGRect(x:490,y:152,width:72,height:36),rgb(0x101C25,0.86),rgb(0xB8D1D1),18,1);text(c,"1 km",526,178,20,bold:true,align:.center)
      rect(CGRect(x:43,y:43,width:514,height:79),rgb(0x080E0C,0.86),rgb(0x64767C),18,1.5)
      let bars:[(String,String,UIColor)]=[(number(s.barometerAvailable ? s.climbRate:nil,"%+.1f")+" m/s",tx(lang,"升降率","VARIO"),s.climbRate>=0 ? green:red),(grouped(s.barometerAvailable ? s.altitude:nil)+" m",tx(lang,"高度","ALT"),blue),(grouped(s.isFlying && s.barometerAvailable ? s.heightAboveTakeoff:nil)+" m",tx(lang,"相对起飞点","REL ALT"),mint)]
      for (i,v) in bars.enumerated(){let x=CGFloat(129+i*171);text(c,v.0,x,85,33,color:v.2,bold:true,align:.center,maxWidth:163);text(c,v.1,x,110,17,color:white,align:.center,maxWidth:163)}
      rect(CGRect(x:43,y:132,width:382,height:63),rgb(0x080E0C,0.87),rgb(0x64767C),18,1.5)
      let normalized=(bearing.truncatingRemainder(dividingBy:360)+360).truncatingRemainder(dividingBy:360)
      text(c,"▼",58,176,25,color:yellow,bold:true);text(c,heading == nil ? "—" : (relativeHeading ? "~" : "") + String(format:"%03d°",Int(normalized.rounded())%360),94,177,31,bold:true,maxWidth:74)
      text(c,compass(heading),174,175,27,color:yellow,bold:true,maxWidth:50);compassDial(c,244,163,0,21)
      text(c,sourceText ?? (headingFromGlasses ? tx(lang,"眼镜 · 磁北","IMU MAG") : heading == nil ? tx(lang,"正北向上","NORTH UP") : tx(lang,"GPS 航向","GPS CRS")),279,171,20,color:white,bold:true,maxWidth:135)
      rect(CGRect(x:43,y:405,width:177,height:41),rgb(0x080E0C,0.84),nil,13);text(c,tx(lang,"OSM · 北向上","OSM · NORTH UP"),59,435,23,color:white,bold:true,maxWidth:145)
      rect(CGRect(x:43,y:447,width:514,height:80),rgb(0x080E0C,0.87),rgb(0x64767C),18,1.5)
      status(c,battery:battery,linked:linked,x:57,y:470,scale:0.92)
      text(c,number(s.coordinate != nil ? s.groundSpeedKmh:nil)+" km/h",314,487,31,color:yellow,bold:true,align:.center,maxWidth:160);text(c,tx(lang,"地速","GROUND SPEED"),314,514,17,color:white,align:.center,maxWidth:160)
      text(c,number(distance(s.coordinate,s.takeoffCoordinate),"%.1f")+" km",541,487,31,color:purple,bold:true,align:.right,maxWidth:145);text(c,tx(lang,"距起飞点","TO TAKEOFF"),541,514,17,color:white,align:.right,maxWidth:150)
      let credit=tile == nil ? tx(lang,"仅位置与轨迹","POSITION / TRACK ONLY") : "© OpenStreetMap contributors"+(stale ? " · CACHED":"")
      text(c,credit,561,539,12,color:white,align:.right,maxWidth:520)
      c.restoreGState();rgb(0x334155).setStroke();clip.lineWidth=2;clip.stroke();dots(c,2)
    }
  }
}
