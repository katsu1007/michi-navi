import Foundation
var bad = 0
func ok(_ c: Bool, _ n: String) { print(c ? "ok  " : "NG  ", n); if !c { bad += 1 } }

// 東へ1km → 南へ800m → 東へ100m → 南へ500m
let o = GeoPoint(lat: 35.0, lon: 136.8)
let r = 6_371_000.0 * Double.pi / 180
func at(_ x: Double, _ y: Double) -> GeoPoint { GeoPoint(lat: o.lat + y / r, lon: o.lon + x / (r * cos(o.lat * .pi / 180))) }
let steps = [
    RouteStepIn(points: [at(0, 0)], text: ""),
    RouteStepIn(points: [at(0, 0), at(500, 0), at(1000, 0)], text: "下津で右方向 県道62号へ"),
    RouteStepIn(points: [at(1000, 0), at(1000, -800)], text: "左方向"),
    RouteStepIn(points: [at(1000, -800), at(1100, -800)], text: "右方向"),
    RouteStepIn(points: [at(1100, -800), at(1100, -1300)], text: "駐車を準備"),
    RouteStepIn(points: [at(1100, -1300), at(1200, -1300)], text: "目的地は左側"),
]
let plan = RoutePlan(steps: steps)
ok(abs(plan.length - 2400) < 2, "歩きの区間は入れない \(plan.length)")
ok(plan.maneuvers.map(\.kind) == [.right, .left, .right, .arrive], "曲がる順番")
ok(abs(plan.maneuvers[0].along - 1000) < 1, "曲がる場所は区間の終わり")
ok(TurnKind.from("春日橋で県道163号を斜め左方向") == .slightLeft, "斜め左")
ok(TurnKind.from("左車線を走行して飛島、上社方面へ") == .keepLeft, "左車線")
ok(NavText.shown(1380) == "1.4 km" && NavText.shown(320) == "300 m" && NavText.shown(47) == "50 m", "距離の字")
ok(NavText.spoken(1000) == "1キロ" && NavText.spoken(1480) == "1.5キロ" && NavText.spoken(290) == "300メートル", "距離の声")

func pos(_ s: Double) -> (GeoPoint, Double) {
    if s < 1000 { return (at(s, 6), 90) }
    if s < 1800 { return (at(1006, -(s - 1000)), 180) }
    if s < 1900 { return (at(1000 + s - 1800, -806), 90) }
    return (at(1106, -(800 + s - 1900)), 180)
}
let t = GuidanceTracker(plan: plan)
var said: [(Double, String)] = [], arrived = -1.0, off = false
var s = 0.0
while s < 2400 {
    let (p, c) = pos(s)
    if let u = t.update(p, course: c, speed: 12, accuracy: 8) {
        if let x = u.speech { said.append((s, x)) }
        if u.offRoute { off = true }
        if u.arrived { arrived = s }
    }
    s += 12
}
said.forEach { print("   ", Int($0.0), $0.1) }
ok(!off, "道の上では外れたと言わない")
ok(arrived > 2350, "着いた \(arrived)")
ok(said.filter { $0.1.contains("下津") }.count == 3, "最初の角は3回（700・300・まもなく）")
ok(said.contains { $0.1.hasPrefix("まもなく、左方向。その先、右方向") }, "続く角は一緒に言う")
ok(said.count <= 9, "言いすぎない \(said.count)")

// 角を曲がらず、まっすぐ行った
let t2 = GuidanceTracker(plan: plan)
var offAt = -1.0
s = 0
while s < 1400 { if let u = t2.update(at(s, 0), course: 90, speed: 12, accuracy: 8), u.offRoute { offAt = s; break }; s += 12 }
ok(offAt > 1030 && offAt < 1120, "曲がりそこねたら引き直す \(offAt)")

// 逆向き
let t3 = GuidanceTracker(plan: plan)
var wrong = false
s = 600
while s > 400 { if let u = t3.update(at(s, 0), course: 270, speed: 12, accuracy: 8), u.offRoute { wrong = true; break }; s -= 12 }
ok(wrong, "逆向きに走ったら引き直す")

// 駐車場（道から80m）で始めても、すぐ外れたと言わない
let t4 = GuidanceTracker(plan: plan)
var early = false
for _ in 0..<10 { if let u = t4.update(at(100, 80), course: nil, speed: 0, accuracy: 10), u.offRoute { early = true } }
ok(!early, "駐車場から始められる")
ok(plan.ahead(of: 1200).count == 4 && abs(plan.ahead(of: 1200)[0].distance(to: at(1000, -200))) < 1, "通った所を消す")

// 番地。答えは国交省の元の表（大矢青山町・大矢白山町の行）から
ok(BanchiPoint(at: o, numbers: [69, 70, 74, 75, 76, 77]).label == "69・70・74〜77", "番地のまとめ方")
ok(BanchiPoint(at: o, numbers: [33], branch: 5).label == "33-5", "枝番")
if let data = try? Data(contentsOf: URL(fileURLWithPath: "Resources/chiban.bin")), let b = BanchiStore(data) {
    let hit = b.points(south: 34.920485, west: 137.287692, north: 34.920906, east: 137.288270).map(\.label)
    ok(hit.contains("85"), "樫山町85 \(hit)")
    // 平和町西光坊は、元のデータの場所が約80km ずれている
    ok(b.points(south: 35.205, west: 137.59, north: 35.225, east: 137.61).isEmpty, "位置のおかしい町は入れない")
} else { ok(false, "土地の番号を読む") }
ok(BanchiPoint(at: o, numbers: [1, 3, 5, 7, 9]).label == "1・3・5 ほか", "長い時は ほか")
if let data = try? Data(contentsOf: URL(fileURLWithPath: "Resources/banchi.bin")), let b = BanchiStore(data) {
    func near(_ la: Double, _ lo: Double) -> [Int] {
        b.points(south: la - 2e-6, west: lo - 2e-6, north: la + 2e-6, east: lo + 2e-6).flatMap(\.numbers)
    }
    ok(near(35.215170, 136.789569).contains(18) && near(35.215170, 136.789569).contains(20), "青山町18・20")
    ok(near(35.214754, 136.788747).contains(63), "青山町63")
    ok(near(35.215266, 136.788612).contains(68), "白山町68")
    ok(b.points(south: 35.6, west: 139.7, north: 35.61, east: 139.71).isEmpty, "愛知の外は空")
} else { ok(false, "番地のデータを読む") }
if bad > 0 { print("失敗 \(bad)"); exit(1) }
print("全部OK")
