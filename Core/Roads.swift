import Foundation

/// 道のデータ（Resources/roads.bin。OpenStreetMap から tools/make-roads.py で作る。形もそこに書いてある）
/// 線は「道の番号<<1 | 逆向き」の番号で呼ぶ
/// 地域ごとのデータをいくつでも渡せる。番号はつないで1つに見せ、県境の点は OpenStreetMap の番号で同じ点にまとめる
final class Roads: @unchecked Sendable {
    private final class Part {
        let keep: NSData
        let p: UnsafeRawPointer
        let nodes: Int, adj: Int, edges: Int, cells: Int, bans: Int, texts: Int, cams: Int, border: Int
        let oAdj, oEdge, oShape, oCell, oList, oBan, oOff, oText, oCam: Int
        /// ほかの地域とつないだ時の、番号の始まり
        var node0 = 0, adj0 = 0, edge0 = 0, text0 = 0

        init?(_ data: Data) {
            guard data.count > 60, data.prefix(4) == Data("ROD1".utf8) else { return nil }
            keep = data as NSData
            p = keep.bytes
            let q = p
            let h = (0..<14).map { Int(q.loadUnaligned(fromByteOffset: 4 + $0 * 4, as: UInt32.self)) }
            nodes = h[0]; adj = h[1]; edges = h[2]; cells = h[4]; bans = h[6]; texts = h[7]; cams = h[9]; border = h[10]
            oAdj = 60 + (h[0] + 1) * 16
            oEdge = oAdj + h[1] * 4
            oShape = oEdge + h[2] * 36
            oCell = oShape + h[3] * 4
            oList = oCell + h[4] * 16
            oBan = oList + h[5] * 4
            oOff = oBan + h[6] * 8
            oText = oOff + (h[7] + 1) * 4
            oCam = oText + h[8]
            guard data.count == oCam + h[9] * 12 + h[10] * 8 else { return nil }
        }
        @inline(__always) func u32(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
        @inline(__always) func i32(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int32.self)) }
        @inline(__always) func u16(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
        @inline(__always) func i16(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int16.self)) }
        @inline(__always) func u8(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt8.self)) }
        func text(_ i: Int) -> String {
            guard i > 0 else { return "" }
            let a = u32(oOff + i * 4), b = u32(oOff + i * 4 + 4)
            return String(decoding: UnsafeRawBufferPointer(start: p + oText + a, count: b - a), as: UTF8.self)
        }
        func osm(_ n: Int) -> UInt64 { p.loadUnaligned(fromByteOffset: oCam + cams * 12 + n * 8, as: UInt64.self) }
        func cell(_ x: Int, _ y: Int) -> Range<Int> {
            var lo = 0, hi = cells
            while lo < hi {
                let m = (lo + hi) / 2, a = i32(oCell + m * 16), b = i32(oCell + m * 16 + 4)
                if (a, b) < (x, y) { lo = m + 1 } else { hi = m }
            }
            guard lo < cells, i32(oCell + lo * 16) == x, i32(oCell + lo * 16 + 4) == y else { return 0..<0 }
            let s = u32(oCell + lo * 16 + 8)
            return s..<(s + u32(oCell + lo * 16 + 12))
        }
    }
    private let parts: [Part]
    let nodes: Int, edges: Int
    private let adjs: Int
    /// 県境の点。同じ点は、先の地域の番号にまとめる
    private var same: [Int: Int] = [:]
    private var joined: [Int: Range<Int>] = [:]
    private var extra: [Int] = []

    convenience init?(_ data: Data) { self.init([data]) }
    init?(_ list: [Data]) {
        let ps = list.compactMap(Part.init)
        guard !ps.isEmpty, ps.count == list.count else { return nil }
        var n = 0, a = 0, e = 0, t = 0
        for q in ps { q.node0 = n; q.adj0 = a; q.edge0 = e; q.text0 = t; n += q.nodes; a += q.adj; e += q.edges; t += q.texts }
        parts = ps; nodes = n; adjs = a; edges = e
        guard ps.count > 1 else { return }
        var first: [UInt64: Int] = [:], groups: [Int: [(Part, Int)]] = [:]
        for q in ps {
            for i in 0..<q.border {
                let id = q.osm(i), g = q.node0 + i
                if let c = first[id] { same[g] = c } else { first[id] = g }
                groups[first[id]!, default: []].append((q, i))
            }
        }
        for (c, m) in groups where m.count > 1 {
            let s = extra.count
            for (q, i) in m {
                for k in q.u32(68 + i * 16)..<q.u32(84 + i * 16) { extra.append(q.u32(q.oAdj + k * 4) + q.edge0 << 1) }
            }
            joined[c] = (adjs + s)..<(adjs + extra.count)
        }
    }
    @inline(__always) private func find(_ i: Int, _ base: (Part) -> Int) -> Part {
        var k = parts.count - 1
        while k > 0, i < base(parts[k]) { k -= 1 }
        return parts[k]
    }
    @inline(__always) private func ofNode(_ n: Int) -> Part { parts.count == 1 ? parts[0] : find(n) { $0.node0 } }
    @inline(__always) private func ofEdge(_ i: Int) -> Part { parts.count == 1 ? parts[0] : find(i) { $0.edge0 } }
    @inline(__always) private func global(_ q: Part, _ i: Int) -> Int {
        i < q.border && !same.isEmpty ? same[q.node0 + i] ?? q.node0 + i : q.node0 + i
    }

    // MARK: 点と線

    func at(_ n: Int) -> GeoPoint {
        let q = ofNode(n), o = 60 + (n - q.node0) * 16
        return GeoPoint(lat: Double(q.i32(o)) / 1e6, lon: Double(q.i32(o + 4)) / 1e6)
    }
    func signal(_ n: Int) -> Bool { let q = ofNode(n); return q.u32(72 + (n - q.node0) * 16) & 1 == 1 }
    func crossing(_ n: Int) -> String { let q = ofNode(n); return q.text(q.u32(72 + (n - q.node0) * 16) >> 1) }
    /// その点から通れる線
    func outRange(_ n: Int) -> Range<Int> {
        let q = ofNode(n), i = n - q.node0
        if i < q.border, let r = joined[n] { return r }
        return (q.adj0 + q.u32(68 + i * 16))..<(q.adj0 + q.u32(84 + i * 16))
    }
    func out(_ i: Int) -> Int {
        if i >= adjs { return extra[i - adjs] }
        let q = parts.count == 1 ? parts[0] : find(i) { $0.adj0 }
        return q.u32(q.oAdj + (i - q.adj0) * 4) + q.edge0 << 1
    }

    @inline(__always) private func e(_ d: Int) -> (Part, Int) { let q = ofEdge(d >> 1); return (q, q.oEdge + (d >> 1 - q.edge0) * 36) }
    func start(_ d: Int) -> Int { let (q, o) = e(d); return global(q, q.u32(o + (d & 1) * 4)) }
    func end(_ d: Int) -> Int { let (q, o) = e(d); return global(q, q.u32(o + (1 - d & 1) * 4)) }
    func kind(_ d: Int) -> Int { let (q, o) = e(d); return q.u8(o + 14) }
    func flags(_ d: Int) -> Int { let (q, o) = e(d); return q.u8(o + 15) }
    func length(_ d: Int) -> Double { let (q, o) = e(d); return Double(q.u32(o + 16)) / 10 }
    func name(_ d: Int) -> String { let (q, o) = e(d); return q.text(q.u32(o + 20)) }
    func ref(_ d: Int) -> String { let (q, o) = e(d); return q.text(q.u32(o + 24)) }
    /// 名前のある、同じ名前の道か
    func sameName(_ a: Int, _ b: Int) -> Bool {
        let (q, o) = e(a), (r, u) = e(b), i = q.u32(o + 20), j = r.u32(u + 20)
        return i != 0 && j != 0 && (q === r ? i == j : q.text(i) == r.text(j))
    }
    func limit(_ d: Int) -> Int { let (q, o) = e(d); return q.u8(o + 28 + (d & 1)) }
    func open(_ d: Int) -> Bool { flags(d) & (1 << (d & 1)) != 0 }
    /// その向きの車線の数（0＝分からない）
    func laneCount(_ d: Int) -> Int { let (q, o) = e(d); return q.u8(o + 34 + (d & 1)) }
    /// 左から順に、車線ごとの行ける向き
    func lanes(_ d: Int) -> [[String]] {
        let (q, o) = e(d), s = q.text(q.u16(o + 30 + (d & 1) * 2))
        return s.isEmpty ? [] : s.split(separator: "|", omittingEmptySubsequences: false).map { $0.split(separator: ";").map(String.init) }
    }
    func shape(_ d: Int) -> [GeoPoint] {
        let (q, o) = e(d), a = q.u32(o), n = q.u16(o + 12), z = q.u32(o + 4)
        var la = q.i32(60 + a * 16), lo = q.i32(64 + a * 16), s = q.oShape + q.u32(o + 8) * 4
        var out = [GeoPoint(lat: Double(la) / 1e6, lon: Double(lo) / 1e6)]
        for _ in 0..<n {
            la += q.i16(s); lo += q.i16(s + 2); s += 4
            out.append(GeoPoint(lat: Double(la) / 1e6, lon: Double(lo) / 1e6))
        }
        out.append(GeoPoint(lat: Double(q.i32(60 + z * 16)) / 1e6, lon: Double(q.i32(64 + z * 16)) / 1e6))
        return d & 1 == 1 ? out.reversed() : out
    }
    func banned(_ a: Int, _ b: Int) -> Bool {
        let q = ofEdge(a >> 1), r = ofEdge(b >> 1)
        guard q === r else { return false }
        let a = a - q.edge0 << 1, b = b - q.edge0 << 1
        var lo = 0, hi = q.bans
        while lo < hi {
            let m = (lo + hi) / 2, x = q.u32(q.oBan + m * 8), y = q.u32(q.oBan + m * 8 + 4)
            if (x, y) < (a, b) { lo = m + 1 } else { hi = m }
        }
        return lo < q.bans && q.u32(q.oBan + lo * 8) == a && q.u32(q.oBan + lo * 8 + 4) == b
    }

    // MARK: 近くの道

    /// 四角の中にかかる道（地図を描く時にも使う）
    func inside(south: Double, west: Double, north: Double, east: Double) -> Set<Int> {
        var s = Set<Int>()
        for x in Int((south * 100).rounded(.down))...Int((north * 100).rounded(.down)) {
            for y in Int((west * 100).rounded(.down))...Int((east * 100).rounded(.down)) {
                for q in parts { for i in q.cell(x, y) { s.insert(q.u32(q.oList + i * 4) + q.edge0) } }
            }
        }
        return s
    }

    struct Hit { var line: Int; var offset: Double; var along: Double; var point: GeoPoint; var bearing: Double }

    /// 近くの道。向きが分かっている時は、その向きに走れる道だけ
    func near(_ g: GeoPoint, within r: Double, course: Double? = nil, gap: Double = 45, cache: Shapes? = nil) -> [Hit] {
        let dy = r / 111_000, dx = dy / cos(g.lat * .pi / 180)
        var out: [Hit] = []
        for i in inside(south: g.lat - dy, west: g.lon - dx, north: g.lat + dy, east: g.lon + dx) {
            let s = cache?.get(self, i) ?? shape(i << 1)
            var best: (o: Double, a: Double, p: GeoPoint, b: Double)?
            var run = 0.0
            for k in 0..<(s.count - 1) {
                let v = s[k].offset(to: s[k + 1]), w = s[k].offset(to: g)
                let l2 = v.x * v.x + v.y * v.y, l = l2.squareRoot()
                let t = l2 > 0 ? min(1, max(0, (v.x * w.x + v.y * w.y) / l2)) : 0
                let ex = w.x - v.x * t, ey = w.y - v.y * t, o = (ex * ex + ey * ey).squareRoot()
                if o <= r, o < best?.o ?? .infinity, l > 0 {
                    best = (o, run + l * t, GeoPoint(lat: s[k].lat + (s[k + 1].lat - s[k].lat) * t, lon: s[k].lon + (s[k + 1].lon - s[k].lon) * t), s[k].bearing(to: s[k + 1]))
                }
                run += l
            }
            guard let b = best else { continue }
            for d in [i << 1, i << 1 | 1] where open(d) {
                let br = d & 1 == 0 ? b.b : (b.b + 180).truncatingRemainder(dividingBy: 360)
                if let c = course, angleGap(c, br) > gap { continue }
                out.append(Hit(line: d, offset: b.o, along: d & 1 == 0 ? b.a : run - b.a, point: b.p, bearing: br))
            }
        }
        return out.sorted { $0.offset < $1.offset }
    }

    /// 同じ道の形を何度も作らないための控え
    final class Shapes {
        private var m: [Int: [GeoPoint]] = [:]
        func get(_ r: Roads, _ i: Int) -> [GeoPoint] {
            if let s = m[i] { return s }
            let s = r.shape(i << 1); m[i] = s; return s
        }
    }

    // MARK: オービス

    var cameras: [SpeedCamera] {
        parts.flatMap { q in
            (0..<q.cams).map { i in
                let o = q.oCam + i * 12
                return SpeedCamera(lat: Double(q.i32(o)) / 1e6, lon: Double(q.i32(o + 4)) / 1e6, limit: q.u16(o + 10))
            }
        }
    }

    /// 案内していない時の、今走っている道
    func now(_ g: GeoPoint, course: Double, last: Int?) -> Int? {
        let h = near(g, within: 25, course: course, gap: 35)
        return h.min { cost($0, last) < cost($1, last) }?.line
    }
    private func cost(_ h: Hit, _ last: Int?) -> Double {
        guard let l = last else { return h.offset }
        return h.offset + (h.line == l || start(h.line) == end(l) ? 0 : 8)
    }
}

