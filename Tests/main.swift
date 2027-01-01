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

// 声を大きくする。小さい声と大きい声が混ざった音（作り物）で、大きくなって、割れない
do {
    let r = 22050.0
    var x: [Float] = []
    for i in 0..<44100 {
        let size: Double = (i / 5000) % 2 == 0 ? 0.5 : 0.1
        let w: Double = sin(Double(i) * 440.0 * 2.0 * Double.pi / r)
        x.append(Float(w * size))
    }
    let y = Loud.up(x, rate: r, boost: 2.8)
    ok(Loud.rms(y) > Loud.rms(x) * 1.5 && y.count == x.count, "声が大きくなる \(Loud.rms(x)) → \(Loud.rms(y))")
    let y5 = Loud.up(x, rate: r, boost: 5)
    ok(Loud.rms(y5) > Loud.rms(y) * 1.12 && y5.map(abs).max()! <= 0.98, "「とても大きい」は「大きい」より大きい \(Loud.rms(y)) → \(Loud.rms(y5))")
    let top = y.map { abs($0) }, cut = top.filter { $0 >= 0.979 }.count
    ok(top.max()! <= 0.98 && cut < y.count / 200, "声が割れない \(cut)")
    ok(Loud.up(x, rate: r, boost: 1) == x && Loud.up([], rate: r, boost: 3).isEmpty && Loud.up([0, 0], rate: r, boost: 3) == [0, 0], "ふつう・空・無音はそのまま")
    // 録音の声：波の形をつぶさない（決まった高さの音に、ほかの高さの音が混ざらない）
    let tone = (0..<24000).map { (i: Int) -> Float in
        let t = Double(i) * 2 * Double.pi / 24000, v = 0.45 + 0.45 * sin(t * 3)
        return Float(sin(t * 440) * v)
    }
    func dirt(_ z: [Float]) -> Double {
        // 440Hz の3倍・5倍の高さにある音の割合
        func at(_ f: Double) -> Double {
            var a = 0.0, b = 0.0
            for (i, v) in z.enumerated() { let w = Double(i) * 2 * Double.pi * f / 24000; a += Double(v) * cos(w); b += Double(v) * sin(w) }
            return (a * a + b * b).squareRoot()
        }
        return (at(1320) + at(2200)) / at(440)
    }
    let c1 = Loud.clean(tone, rate: 24000, boost: 2.8), c2 = Loud.clean(tone, rate: 24000, boost: 5), u1 = Loud.up(tone, rate: 24000, boost: 2.8)
    ok(dirt(c1) < 0.01 && dirt(c2) < 0.01 && dirt(u1) > 0.03, "録音の声は割れない \(dirt(u1)) → \(dirt(c1))・\(dirt(c2))")
    ok(Loud.rms(c1) > Loud.rms(tone) * 1.1 && Loud.rms(c2) > Loud.rms(c1) && c2.map(abs).max()! <= 0.9001 && Loud.clean([], rate: 24000, boost: 5).isEmpty, "録音の声も大きくなる \(Loud.rms(tone)) → \(Loud.rms(c1))・\(Loud.rms(c2))")
    ok(Loud.wav(y, rate: r).count == 44 + y.count * 2, "鳴らせる形")
}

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
// 岐阜・三重。答えは国交省の元の表から（笠原町853・伊佐美900・東日野町1772・安部田1976）
for (f, la, lo, n) in [("21", 35.298866, 137.168668, 853), ("21", 35.527805, 136.781166, 900), ("24", 34.956984, 136.590680, 1772), ("24", 34.595356, 136.061887, 1976)] {
    let S = ["banchi-\(f)", "chiban-\(f)"].compactMap { try? Data(contentsOf: URL(fileURLWithPath: "Resources/\($0).bin")) }.compactMap(BanchiStore.init)
    // 土地ごとの番号がある所は、まとめた番号の代わりにそちらが出る
    let hit = S.flatMap { $0.points(south: la - 0.003, west: lo - 0.003, north: la + 0.003, east: lo + 0.003, limit: 9999) }.contains { $0.numbers.contains(n) }
    ok(hit, "県\(f)の番地 \(n)")
}
// 地域の一覧
do {
    func list(_ id: String, _ file: String) -> Data {
        Data("{\"format\":1,\"date\":\"20261229\",\"regions\":[{\"id\":\"\(id)\",\"name\":\"三重県\",\"files\":[{\"kind\":\"map\",\"file\":\"\(file)\",\"size\":10400000,\"raw\":20000000,\"sha256\":\"a\"},{\"kind\":\"roads\",\"file\":\"b.z\",\"size\":1,\"raw\":2,\"sha256\":\"b\"}]}]}".utf8)
    }
    ok(RegionList.read(list("mie", "mie-map-20261229.z")).map { RegionList.megabytes($0.regions[0].size) } == "10MB", "地域の一覧を読む")
    ok(RegionList.read(list("../mie", "a.z")) == nil && RegionList.read(list("mie", "../../a.z")) == nil && RegionList.read(Data("<html>".utf8)) == nil, "おかしい一覧は読まない")
}
ok(NavText.phrase(Maneuver(along: 0, text: "下津で右方向 県道62号（名古屋方面）へ", kind: .right)) == "下津で右方向、県道62号、名古屋方面へ", "声の文の切れ目")
// 道が重なる所：輪を回って、同じ場所の上をもう一度通る
do {
    var ring = [at(-300, 0), at(0, 0)]
    for k in 1...24 { let a = Double(k) * .pi / 12; ring.append(at(60 * sin(a), 60 - 60 * cos(a))) }
    ring.append(at(400, 0))
    let p = RoutePlan(steps: [RouteStepIn(points: ring, text: "目的地付近です")]), t = GuidanceTracker(plan: p)
    var s = 0.0, worst = 0.0, off = 0
    while s < p.length - 40 {
        let g = p.point(s)!, x = GeoPoint(lat: g.lat + 3 / r, lon: g.lon - 3 / r)
        if let u = t.update(x, course: p.bearing(s)!, speed: 8, accuracy: 6) { worst = max(worst, abs(u.along - s)); if u.offRoute { off += 1 } }
        s += 8
    }
    ok(worst < 25 && off == 0, "輪の道で飛ばない \(Int(worst))m 外れ\(off)")
}
// 行き先の手前の赤信号
do {
    let p = RoutePlan(steps: [RouteStepIn(points: [at(0, 0), at(1000, 0)], text: "左方向"), RouteStepIn(points: [at(1000, 0), at(1000, 40)], text: "目的地付近です")])
    let t = GuidanceTracker(plan: p)
    var end = false
    for _ in 0..<90 { if t.update(at(965, 0), course: nil, speed: 0, accuracy: 5)?.arrived == true { end = true } }
    ok(!end, "曲がり角が残っている間は、止まっても終わらない")
    let t2 = GuidanceTracker(plan: RoutePlan(steps: [RouteStepIn(points: [at(0, 0), at(1000, 0)], text: "目的地付近です")]))
    var n = 0
    for i in 1..<60 where n == 0 { if t2.update(at(940, 0), course: nil, speed: 0, accuracy: 5)?.arrived == true { n = i } }
    ok(n == 20, "すぐ手前で止まり続けたら着いた事にする \(n)")
}
do {
    var m = CameraMemo(); let g = at(0, 0)
    ok(m.tell(g, now: 0) && !m.tell(g, now: 1) && !m.tell(at(12, 0), now: 80) && !m.tell(g, now: 160), "オービスは前にある間は1回だけ")
    ok(m.tell(at(500, 0), now: 161) && m.tell(g, now: 400), "別の物と、帰り道ではまた知らせる")
}
// 道のデータ（tools/fetch-data.sh で取ってくる）
ok(RoadGuide.fits(["through", "right"], .right) && !RoadGuide.fits(["through"], .right) && RoadGuide.fits([], .straight), "車線の当てはめ")
ok(Roads(Data("BAN1".utf8)) == nil, "違うデータは読まない")
if let d = try? Data(contentsOf: URL(fileURLWithPath: "Resources/roads.bin"), options: .mappedIfSafe), let r = Roads(d) {
    // 名古屋高速の下の国道でも、向きの合う道だけ
    let g = GeoPoint(lat: 35.1709, lon: 136.8841)
    ok(!r.near(g, within: 80).isEmpty, "名古屋駅前に道がある")
    var loose = 0
    for i in stride(from: 0, to: r.edges, by: 997) {
        let s = r.shape(i << 1), b = r.shape(i << 1 | 1)
        var l = 0.0
        for k in 1..<s.count { l += s[k - 1].distance(to: s[k]) }
        if abs(l - r.length(i << 1)) > max(0.5, l * 0.01) || s.first != b.last || s.last != r.at(r.end(i << 1)) { loose += 1 }
        for k in r.outRange(r.end(i << 1)) where r.start(r.out(k)) != r.end(i << 1) || !r.open(r.out(k)) { loose += 1 }
    }
    ok(loose == 0, "道の形と長さとつながりが合う \(loose)")
    // 道の上をそのまま走ったら、同じ道だと分かる
    var tried = 0, same = 0
    for i in stride(from: 0, to: r.edges, by: 1499) where r.length(i << 1) > 60 && r.kind(i << 1) < 6 {
        let line = r.open(i << 1) ? i << 1 : i << 1 | 1, s = r.shape(line)
        let g = RoadGuide(RoutePlan(steps: [RouteStepIn(points: s, text: "")]), r)
        tried += 1
        if g.spans.contains(where: { $0.line == line && $0.to - $0.from > r.length(line) * 0.7 }) { same += 1 }
    }
    ok(tried > 50 && Double(same) > Double(tried) * 0.97, "走っている道が分かる \(same)/\(tried)")
    // 電波が無い時の道探し。稲沢駅のあたり → 名古屋駅（Apple は 14〜16km・29〜31分）
    let a = GeoPoint(lat: 35.2510, lon: 136.8130), b = GeoPoint(lat: 35.1709, lon: 136.8815)
    for (avoid, name) in [(false, "ふつう"), (true, "有料なし")] {
        guard let q = Router(roads: r, avoidTolls: avoid).find(from: a, course: nil, to: b) else { ok(false, "道が見つかる \(name)"); continue }
        let p = RoutePlan(steps: q.steps)
        ok(q.length > 13_000 && q.length < 18_000 && q.time > 1200 && q.time < 2400, "\(name) \(Int(q.length))m \(Int(q.time / 60))分")
        ok(abs(p.length - q.length) < 60 && p.points[0].distance(to: a) < 80 && p.points.last!.distance(to: b) < r.near(b, within: 300)[0].offset + 30, "\(name) 線が端から端までつながる \(Int(p.length)) \(Int(p.points[0].distance(to: a))) \(Int(p.points.last!.distance(to: b)))")
        ok(!avoid || !q.tolls, "\(name) 有料")
        ok(p.maneuvers.last?.kind == .arrive && p.maneuvers.dropLast().allSatisfy { $0.kind != .straight }, "\(name) 案内の文の向きが読める")
        let gd = RoadGuide(p, r), full = gd.seconds(from: 0)
        ok(abs(full - q.time) < q.time * 0.15 && gd.seconds(from: p.length) < 1 && gd.seconds(from: p.length / 2) < full, "\(name) 着くまでの秒 \(Int(full))/\(Int(q.time))")
        // 禁止の曲がり方と一方通行を守っているか、道をなぞって確かめる
        let t = RoadGuide(p, r).spans.filter { $0.to - $0.from > 1 }
        var bad = 0
        for i in t.indices.dropFirst() where r.banned(t[i - 1].line, t[i].line) { bad += 1 }
        ok(bad == 0 && t.allSatisfy { r.open($0.line) }, "\(name) 一方通行・曲がれない所")
    }
    ok(Router(roads: r).find(from: a, course: nil, to: GeoPoint(lat: 35.68, lon: 139.76)) == nil, "データの外は見つからないと返す")
} else { print("道のデータが無いので、道のテストは飛ばした") }
if let d = try? Data(contentsOf: URL(fileURLWithPath: "Resources/map.bin"), options: .mappedIfSafe), let m = MapData(d) {
    let nagoya = GeoPoint(lat: 35.1709, lon: 136.8815)
    ok(m.search("稲沢駅", near: nagoya).first.map { $0.at.distance(to: GeoPoint(lat: 35.2514, lon: 136.8222)) < 1500 } ?? false || m.search("稲沢", near: nagoya).contains { $0.kind == 4 }, "名前で探す（稲沢）")
    ok(m.search("ｲｵﾝ", near: nagoya).contains { $0.name.contains("イオン") }, "半角のカナでも探せる")
    ok(m.search("ありえない名前の店", near: nagoya).isEmpty, "無い物は無い")
    ok(!m.nearby([7], nagoya).isEmpty, "近くのガソリンスタンド")
    var n = 0, wild = 0
    m.shapes(south: 35.245, west: 136.815, north: 35.255, east: 136.829, near: true, want: { $0 == 5 }) { _, r in
        n += 1
        for p in r[0] where p.lat < 35.22 || p.lat > 35.28 || p.lon < 136.79 || p.lon > 136.86 { wild += 1; _ = p }
    }
    ok(n > 500 && wild == 0, "稲沢駅のまわりの建物 \(n) 形のおかしい点 \(wild)")
    n = 0
    m.shapes(south: 34.6, west: 136.7, north: 35.4, east: 137.8, near: false, want: { _ in true }) { _, _ in n += 1 }
    ok(n > 5000, "引いた時の地図 \(n)")
} else { print("地図のデータが無いので、地図のテストは飛ばした") }
// ダウンロードする地域とつなぐ（tools/fetch-maps.py で取ってくる）
do {
    func bin(_ n: String) -> Data? { try? Data(contentsOf: URL(fileURLWithPath: "Resources/\(n).bin"), options: .mappedIfSafe) }
    if let a = bin("roads"), let g = bin("extra/gifu-roads"), let m = bin("extra/mie-roads"), let am = bin("map"), let gm = bin("extra/gifu-map"), let mm = bin("extra/mie-map"),
       let one = Roads(a), let all = Roads([a, g, m]), let maps = MapData([am, gm, mm]), let own = MapData(am) {
        ok(Roads([a, Data("x".utf8)]) == nil && all.edges > one.edges, "道 \(one.edges) → \(all.edges)")
        ok(all.cameras.count == one.cameras.count && one.cameras.count >= 10, "オービスは初めから全部入っている \(one.cameras.count)")
        // 固定式オービス：高架の上と下・反対向き・自分で足す・消す
        let base = all.cameras.map { $0.placed(on: all) }
        ok(base.filter { $0.high != nil && $0.axis != nil }.count == base.count, "どのオービスも、付いている道が分かる \(base.map { ($0.high == true ? "高" : "下") + String(Int($0.axis ?? -1)) })")
        var book = CameraBook()
        let list = book.all(base), ono = CameraBook.known[0]
        ok(list.count == base.count + 1, "確かめた所も入っている")
        let up = all.near(ono.at, within: 25).filter { all.kind($0.line) == 0 }, down = all.near(ono.at, within: 25).filter { all.kind($0.line) != 0 }
        ok(!up.isEmpty && !down.isEmpty, "上の高速と下の道の両方がある所 \(up.count)・\(down.count)")
        func pass(_ h: Roads.Hit, _ cams: [SpeedCamera]) -> Int {
            // その道を前後へたどったルート
            var ds = [h.line]
            for _ in 0..<12 { if let n = all.outRange(all.end(ds.last!)).map({ all.out($0) }).filter({ $0 != ds.last! ^ 1 && (all.kind($0) == 0) == (all.kind(h.line) == 0) }).min(by: { angleGap(all.shape($0)[0].bearing(to: all.shape($0)[1]), h.bearing) < angleGap(all.shape($1)[0].bearing(to: all.shape($1)[1]), h.bearing) }) { ds.append(n) } }
            var pts: [GeoPoint] = []; for d in ds { pts += pts.isEmpty ? all.shape(d) : Array(all.shape(d).dropFirst()) }
            return RoadGuide(RoutePlan(steps: [RouteStepIn(points: pts, text: "")]), all, cameras: cams).cameras.count
        }
        let east = up.filter { angleGap($0.bearing, 88) < 30 }, west = up.filter { angleGap($0.bearing, 268) < 30 }
        ok(!east.isEmpty && east.allSatisfy { pass($0, [ono]) == 1 }, "上の高速を東へ走る時は知らせる")
        ok(!west.isEmpty && west.allSatisfy { pass($0, [ono]) == 0 }, "西へ走る時は知らせない")
        ok(down.allSatisfy { pass($0, [ono]) == 0 }, "下の道では知らせない \(down.count)")
        let here = SpeedCamera(lat: 35.2, lon: 136.9, heading: 90, high: false)
        ok(book.add(here, base) && !book.add(here, base) && book.all(base).count == list.count + 1, "自分で足す。同じ所は2回足せない")
        var back = here; back.heading = 270
        ok(book.add(back, base) && book.all(base).count == list.count + 2, "反対向きは別の物")
        ok(!book.add(SpeedCamera(lat: ono.lat, lon: ono.lon, heading: 85, high: true), base), "初めからある所には足さない")
        let saved = try! JSONDecoder().decode(CameraBook.self, from: JSONEncoder().encode(book)); ok(saved == book, "しまって戻しても同じ")
        book.remove(book.all(base).last!); ok(book.own.count == 1 && book.own[0].heading == 90, "足した物を消す")
        book.remove(base[0]); ok(book.all(base).count == list.count && !book.all(base).contains(base[0]), "初めからある物も消せる")
        book.bringBack(); ok(book.all(base).contains(base[0]), "消した物を元に戻す")
        let typed = SpeedCamera.read(Data("[[35.1,136.9,90,1,80],[35.2,136.8,-1,0,0],[1]]".utf8))
        ok(typed.count == 2 && typed[0].heading == 90 && typed[0].high == true && typed[1].heading == nil && SpeedCamera.read(Data("x".utf8)).isEmpty, "手元で足す一覧を読む")
        // 昔の情報だけの物
        let old = SpeedCamera.read(Data("[[\(ono.lat),\(ono.lon),88,1,60,1]]".utf8))[0]
        ok(old.maybe == true && east.allSatisfy { pass($0, [old]) == 0 }, "昔の情報だけの物は、声で知らせない")
        var b2 = CameraBook(); let gray = SpeedCamera(lat: 35.2, lon: 136.9, heading: 90, high: false, maybe: true)
        b2.trust(gray, [gray]); ok(b2.all([gray]).filter { $0.maybe == true }.isEmpty && b2.own.count == 1, "今もあると分かったら、声でも知らせる")
        ok(CameraBook.merged(base, [SpeedCamera(lat: base[0].lat, lon: base[0].lon, high: base[0].high, maybe: true)]).count == base.count, "重なる物は手元の一覧の方を使う")
        ok((try? JSONDecoder().decode(CameraBook.self, from: Data("{\"own\":[{\"lat\":35,\"lon\":136,\"limit\":0,\"own\":true}],\"gone\":[]}".utf8)))?.own.count == 1, "前の版で足した物も読める")
        // 手元の一覧そのもの（無ければ飛ばす）
        if let p = ProcessInfo.processInfo.environment["ORBIS"], let d = try? Data(contentsOf: URL(fileURLWithPath: p)) {
            let mine = SpeedCamera.read(d), merged = CameraBook.merged(all.cameras, mine).map { $0.placed(on: all) }
            print("一覧 \(mine.count) 合わせて \(merged.count) 声なし \(merged.filter { $0.maybe == true }.count)")
            var far = 0
            for c in merged where c.maybe != true {
                let hits = all.near(c.at, within: 25).filter { (all.kind($0.line) == 0) == c.high }
                if hits.isEmpty { far += 1; continue }
                let hit = hits.filter { c.fits(course: $0.bearing, high: c.high) }
                let rev = hits.filter { h in c.heading.map { angleGap($0, h.bearing) > 120 } ?? false }
                let other = all.near(c.at, within: 25).filter { (all.kind($0.line) == 0) != c.high && all.kind($0.line) < 4 }
                let good = hit.contains { pass($0, [c]) == 1 } && rev.allSatisfy { pass($0, [c]) == 0 } && other.allSatisfy { pass($0, [c]) == 0 }
                if !good { ok(false, "一覧 \(c.lat),\(c.lon) 向き\(c.heading ?? -1) \(hit.map { pass($0, [c]) }) 逆\(rev.map { pass($0, [c]) }) 別の道\(other.map { pass($0, [c]) })") }
            }
            ok(mine.count > 200, "一覧を1つずつ走って確かめた（地図の外 \(far)）")
        }
        let gates = TollGate.read(try! Data(contentsOf: URL(fileURLWithPath: "Resources/tolls.json")))
        ok(gates.count > 150 && gates.contains { $0.name == "一宮IC" } && !gates.contains { $0.name.isEmpty }, "料金所 \(gates.count)")
        var loose = 0
        for i in stride(from: 0, to: all.edges, by: 499) {
            if all.shape(i << 1).last != all.at(all.end(i << 1)) { loose += 1 }
            for k in all.outRange(all.end(i << 1)) where all.start(all.out(k)) != all.end(i << 1) { loose += 1 }
        }
        ok(loose == 0, "つないだ後の道のつながり \(loose)")
        let nagoya = GeoPoint(lat: 35.1709, lon: 136.8815), gifu = GeoPoint(lat: 35.4095, lon: 136.7565), tsu = GeoPoint(lat: 34.7341, lon: 136.5103)
        let takayama = GeoPoint(lat: 36.1412, lon: 137.2513), owase = GeoPoint(lat: 34.0707, lon: 136.1910), iga = GeoPoint(lat: 34.7670, lon: 136.1300)
        for (p, q, n, km, min) in [(nagoya, gifu, "名古屋→岐阜", 28.0...50, 25.0...75), (nagoya, tsu, "名古屋→津", 60...90, 45...110), (nagoya, takayama, "名古屋→高山", 140...190, 100...200),
                                   (gifu, tsu, "岐阜→津", 75...120, 60...150), (takayama, owase, "高山→尾鷲", 280...370, 200...380), (iga, gifu, "伊賀→岐阜", 90...150, 70...170)] {
            let t = Date()
            guard let x = Router(roads: all).find(from: p, course: nil, to: q) else { ok(false, "\(n) が見つかる"); continue }
            let s = Date().timeIntervalSince(t), plan = RoutePlan(steps: x.steps), gd = RoadGuide(plan, all)
            print(n, Int(x.length / 1000), "km", Int(x.time / 60), "分", String(format: "計算 %.2f秒", s))
            ok(km.contains(x.length / 1000) && min.contains(x.time / 60), "\(n) の距離と時間")
            ok(abs(plan.length - x.length) < 100 && plan.points.last!.distance(to: q) < 350, "\(n) の線がつながる")
            ok(abs(gd.seconds(from: 0) - x.time) < x.time * 0.15, "\(n) の道が分かる \(Int(gd.seconds(from: 0)))/\(Int(x.time))")
        }
        ok(own.covers(nagoya) && !own.covers(tsu) && !own.covers(takayama), "愛知だけの時の範囲")
        ok([nagoya, gifu, tsu, takayama, owase, iga].allSatisfy(maps.covers) && !maps.covers(GeoPoint(lat: 34.6937, lon: 135.5023)), "三県の範囲")
        ok(maps.search("尾鷲駅", near: nagoya).first.map { $0.at.distance(to: owase) < 3000 } ?? false, "三重の名前で探す")
        ok(maps.search("高山駅", near: nagoya).contains { $0.at.distance(to: takayama) < 1500 }, "岐阜の名前で探す")
        // 県境の粗いマスを2回描かない・県境の両側に道がある
        var seen: [String: Int] = [:]
        maps.shapes(south: 35.2, west: 136.5, north: 35.5, east: 136.9, near: false, want: { $0 == 1 }) { _, r in seen["\(r[0].count) \(r[0][0].lat) \(r[0][0].lon)", default: 0] += 1 }
        ok(seen.values.allSatisfy { $0 <= 2 }, "引いた地図で同じ形を何度も描かない \(seen.values.max() ?? 0)")
        ok(all.inside(south: 35.42, west: 136.8, north: 35.44, east: 136.82).count > 200 && one.inside(south: 35.44, west: 136.8, north: 35.46, east: 136.82).isEmpty, "箱の外の道")
    } else { print("岐阜・三重のデータが無いので、つなぐテストは飛ばした") }
}
// 録音の声
do {
    func wav(_ clips: [VoicePack.Clip], _ n: Int) -> Data {
        var d = Loud.wav((0..<n).map { Float($0) / 1000 }, rate: 24000)
        var j = try! JSONEncoder().encode(VoicePack.Index(name: "試し", clips: clips)); if j.count % 2 == 1 { j.append(32) }
        d.append(contentsOf: Array("koe ".utf8)); withUnsafeBytes(of: UInt32(j.count).littleEndian) { d.append(contentsOf: $0) }; d.append(j)
        return d
    }
    let v = VoicePack(wav([.init(key: "300右", from: 100, count: 50), .init(key: "先左", from: 200, count: 20), .init(key: "寄左", from: 300, count: 10), .init(key: "直右", from: 990, count: 50)], 1000))
    ok(v?.name == "試し" && v?.rate == 24000, "録音の声を読む")
    let a = v?.samples([.ahead(310, .right)]) ?? []
    ok(a.count == 50 && abs(a[0] - 0.1) < 0.001, "距離と向きの合う録音 \(a.count)")
    ok(v?.samples([.ahead(300, .left)])?.count == 20, "距離の合う録音が無ければ、距離の無い物")
    ok(v?.samples([.ahead(300, .right), .lane(left: true)])?.count == 50 + 6000 + 10, "2つ続ける時は間を空ける")
    ok(v?.samples([.ahead(300, .right), .then(.right)]) == nil && v?.samples([]) == nil, "1つでも無ければ、いつもの声")
    ok(v?.has("直右") == false, "はみ出した録音は使わない")
    ok(VoicePack(Loud.wav([0, 0.1], rate: 24000)) == nil && VoicePack(Data([1, 2, 3])) == nil && VoicePack(wav([], 10).prefix(50)) == nil, "目次の無いファイルは断る")
    ok(Cue.ahead(1480, .right).keys.first == "1500右" && Cue.ahead(960, .left).keys.first == "1000左" && Cue.ahead(40, .left).keys.first == "100左", "距離の丸めは声の文と同じ")
    ok(Cue.soon(.keepLeft).keys == ["直寄左", "寄左"] && Cue.soon(.arrive).keys.isEmpty && Cue.ahead(700, .keepRight).keys == ["遠寄右", "寄右"] && Cue.ahead(300, .keepRight).keys == ["近寄右", "寄右"], "車線を保つ案内は、近づくと言い方が変わる")
    // 同じ言い方が続かない
    let many = VoicePack(wav((0..<6).map { .init(key: "直右", from: $0 * 10, count: 5) } + [.init(key: "直左", from: 90, count: 5)], 600))
    let run = (0..<200).compactMap { _ in many?.samples([.soon(.right)])?.first }
    ok(run.count == 200 && (1..<200).allSatisfy { run[$0] != run[$0 - 1] } && Set(run).count == 6 && many?.samples([.soon(.left)]) != nil && many?.samples([.soon(.left)]) != nil, "同じ言い方を続けない（1つしか無ければ、それを言う）")
    // 声の文と印がいつも同じ向き・同じ数
    let turns: [(String, TurnKind)] = [("右方向です", .right), ("左方向です", .left), ("斜め右方向です", .slightRight), ("斜め左方向です", .slightLeft)]
    var n = 0, same = true
    for (i, t) in turns.enumerated() {
        let o = GeoPoint(lat: 35, lon: 137), c = GeoPoint(lat: 35.01, lon: 137), e = GeoPoint(lat: 35.01, lon: i % 2 == 0 ? 137.01 : 136.99)
        let g = GuidanceTracker(plan: RoutePlan(steps: [RouteStepIn(points: [o, c], text: t.0), RouteStepIn(points: [c, e], text: "目的地です")]))
        for k in 0..<110 {
            guard let u = g.update(GeoPoint(lat: 35 + Double(k) * 0.0001, lon: 137), course: 0, speed: 11, accuracy: 5), let s = u.speech else { continue }
            n += 1
            let w = u.cue.first.map { c -> Bool in if case let .ahead(_, k) = c { return k == t.1 && s.contains("先") }; if case let .soon(k) = c { return k == t.1 && s.contains("まもなく") }; return c == .near } ?? false
            same = same && w
        }
    }
    ok(same && n >= 8, "声の文と録音の印が合う \(n)")
    let w = VoicePack(wav((0..<5).map { .init(key: VoicePack.chat, from: $0 * 100, count: 100) }, 600))
    let t = (0..<20).map { _ in w?.chatter(3) ?? [] }
    ok(t.allSatisfy { $0.count >= 300 + 9600 && $0.count <= 300 + 24000 } && Set(t.map { $0[0] }).count > 1, "ひとりごとは毎回ちがう組み合わせ")
    ok(v?.chatter(3) == nil && w?.chatter(9).map { $0.count > 500 } == true, "ひとりごとの録音が無い・足りない時")
    // 走りながら、ひとりごとの途中で案内が始まらない。街なか（角が 400m おき）でも言える
    var hit = 0, chats = 0, town = 0
    for (gap, v) in [(6600.0, 8.0), (6600, 14), (6600, 18), (6600, 25), (400, 8), (400, 12), (900, 14)] {
        for s in 0..<40 {
            let n = Int(6600 / gap), pt = { (k: Int) in GeoPoint(lat: 35 + gap * Double((k + 1) / 2) / 111_195, lon: 137 + gap * Double(k / 2) / 91_000) }
            let g = GuidanceTracker(plan: RoutePlan(steps: (0..<max(2, n)).map { RouteStepIn(points: [pt($0), pt($0 + 1)], text: $0 % 2 == 0 ? "右方向です" : "左方向です") }))
            var k = ChatterClock(), end = -1.0, x = 0.0, now = 0.0
            while x < 6500 {
                let i = Int(x / gap), f = x / gap - Double(i), a = pt(i), b = pt(i + 1)
                if let u = g.update(GeoPoint(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f), course: i % 2 == 0 ? 0 : 90, speed: v, accuracy: 5) {
                    if u.speech != nil { if now < end { hit += 1 }; end = now + 4 }
                    else if let r = k.due(now: now, every: 25 + Double(s), quiet: u.quiet, speed: v, busy: now < end) { end = now + r; chats += 1; if gap < 1000 { town += 1 } }
                }
                x += v; now += 1
            }
        }
    }
    ok(hit == 0 && chats > 1000 && town > 800, "ひとりごとと案内がぶつからない \(hit)/\(chats)（街なか \(town)）")
    ok((0..<30).allSatisfy { _ in (w?.chatter(4, within: 0.5)?.count ?? 0) <= 12000 }, "ひとりごとは決めた秒に収まる")
}
// 名古屋市内。OSM上で右折できる二つの分岐の間は約32m。
do {
    let points = [
        GeoPoint(lat: 35.176069, lon: 136.929035),
        GeoPoint(lat: 35.175598, lon: 136.928807),
        GeoPoint(lat: 35.175104, lon: 136.928574),
        GeoPoint(lat: 35.175002, lon: 136.928531),
        GeoPoint(lat: 35.174660, lon: 136.928367),
        GeoPoint(lat: 35.174480, lon: 136.928282),
        GeoPoint(lat: 35.174192, lon: 136.928154),
        GeoPoint(lat: 35.174121, lon: 136.928111),
        GeoPoint(lat: 35.173863, lon: 136.927998),
        GeoPoint(lat: 35.173763, lon: 136.927957),
        GeoPoint(lat: 35.173589, lon: 136.927926),
        GeoPoint(lat: 35.173495, lon: 136.927881),
        GeoPoint(lat: 35.173158, lon: 136.927720),
        GeoPoint(lat: 35.172930, lon: 136.927610),
        GeoPoint(lat: 35.172804, lon: 136.927550),
        GeoPoint(lat: 35.172731, lon: 136.927515),
        GeoPoint(lat: 35.172660, lon: 136.927481),
        GeoPoint(lat: 35.172773, lon: 136.927082),
        GeoPoint(lat: 35.172777, lon: 136.927052),
        GeoPoint(lat: 35.172838, lon: 136.926643),
    ]
    let plan = RoutePlan(steps: [
        RouteStepIn(points: Array(points[...16]), text: "右折"),
        RouteStepIn(points: Array(points[16...]), text: "目的地")
    ])
    let tracker = GuidanceTracker(plan: plan)
    let corner = plan.maneuvers[0].along
    let speed = 50.0 / 3.6
    let data = try? Data(contentsOf: URL(fileURLWithPath: "Resources/roads.bin"))
    let branches = data.flatMap { Roads($0) }.map {
        JunctionScene.branches(plan: plan, corner: corner, roads: $0)
    } ?? []
    let export = ProcessInfo.processInfo.environment["JUNCTION_FRAMES"]
    for distance in [300.0, 98, 97, 55, 33, 30, 10, 1, 0, -2, -8, -22] {
        let along = corner - distance
        let update = tracker.update(plan.point(along)!, course: plan.bearing(along), speed: speed, accuracy: 5)!
        let visible = distance <= 97 && distance >= -2
        ok(update.showJunction == visible, "50km/h 右折まで \(distance)m")
        if distance == 97 {
            ok(update.invalidatesVoice(at: corner) && !update.invalidatesVoice(at: nil), "古い予告だけを取り消し警報を残す")

            ok(update.cue.first?.keys.contains("直右") == true, "小窓と同時に直右の録音を要求")
        }
        if distance == -8 { ok(update.invalidatesVoice(at: corner), "通過後の録音待ちを破棄") }
        if distance == 55 && data != nil {
            ok(!update.invalidatesVoice(at: corner), "同じ角の直前案内を維持")
            ok(branches.contains { $0.first == points[13] }, "32m手前の脇道がある")
        }
        guard visible else { continue }
        let scene = JunctionScene(plan: plan, update: update, branches: branches, lanes: nil)!
        if data != nil {
            let expected = distance > 36 ? "手前は直進" : nil
            ok(scene.approachHint == expected, "分岐の手前だけ通過を案内 \(distance)m")
        }
        if distance == 1 { ok(update.turnDistance == "ここ", "曲がり角で0mと表示しない") }
        if distance == 55 {
            ok(JunctionScene.bypassHint(plan: plan, update: update, branches: []) == nil, "分岐不明なら案内を作らない")
            var opposite = update
            opposite.next.kind = .left
            ok(JunctionScene.bypassHint(plan: plan, update: opposite, branches: branches) == nil, "反対側の脇道は数えない")
            var following = update
            following.after = Maneuver(along: corner + 60, text: "左折", kind: .left)
            ok(following.followingDistance == "60 m先", "次の左折までの距離は右折地点から")
            for lane in [0, 5] {
                let directions = (0..<6).map { $0 == lane ? ["right"] : ["through"] }
                let lanes = RoadGuide.Lanes(at: corner, lanes: directions, good: directions.map { $0 == ["right"] }, kind: .right)
                let wide = JunctionScene(plan: plan, update: update, branches: branches, lanes: lanes)
                ok(wide != nil, "6車線の端でも小窓が消えない")
            }
        }
        ok(scene.faces.last!.points.allSatisfy { (0...360).contains($0.x) && (0...210).contains($0.y) },
           "現在地が画面内")
        if let export {
            func write(_ name: String, _ frame: JunctionScene) {
                let bytes = try! JSONEncoder().encode(frame.faces)
                try! bytes.write(to: URL(fileURLWithPath: export + "/" + name + ".json"))
            }
            write(String(Int(distance)), scene)
            try! (scene.approachHint ?? "").write(toFile: export + "/hint-\(Int(distance)).txt", atomically: true, encoding: .utf8)
            if distance == 30 {
                let lanes = RoadGuide.Lanes(at: corner, lanes: [["through"],["right"]],
                                           good: [false,true], kind: .right)
                write("demo", JunctionScene(plan: plan, update: update, branches: branches, lanes: lanes,
                     signs: [.init(x: 92, text: "北方面 ↑"), .init(x: 264, text: "東方面 →")])!)
            }
        }
    }
}

