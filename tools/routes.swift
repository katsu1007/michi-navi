// Apple のルートの例を routes.json に書き出す（車線の重ね方を確かめる用。どれも駅などの公開の場所）
import MapKit
let P: [String: (Double, Double)] = [
  "稲沢駅": (35.2510, 136.8130), "名古屋駅": (35.1709, 136.8815), "一宮駅": (35.3040, 136.7970), "岡崎駅": (34.9180, 137.1710),
  "豊田市駅": (35.0870, 137.1560), "春日井駅": (35.2310, 136.9860), "名古屋港": (35.0920, 136.8810), "豊橋駅": (34.7630, 137.3830), "栄": (35.1700, 136.9080)]
let L = [("稲沢駅", "名古屋駅"), ("名古屋駅", "栄"), ("栄", "名古屋港"), ("一宮駅", "春日井駅"), ("春日井駅", "名古屋駅"), ("岡崎駅", "豊田市駅"), ("名古屋港", "岡崎駅"), ("豊橋駅", "岡崎駅")]
var out: [[String: Any]] = []
var i = 0
func item(_ n: String) -> MKMapItem { MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: P[n]!.0, longitude: P[n]!.1))) }
func next() {
  guard i < L.count else {
    try! JSONSerialization.data(withJSONObject: out).write(to: URL(fileURLWithPath: "routes.json")); print("routes", out.count); exit(0)
  }
  let (a, b) = L[i]; i += 1
  let r = MKDirections.Request()
  r.source = item(a); r.destination = item(b); r.transportType = .automobile; r.requestsAlternateRoutes = true
  MKDirections(request: r).calculate { res, err in
    if let e = err { print("ERR", a, b, e) }
    for x in res?.routes ?? [] {
      out.append(["name": "\(a)→\(b) \(x.name)", "time": x.expectedTravelTime, "steps": x.steps.filter { $0.transportType != .walking }.map { s -> [String: Any] in
        let n = s.polyline.pointCount, p = s.polyline.points()
        return ["text": s.instructions, "pts": (0..<n).map { [p[$0].coordinate.latitude, p[$0].coordinate.longitude] }]
      }])
    }
    next()
  }
}
next()
RunLoop.main.run(until: Date().addingTimeInterval(90)); print("TIMEOUT"); exit(3)