/// オービスを知らせたかどうか。前にある間は1回だけ。通り過ぎてしばらくしたら（帰り道など）、また知らせる
struct CameraMemo {
    private var seen: [(at: GeoPoint, time: Double)] = []
    mutating func tell(_ p: GeoPoint, now: Double) -> Bool {
        seen.removeAll { now - $0.time > 90 }
        if let i = seen.firstIndex(where: { $0.at.distance(to: p) < 30 }) { seen[i].time = now; return false }
        seen.append((p, now))
        return true
    }
}

/// Apple のルートの線を道のデータに重ねて、車線・制限速度・オービスを取り出した物
struct RoadGuide {
    struct Lanes: Equatable {
        var at: Double          // 出発からの m（この交差点）
        var lanes: [[String]]   // 左から
        var good: [Bool]        // 走ってよい車線
        var kind: TurnKind      // この交差点でどっちへ行くか

        // 直進で通過する途中の交差点には、次の右左折とは別に車線の列を出す。
        func visible(before next: Maneuver) -> Bool {
            let through = kind == .straight && at < next.along - 12
            guard through || (kind == next.kind && abs(at - next.along) <= 12) else { return false }
            return lanes.allSatisfy { ways in
                !ways.isEmpty && ways.allSatisfy {
                    ["left", "right", "through", "reverse", "sharp_left", "sharp_right",
                     "slight_left", "slight_right", "merge_to_left", "merge_to_right"].contains($0)
                }
            }
        }
    }
    struct Span { var from: Double; var to: Double; var line: Int }
    /// at＝出発からの m、place＝本当の場所
    struct Watch: Equatable { var at: Double; var limit: Int; var place: GeoPoint }