// ホームインジケータやノッチを除いた表示範囲。昼夜で寸法は共通。
for (width,height) in [(320,548), (375,647), (393,759), (430,839),
                       (568,320), (667,375), (724,354), (734,372), (814,409)] {
    let safe = CGRect(x: 0, y: 0, width: width, height: height)
    let layout = DriveLayout(safe.size)
    let frames = [layout.turn, layout.details, layout.arrival, layout.tools,
                  layout.menu, layout.speed, layout.weather]
    ok(frames.allSatisfy { safe.contains($0) }, "走行画面の端 \(width)×\(height)")
    for i in frames.indices {
        for j in frames.indices where j > i && frames[i].intersects(frames[j]) {
            ok(false, "走行画面の重なり \(width)×\(height) \(i),\(j)")
        }
    }
    ok(layout.menu.width / 5 >= 44 && layout.tools.height >= 196, "操作領域 \(width)×\(height)")
    // 地図の余白を除いた中央と、前方を表示するための下寄りの位置を確認。
    let viewport = CGRect(x: layout.mapLeft, y: layout.mapTop,
                          width: safe.width - layout.mapLeft - 8,
                          height: safe.height - layout.mapTop - layout.mapBottom)
    for fraction in [0.5, 0.64] {
        let car = CGRect(x: viewport.midX - 20, y: viewport.minY + viewport.height * fraction - 20,
                         width: 40, height: 40)
        ok(!frames.contains { $0.intersects(car) }, "自車の表示余地 \(width)×\(height) \(fraction)")
    }
    if let export = ProcessInfo.processInfo.environment["JUNCTION_FRAMES"] {
        let bytes = try! JSONEncoder().encode(frames)
        try! bytes.write(to: URL(fileURLWithPath: export + "/layout-\(width).json"))
    }
}

