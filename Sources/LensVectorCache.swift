import CoreLocation
import Foundation

struct LensVectorPoint: Codable {
  let lat: Double
  let lon: Double
  var coordinate: CLLocationCoordinate2D { .init(latitude:lat,longitude:lon) }
}
struct LensVectorFeature: Codable {
  let kind: String
  let closed: Bool
  let points: [LensVectorPoint]
}
struct LensVectorTile: Codable {
  let center: LensVectorPoint
  let fetchedAt: Date
  let features: [LensVectorFeature]
  func covers(_ p: CLLocationCoordinate2D) -> Bool {
    CLLocation(latitude:center.lat,longitude:center.lon).distance(from:CLLocation(latitude:p.latitude,longitude:p.longitude)) < 1300
  }
}

/// Local GPS-centred OSM geometry cache. The current phone coordinate chooses
/// a region; head rotation is local rendering only, never a network request.
/// Public Overpass endpoint is a best-effort data source, not a navigation SLA.
/// Cached regions survive relaunch; absence is explicitly displayed rather than
/// painting fabricated roads. No network traffic is initiated by head motion.
@MainActor
final class LensVectorCache {
  private var tiles: [LensVectorTile] = []
  private var fetching = false
  private var requestTask: Task<Void, Never>?
  private var lastAttempt = Date.distantPast
  private var previewOnly = false
  private(set) var revision = 0
  private var fileURL: URL? {
    let dir = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask).first
    return dir?.appendingPathComponent("lens-vector-cache-v1.json")
  }
  init() {
    if let url = fileURL, let data = try? Data(contentsOf:url),
       let cached = try? JSONDecoder().decode([LensVectorTile].self,from:data) { tiles = Array(cached.prefix(4)) }
  }
  func tile(for p: CLLocationCoordinate2D?) -> LensVectorTile? {
    guard let p, CLLocationCoordinate2DIsValid(p) else { return nil }
    return tiles.first(where: { $0.covers(p) })
  }
  func seedForPreview(_ tile: LensVectorTile) { tiles = [tile]; previewOnly = true; revision += 1 }
  func cancelNetwork() { requestTask?.cancel() }
  func refreshNear(_ p: CLLocationCoordinate2D?) {
    guard !previewOnly, let p, CLLocationCoordinate2DIsValid(p), abs(p.latitude)<85, !fetching,
          Date().timeIntervalSince(lastAttempt)>120 else { return }
    if let t=tile(for:p), Date().timeIntervalSince(t.fetchedAt)<86400*7 { return }
    fetching=true; lastAttempt=Date()
    // Quantize centre to ~110m: only an area bounding box is requested, not
    // individual flight track points. Limit the bbox and cache across flights.
    let lat=(p.latitude*1000).rounded()/1000; let lon=(p.longitude*1000).rounded()/1000
    let dy=0.035; let dx=dy/max(0.1,cos(lat * .pi / 180))
    guard lon-dx > -180, lon+dx < 180 else { fetching=false; return }
    requestTask = Task { [weak self] in
      guard let self else { return }
      defer { self.fetching=false; self.requestTask=nil }
      let bbox=String(format:"%.5f,%.5f,%.5f,%.5f",lat-dy,lon-dx,lat+dy,lon+dx)
      let query="[out:json][timeout:15];(way[highway](\(bbox));way[waterway](\(bbox));way[natural~\"^(water|wood)$\"](\(bbox));way[landuse~\"^(forest|grass|meadow)$\"](\(bbox));way[\"piste:type\"](\(bbox)););out geom 1800;"
      guard let url=URL(string:"https://overpass-api.de/api/interpreter") else { return }
      var payload=URLComponents();payload.queryItems=[URLQueryItem(name:"data",value:query)]
      var request=URLRequest(url:url,timeoutInterval:22);request.httpMethod="POST";request.httpBody=payload.percentEncodedQuery?.data(using:.utf8);request.setValue("application/x-www-form-urlencoded",forHTTPHeaderField:"Content-Type");request.setValue("LynxVario/1.5.2 (local map cache)",forHTTPHeaderField:"User-Agent")
      do {
        let (data,response)=try await URLSession.shared.data(for:request)
        guard !Task.isCancelled, let response=response as? HTTPURLResponse, response.statusCode == 200, data.count<=8_000_000 else { return }
        let result=try JSONDecoder().decode(OSMResponse.self,from:data)
        var features:[LensVectorFeature]=[]
        for way in result.elements {
          guard let raw=way.geometry, raw.count>1, let tags=way.tags else { continue }
          let points=raw.filter { CLLocationCoordinate2DIsValid($0.coordinate) }; guard points.count>1 else {continue}
          let closed=abs(points[0].lat-points[points.count-1].lat)<0.000001 && abs(points[0].lon-points[points.count-1].lon)<0.000001
          let kind:String
          if tags["piste:type"] != nil { kind="ski" }
          else if let highway=tags["highway"] { kind=["path","track","footway","cycleway","bridleway","steps"].contains(highway) ? "path" : "road" }
          else if tags["waterway"] != nil { kind="stream" }
          else if tags["natural"] == "water" { kind="water" }
          else if tags["natural"] == "wood" || tags["landuse"] == "forest" { kind="wood" }
          else { kind="grass" }
          features.append(.init(kind:kind,closed:closed,points:points))
        }
        guard !Task.isCancelled, !features.isEmpty else { return }
        // Draw land polygons first, then waterways and roads above them.
        features.sort { rank($0.kind) < rank($1.kind) }
        let tile=LensVectorTile(center:.init(lat:lat,lon:lon),fetchedAt:Date(),features:features)
        self.tiles.removeAll(where: { $0.covers(tile.center.coordinate) });self.tiles.insert(tile,at:0);self.tiles=Array(self.tiles.prefix(4));self.revision+=1
        if let url=self.fileURL,let bytes=try? JSONEncoder().encode(self.tiles) {
          try? FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
          try? bytes.write(to:url,options:.atomic)
        }
      } catch { /* offline: the last matching cache stays available */ }
    }
  }
  private func rank(_ kind:String)->Int { ["wood","forest","water","grass"].contains(kind) ? 0 : kind == "stream" ? 1 : 2 }
  private struct OSMResponse: Decodable { let elements:[OSMWay] }
  private struct OSMWay: Decodable { let tags:[String:String]?; let geometry:[LensVectorPoint]? }
}