    private(set) var spans: [Span] = []
    private(set) var lanes: [Lanes] = []
    private(set) var cameras: [Watch] = []
    /// 曲がる前に寄っておく側（片側2車線より広い道だけ）。車線の矢印は、愛知ではデータがほとんど無い（2026-12-28 に数えて 161 本）
    struct Side: Equatable { var at: Double; var left: Bool; var fast: Bool }
    private(set) var sides: [Side] = []

    init(_ plan: RoutePlan, _ r: Roads, cameras all: [SpeedCamera]? = nil) {
        spans = Self.trace(plan, r)
        for (i, s) in spans.enumerated() {
            let l = r.lanes(s.line)
            // 前の道が短い切れ端でなければ、その先の交差点の車線
            guard l.count > 1, s.to - s.from > 1 else { continue }
            // 同じ道が続いているだけの所は、次の道の車線に任せる
            if i + 1 < spans.count, r.outRange(r.end(s.line)).count(where: { r.out($0) != s.line ^ 1 }) < 2,
               !r.lanes(spans[i + 1].line).isEmpty { continue }
            let turn = plan.maneuvers.first { $0.along > s.to - 15 && $0.along < s.to + 60 }
            let kind = turn?.kind ?? Self.bend(plan, s.to)
            guard kind != .arrive else { continue }
            let good = l.map { Self.fits($0, kind) }
            // 図の車線と案内が食い違う所（どれも当てはまらない）は出さない
            guard good.contains(true) else { continue }
            if let last = lanes.last, s.to - last.at < 25 { lanes.removeLast() }
            lanes.append(Lanes(at: s.to, lanes: l, good: good, kind: kind))
        }
        for m in plan.maneuvers {
            let left: Bool
            switch m.kind {
            case .left, .slightLeft, .keepLeft: left = true
            case .right, .slightRight, .keepRight, .uturn: left = false
            default: continue
            }
            // 曲がる 40〜150m 手前の道が 2車線以上ある時だけ。すぐ前にも曲がり角がある時は、寄る暇が無いので出さない
            let before = spans.filter { $0.to > m.along - 150 && $0.from < m.along - 40 }
            guard let n = before.map({ r.laneCount($0.line) }).max(), n > 1 else { continue }
            guard !plan.maneuvers.contains(where: { $0.along < m.along - 1 && $0.along > m.along - 150 }) else { continue }
            sides.append(Side(at: m.along, left: left, fast: before.contains { r.kind($0.line) == 0 }))
        }
        watch(all ?? r.cameras.map { $0.placed(on: r) }, plan, r)
        // 道ごとの速さで、行き先までの秒を足しておく
        var t = 0.0, at = 0.0
        ride = [(0, 0)]
        func add(_ to: Double, _ kmh: Double, _ wait: Double) {
            guard to > at else { t += wait; return }
            t += (to - at) / kmh * 3.6 + wait; at = to; ride.append((at, t))
        }
        for s in spans {
            add(s.from, 30, 0)
            add(s.to, Router.speed(r, s.line), r.signal(r.end(s.line)) ? Router.signalWait : 0)
        }
        add(plan.length, 30, 0)
    }
    private var ride: [(at: Double, t: Double)] = []
    /// ここから行き先までの秒の目安（高速と下道の速さの違いを入れるため。本当の時間には、呼ぶ側で合わせる）
    func seconds(from along: Double) -> Double {
        guard let e = ride.last else { return 0 }
        guard let i = ride.firstIndex(where: { $0.at > along }), i > 0 else { return along <= 0 ? e.t : 0 }
        let a = ride[i - 1], b = ride[i]
        return e.t - (a.t + (b.t - a.t) * (along - a.at) / (b.at - a.at))
    }

