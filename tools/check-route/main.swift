// 自前の道探しを、Apple のルートの例と比べる
//   swiftc -O Core/*.swift tools/check-route/main.swift -o c && ./c routes.json roads.bin [文を見る番号]
import Foundation
let a = CommandLine.arguments
let js = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[1]))) as! [[String: Any]]
guard let r = Roads(try Data(contentsOf: URL(fileURLWithPath: a[2]), options: .mappedIfSafe)) else { print("読めない"); exit(1) }
let show = a.count > 3 ? Int(a[3]) : nil
/// 自前の時間の見積もりを、Apple と同じ道に当てはめた分
func mine(_ g: RoadGuide) -> Double {
    var t = 0.0
    for s in g.spans { t += (s.to - s.from) / Router.speed(r, s.line) * 3.6; if r.signal(r.end(s.line)), s.to - s.from > 3 { t += Router.signalWait } }
    return t / 60
}
var seen = Set<String>(), ratio: [Double] = []
for (i, x) in js.enumerated() {
    let steps = (x["steps"] as! [[String: Any]]).map { s in
        RouteStepIn(points: (s["pts"] as! [[Double]]).map { GeoPoint(lat: $0[0], lon: $0[1]) }, text: s["text"] as! String)
    }
    let p = RoutePlan(steps: steps), name = x["name"] as! String, t = (x["time"] as! Double) / 60, g = RoadGuide(p, r)
    ratio.append(mine(g) / t)
    print(String(format: "%2d Apple %5.1fkm %3.0f分（自前で見積もると %3.0f分） ", i, p.length / 1000, t, mine(g)) + name)
    let trip = String(name.split(separator: " ")[0])
    if seen.insert(trip).inserted {
        for (av, w) in [(false, "自前"), (true, "自前・高速なし")] {
            let d = Date()
            guard let q = Router(roads: r, avoidHighways: av).find(from: p.points[0], course: nil, to: p.points.last!) else { print("   \(w) 見つからない"); continue }
            let ms = Date().timeIntervalSince(d) * 1000, pl = RoutePlan(steps: q.steps)
            // Apple の候補と同じ所を通る割合
            var on = 0.0
            for y in js where (y["name"] as! String).hasPrefix(trip + " ") {
                let ap = RoutePlan(steps: (y["steps"] as! [[String: Any]]).map { s in RouteStepIn(points: (s["pts"] as! [[Double]]).map { GeoPoint(lat: $0[0], lon: $0[1]) }, text: "") })
                var c = 0, n = 0
                for s in stride(from: 0, to: pl.length, by: 50) { n += 1; if let m = ap.match(pl.point(s)!), m.offset < 25 { c += 1 } }
                on = max(on, Double(c) / Double(max(1, n)))
            }
            print(String(format: "   → %5.1fkm %3.0f分 曲がり角%d Appleの候補と同じ道%.0f%% %.0fms ", pl.length / 1000, q.time / 60, pl.maneuvers.count - 1, 100 * on, ms) + w + " " + q.name)
            if show == i { for m in pl.maneuvers { print("     ", Int(m.along), m.text, m.kind) } }
        }
    }
}
print("自前の見積もり÷Apple の時間 平均", ratio.reduce(0, +) / Double(ratio.count), "最小", ratio.min()!, "最大", ratio.max()!)
