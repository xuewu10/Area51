import Foundation
import MWDATMotion

/// Device-monotonic, glasses-only yaw integration. A magnetometer
/// correction anchors north when available; otherwise the result is
/// relative to the initial GPS course or zero, NOT an absolute compass.
struct LensHeadingFusion {
  enum Reference: String { case magnetic, gyroReferenced, gyroRelative }
  struct Reading { let degrees: Double; let reference: Reference }
  private var angle: Double?
  private var lastGyro: Int64?
  private var lastAbsolute: Int64?
  private var lastUp: SIMD3<Double>?
  private var lastUpTime: Int64?
  private var lastSample: Int64?
  private var lastGyroUsed: Int64?

  private func dot(_ a: SIMD3<Double>,_ b: SIMD3<Double>)->Double { a.x*b.x+a.y*b.y+a.z*b.z }
  private func normalized(_ v:SIMD3<Double>)->SIMD3<Double>? {
    let n=sqrt(dot(v,v));guard n.isFinite,n>1e-8 else{return nil};return v/n
  }
  private func cross(_ a:SIMD3<Double>,_ b:SIMD3<Double>)->SIMD3<Double> {
    .init(a.y*b.z-a.z*b.y,a.z*b.x-a.x*b.z,a.x*b.y-a.y*b.x)
  }
  private func normAngle(_ x:Double)->Double {(x.truncatingRemainder(dividingBy:360)+360).truncatingRemainder(dividingBy:360)}
  private func seconds(_ a:Int64,_ b:Int64)->Double {(Double(a)-Double(b))/1_000_000_000}
  private func vec(_ v:Vector3)->SIMD3<Double>{.init(Double(v.x),Double(v.y),Double(v.z))}
  private func bearing(_ up:SIMD3<Double>,_ field:SIMD3<Double>)->Double? {
    let strength=sqrt(dot(field,field));guard strength.isFinite,strength>1,strength<150 else{return nil}
    guard let north=normalized(field-up*dot(field,up)),let aim=normalized(SIMD3<Double>(0,0,1)-up*up.z) else{return nil}
    return normAngle(atan2(dot(aim,cross(north,up)),dot(aim,north))*180 / .pi)
  }
  mutating func consume(_ s:MotionSample,seedCourse:Double?)->Reading? {
    guard s.source == .glasses else{return nil}
    let t=s.timestampNs
    if let prev=lastSample,t<prev {return nil}
    lastSample=t
    if let a=s.accelerometer {
      let v=vec(a);let strength=sqrt(dot(v,v))
      if strength.isFinite,strength>3,strength<20,let up=normalized(v){lastUp=up;lastUpTime=t}
    }
    let validUp=lastUpTime.map{seconds(t,$0)>=0 && seconds(t,$0)<2} == true
    let up=validUp ? (lastUp ?? SIMD3<Double>(1,0,0)) : SIMD3<Double>(1,0,0)
    var updated=false
    if let gyro=s.gyroscope {
      let rate=vec(gyro);let yaw = -dot(rate,up)*180 / .pi
      if yaw.isFinite,abs(yaw)<2000 {
        if angle==nil {angle=normAngle(seedCourse?.isFinite==true ? seedCourse! : 0)}
        if let prev=lastGyro {
          let dt=seconds(t,prev)
          if dt>0,dt<=0.5 {angle=normAngle((angle ?? 0)+yaw*dt)}
        }
        lastGyro=t;lastGyroUsed=t;updated=true
      }
    }
    // Correct only on NEW compass samples, never a stale vector.
    if let m=s.magnetometer,validUp,let target=bearing(up,vec(m)) {
      if let old=angle,lastAbsolute != nil {
        let delta=normAngle(target-old+180)-180
        let gyroFresh=lastGyroUsed.map{seconds(t,$0)>=0 && seconds(t,$0)<0.5} == true
        angle=normAngle(old+delta*(gyroFresh ? 0.16 : 1))
      }else{angle=target}
      lastAbsolute=t;updated=true
    }
    guard updated,let angle,angle.isFinite else{return nil}
    let absFresh=lastAbsolute.map{seconds(t,$0)>=0 && seconds(t,$0)<5} == true
    let gyroFresh=lastGyroUsed.map{seconds(t,$0)>=0 && seconds(t,$0)<1} == true
    let reference:Reference = absFresh && validUp ? (gyroFresh ? .gyroReferenced : .magnetic) : .gyroRelative
    return Reading(degrees:angle,reference:reference)
  }
}