    func limit(_ along: Double, _ r: Roads) -> Int {
        guard let s = spans.first(where: { $0.from <= along && along <= $0.to }) else { return 0 }
        return r.limit(s.line)
    }
    /// 寄っておく側。高速は 1.2km、ほかは 400m 手前から
    func side(_ along: Double) -> Side? {
        guard let s = sides.first(where: { $0.at > along }), s.at - along < (s.fast ? 1200 : 400) else { return nil }
        return s
    }
    /// これから通る車線。前の交差点を過ぎてから、手前 reach m で出す
    func lanes(_ along: Double, reach: Double) -> Lanes? {
        guard let l = lanes.first(where: { $0.at > along }), l.at - along <= reach else { return nil }
        return l
    }

    static func fits(_ lane: [String], _ k: TurnKind) -> Bool {
        let want: Set<String>
        switch k {
        case .left: want = ["left", "sharp_left", "slight_left"]
        case .right: want = ["right", "sharp_right", "slight_right"]
        case .slightLeft, .keepLeft: want = ["slight_left", "left", "merge_to_left"]
        case .slightRight, .keepRight: want = ["slight_right", "right", "merge_to_right"]
        case .uturn: want = ["reverse", "right"]
        case .straight, .arrive: return lane.isEmpty || lane.contains("through") || lane.contains("none")
        }
        return lane.contains { want.contains($0) }
    }