// 案内地点は実際の角より10m先。反対向きの小さな折れがその直後にある。
for right in [false, true] {
    let sign = right ? -1.0 : 1.0
    let p = RoutePlan(steps: [
        RouteStepIn(points: [at(0,0), at(100,0), at(100,10*sign)], text: right ? "右折" : "左折"),
        RouteStepIn(points: [at(101,20*sign), at(101,100*sign)], text: "目的地")
    ])
    let m = p.maneuvers[0]
    ok(abs(JunctionScene.corner(plan: p, turn: m) - 100) < 0.1, "手前の角を選ぶ \(m.kind)")
    let u = GuidanceTracker(plan: p).update(at(80,0), course: 90, speed: 12, accuracy: 5)!
    let scene = JunctionScene(plan: p, update: u, branches: [], lanes: nil)
    let head = scene?.faces.dropLast().last?.points ?? []
    ok(head.count == 3 && (180 - head[0].x) * sign > 35, "経路も案内側へ曲がる \(m.kind)")
}

do {
    let t = GuidanceTracker(plan: plan)
    func position(_ y: Double) -> GuidanceTracker.Update {
        t.update(at(960,y), course: 90, speed: 12, accuracy: 5)!
    }
    let u = position(0), key = u.next.along
    let lost = position(80)
    ok(u.speech != nil && lost.snapped == nil && !lost.invalidatesVoice(at: key), "GPSが1回ずれても直前の声を残す")
    let back = position(0)
    ok(back.speech == nil && !back.invalidatesVoice(at: key), "復帰しても言い直さない")
    _ = position(80)
    _ = position(80)
    let off = position(80)
    ok(off.offRoute && off.invalidatesVoice(at: key) && !off.invalidatesVoice(at: nil), "離脱確定で案内だけ停止")
    var row = RoadGuide.Lanes(at: key - 100, lanes: [["through"],["right"]], good: [true,false], kind: .straight)
    ok(row.visible(before: u.next), "右折より手前の直進交差点も車線を表示")
    row.at = key
    ok(!row.visible(before: u.next), "右折地点で直進車線を誤表示しない")
    row.kind = .right
    row.good = [false,true]
    ok(row.visible(before: u.next), "一致する右折車線を表示")
    row.lanes[0] = ["none"]
    ok(!row.visible(before: u.next), "不明な車線を補わない")
}

