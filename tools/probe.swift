// Apple のルート案内が、どんな形で返るかを見る道具（駅から駅。アプリには入らない）
import MapKit
let a = CLLocationCoordinate2D(latitude: 35.2510, longitude: 136.8130) // 稲沢駅のあたり
let b = CLLocationCoordinate2D(latitude: 35.1709, longitude: 136.8815) // 名古屋駅
let r = MKDirections.Request()
r.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
r.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
r.transportType = .automobile
r.requestsAlternateRoutes = true
MKDirections(request: r).calculate { res, err in
  if let err = err { print("ERR", err); exit(2) }
  for rt in res!.routes {
    print("ROUTE", rt.name, rt.distance, rt.expectedTravelTime, "pts", rt.polyline.pointCount, "tolls", rt.hasTolls, rt.advisoryNotices)
    for s in rt.steps {
      let n = s.polyline.pointCount, p = s.polyline.points()
      func c(_ i: Int) -> String { let k = p[i].coordinate; return String(format: "%.5f,%.5f", k.latitude, k.longitude) }
      print(" STEP", Int(s.distance), n, n > 0 ? c(0) : "-", n > 1 ? c(1) : "-", n > 1 ? c(n-2) : "-", n > 0 ? c(n-1) : "-", "|", s.instructions, "|", s.notice ?? "")
    }
  }
  exit(0)
}
RunLoop.main.run(until: Date().addingTimeInterval(40)); print("TIMEOUT"); exit(3)