    /// 案内の無い交差点でも、線の曲がり方で向きを見る
    private static func bend(_ p: RoutePlan, _ at: Double) -> TurnKind {
        guard let a = p.point(at - 25), let b = p.point(at), let c = p.point(at + 45), let d = p.point(at + 70), b.distance(to: c) > 5 else { return .straight }
        let g = (c.bearing(to: d) - a.bearing(to: b) + 540).truncatingRemainder(dividingBy: 360) - 180
        return abs(g) < 50 ? .straight : g < 0 ? .left : .right
    }

    /// 線を 12m ごとに見て、近くて向きの合う道をつなぐ（全体で一番自然なつながりを選ぶ）
    /// ルートの上にあって、走る道と向きが合うオービス
    mutating func watch(_ all: [SpeedCamera], _ plan: RoutePlan, _ r: Roads) {
        let spans = spans
        func high(_ m: RoutePlan.Match) -> Bool? {
            spans.first { $0.to > m.along }.flatMap { $0.from < m.along + 30 ? r.kind($0.line) == 0 : nil }
        }
        cameras = all.compactMap { c in
            if c.maybe == true { return nil }
            // 行きと帰りで2回通る時は、向きの合う方
            let m = plan.match(c.at) { m in m.offset < 25 && c.fits(course: m.bearing, high: high(m)) ? m.offset : 1000 + m.offset }
            guard let m, m.offset < 25, c.fits(course: m.bearing, high: high(m)) else { return nil }
            return Watch(at: m.along, limit: c.limit, place: c.at)
        }.sorted { $0.at < $1.at }
    }