// routes リリースを指定して実行。案内文だけでなく投影後の白い三角形の向きも検査。
if let file = ProcessInfo.processInfo.environment["ROUTES"] {
    struct Sample: Decodable {
        struct Step: Decodable { let pts: [[Double]]; let text: String }
        let steps: [Step]
        let name: String
    }
    let routes = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: URL(fileURLWithPath: file)))
    var turns = 0, frames = 0, failures = 0
    for route in routes {
        let plan = RoutePlan(steps: route.steps.map {
            RouteStepIn(points: $0.pts.map { GeoPoint(lat: $0[0], lon: $0[1]) }, text: $0.text)
        })
        for (i, m) in plan.maneuvers.enumerated() where [.left,.right,.slightLeft,.slightRight].contains(m.kind) {
            turns += 1
            let right = m.kind == .right || m.kind == .slightRight
            var misses: [Int] = []
            for distance in [97,55,30,15,10,5,1,0,-2] {
                let s = min(plan.length, max(0, m.along - Double(distance)))
                let u = GuidanceTracker.Update(along: s, offset: 0, snapped: plan.point(s), bearing: plan.bearing(s)!,
                    next: m, after: plan.maneuvers[i+1], toNext: max(0,m.along-s), remaining: plan.length-s, showJunction: true)
                frames += 1
                let scene = JunctionScene(plan: plan, update: u, branches: [], lanes: nil)
                if let face = scene?.faces.dropLast().last, face.color == "FFFFFF", face.points.count == 3 {
                    let head = face.points
                    let side: CGFloat = right ? 1 : -1
                    if (head[0].x - 180) * side > 0,
                       head.allSatisfy({ (0...360).contains($0.x) && (0...210).contains($0.y) }),
                       (head[0].x - (head[1].x + head[2].x)/2) * side > 0.01 { continue }
                }
                misses.append(distance)
                failures += 1
            }
            if !misses.isEmpty { print(route.name, m.text, Int(m.along), misses) }
        }
    }
    ok(turns > 0 && failures == 0, "立体案内 \(routes.count)経路 \(turns)角 \(frames)場面 逆向き・欠落\(failures)")
}

if bad > 0 { print("失敗 \(bad)"); exit(1) }
print("全部OK")
