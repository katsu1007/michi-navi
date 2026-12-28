// Apple のルートの例（routes.json）に、車線・制限速度・オービスがどれだけ重なるか数える
//   swiftc -O Core/*.swift tools/check/main.swift -o c && ./c routes.json roads.bin [細かく見る番号]
import Foundation
let a = CommandLine.arguments
let js = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: a[1]))) as! [[String: Any]]
guard let r = Roads(try Data(contentsOf: URL(fileURLWithPath: a[2]), options: .mappedIfSafe)) else { print("読めない"); exit(1) }
let show = a.count > 3 ? Int(a[3]) : nil
var T = [Double](repeating: 0, count: 6)
for (i, x) in js.enumerated() {
    let steps = (x["steps"] as! [[String: Any]]).map { s in
        RouteStepIn(points: (s["pts"] as! [[Double]]).map { GeoPoint(lat: $0[0], lon: $0[1]) }, text: s["text"] as! String)
    }
    let p = RoutePlan(steps: steps), t = Date(), g = RoadGuide(p, r), ms = Date().timeIntervalSince(t) * 1000
    let on = g.spans.reduce(0) { $0 + $1.to - $1.from }, lim = g.spans.filter { r.limit($0.line) > 0 }.reduce(0) { $0 + $1.to - $1.from }
    let turns = p.maneuvers.filter { $0.kind != .arrive }
    let hit = turns.filter { m in g.lanes.contains { $0.at > m.along - 60 && $0.at < m.along + 15 } }
    var cut = 0
    for k in g.spans.indices.dropFirst() where r.end(g.spans[k - 1].line) != r.start(g.spans[k].line) { cut += 1 }
    print(String(format: "%2d %@ %.1fkm 重なり%.0f%% 速度%.0f%% 曲がり角%d うち車線%d 直進の車線%d 寄る側%d オービス%d 切れ目%d/%d %.0fms", i, x["name"] as! String, p.length / 1000,
                 100 * on / p.length, 100 * lim / p.length, turns.count, hit.count, g.lanes.count - hit.count, g.sides.count, g.cameras.count, cut, g.spans.count, ms))
    for (k, v) in [p.length, on, lim, Double(turns.count), Double(hit.count), Double(g.sides.count)].enumerated() { T[k] += v }
    if show == i {
        for m in p.maneuvers { print("  曲", Int(m.along), m.text, m.kind) }
        for l in g.lanes { print("  車", Int(l.at), zip(l.lanes, l.good).map { ($1 ? "◎" : "") + $0.joined(separator: "+") }.joined(separator: " | ")) }
        for s in g.spans { print("  道", Int(s.from), Int(s.to), s.line, r.name(s.line), r.ref(s.line), r.kind(s.line), "速", r.limit(s.line), r.lanes(s.line).map { $0.joined(separator: "+") }.joined(separator: "|")) }
    }
}
print(String(format: "合計 %.0fkm 重なり%.1f%% 速度%.1f%% 曲がり角%.0f うち車線%.0f（%.0f%%） 寄る側を出す所 %.0f", T[0] / 1000, 100 * T[1] / T[0], 100 * T[2] / T[0], T[3], T[4], 100 * T[4] / T[3], T[5]))