    static func trace(_ plan: RoutePlan, _ r: Roads) -> [Span] {
        struct Node { var hit: Roads.Hit; var cost: Double; var from: Int }
        let cache = Roads.Shapes()
        var layers: [(along: Double, nodes: [Node])] = []
        var out: [Span] = []
        func flush() {
            guard var k = layers.last?.nodes.indices.min(by: { layers.last!.nodes[$0].cost < layers.last!.nodes[$1].cost }) else { return }
            var part: [(Double, Int)] = []
            for l in layers.reversed() { part.append((l.along, l.nodes[k].hit.line)); k = l.nodes[k].from }
            var made: [Span] = []
            for (a, d) in part.reversed() {
                if let l = made.last, l.line == d { made[made.count - 1].to = a } else { made.append(Span(from: made.last?.to ?? a, to: a, line: d)) }
            }
            // 道の終わりを、線の上の本当の交差点の位置に合わせる
            for i in made.indices {
                let e = r.at(r.end(made[i].line))
                if let m = plan.match(e, from: made[i].to - 30, to: made[i].to + 30), m.offset < 30 {
                    made[i].to = max(made[i].from, m.along)
                    if i + 1 < made.count { made[i + 1].from = made[i].to; made[i + 1].to = max(made[i + 1].to, made[i].to) }
                }
            }
            out += made
            layers = []
        }
        var s = 0.0
        while s < plan.length {
            defer { s += 12 }
            guard let g = plan.point(s), let b = plan.bearing(s) else { continue }
            let hits = r.near(g, within: 25, course: b, gap: 40, cache: cache).prefix(8)
            if hits.isEmpty {
                // 少しの間なら飛ばす。長く見つからない時は、そこで区切る
                if let l = layers.last, s - l.along > 60 { flush() }
                continue
            }
            let prev = layers.last?.nodes ?? []
            let now = hits.map { h -> Node in
                let own = h.offset * h.offset / 60 + angleGap(b, h.bearing) / 12
                var best = Node(hit: h, cost: own, from: 0), low = Double.infinity
                for (i, q) in prev.enumerated() {
                    let c = q.cost + (joined(q.hit, h, r) ? 0 : 6)
                    if c < low { low = c; best = Node(hit: h, cost: c + own, from: i) }
                }
                return best
            }
            layers.append((s, now))
        }
        flush()
        return out
    }
    private static func joined(_ a: Roads.Hit, _ b: Roads.Hit, _ r: Roads) -> Bool {
        if a.line == b.line { return b.along >= a.along - 6 }
        let e = r.end(a.line), t = r.start(b.line)
        if e == t { return a.line != b.line ^ 1 }
        // 間に短い道が1本か2本挟まる事がある
        for i in r.outRange(e) {
            let m = r.out(i)
            guard r.length(m) < 40 else { continue }
            if r.end(m) == t { return true }
            for j in r.outRange(r.end(m)) where r.length(r.out(j)) < 15 && r.end(r.out(j)) == t { return true }
        }
        return false
    }
}

extension RoutePlan {
    func index(_ s: Double) -> Int? {
        guard cum.count > 1, s >= 0, s <= length else { return nil }
        var lo = 0, hi = cum.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if cum[m] <= s { lo = m } else { hi = m } }
        return lo
    }
    func point(_ s: Double) -> GeoPoint? {
        guard let i = index(s) else { return nil }
        let t = (s - cum[i]) / max(0.01, cum[i + 1] - cum[i]), a = points[i], b = points[i + 1]
        return GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }
    func bearing(_ s: Double) -> Double? { index(s).map { points[$0].bearing(to: points[$0 + 1]) } }
}
