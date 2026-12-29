import Foundation

/// 電波が無い時の道探し。スマホの中の道のデータ（Roads）だけで計算する。渋滞は分からない
struct Router: Sendable {
    let roads: Roads
    var avoidTolls = false
    var avoidHighways = false

    struct Result { var steps: [RouteStepIn]; var time: Double; var length: Double; var name: String; var tolls: Bool }

    /// 走る速さの見積もり（km/h）。制限速度が書いてあれば、それより速くは見ない
    static func speed(_ r: Roads, _ d: Int) -> Double {
        let k = r.kind(d), link = r.flags(d) & 4 != 0, lim = r.limit(d)
        var v = [82.0, 44, 38, 36, 32, 21, 17, 10][k]
        if link { v = k == 0 ? 45 : 28 }
        // 上下が分かれていて信号の間が長い国道（国道23号のバイパスなど）は速い
        if k == 1, !link, r.flags(d) & 3 != 3 {
            if lim >= 70 { return Double(lim) }
            if r.length(d) > 500 { v = 64; if lim >= 60 { return v } }
        }
        return lim > 0 ? min(v, Double(lim)) : v
    }
    static let signalWait = 9.0

    private func seconds(_ d: Int) -> Double {
        roads.length(d) / Self.speed(roads, d) * 3.6 + (roads.signal(roads.end(d)) ? Self.signalWait : 0)
    }
    /// 曲がるのにかかる秒
    private static func turn(_ a: Double) -> Double { a < -50 ? 5 : a > 50 ? 12 : 0 }
    static func swing(_ from: Double, _ to: Double) -> Double { (to - from + 540).truncatingRemainder(dividingBy: 360) - 180 }

    func find(from a: GeoPoint, course: Double?, to b: GeoPoint) -> Result? {
        let s = ends(a, course), t = ends(b, nil)
        guard !s.isEmpty, !t.isEmpty else { return nil }
        // 遠くでは細い道を見ない。それで着かない時だけ、全部の道で探し直す
        if let x = search(a, s, b, t, wide: false) ?? search(a, s, b, t, wide: true) { return x }
        // 一番近い道が、どこにもつながっていない事がある（門の中の道など）。まわりの道まで広げる
        return search(a, around(a), b, around(b), wide: true)
    }
    private func around(_ g: GeoPoint) -> [Roads.Hit] {
        Array(roads.near(g, within: 1500).filter { usable($0.line) }.prefix(60)).map { var h = $0; h.offset *= 3; return h }
    }

    /// 出発・到着に使う道。近い道と、同じくらい近い道
    private func ends(_ g: GeoPoint, _ course: Double?) -> [Roads.Hit] {
        for r in [60.0, 250, 1000] {
            let h = roads.near(g, within: r).filter { usable($0.line) }
            guard let n = h.map(score).min() else { continue }
            let l = h.filter { score($0) < n + 12 }
            // 走っている時は、逆向きの道から始めない
            if let c = course { let f = l.filter { angleGap(c, $0.bearing) < 75 }; if !f.isEmpty { return f } }
            return l
        }
        return []
    }
    private func score(_ h: Roads.Hit) -> Double { h.offset + (roads.kind(h.line) == 7 ? 15 : roads.kind(h.line) == 0 ? 25 : 0) }
    private func usable(_ d: Int) -> Bool {
        !(avoidTolls && roads.flags(d) & 8 != 0) && !(avoidHighways && roads.kind(d) == 0)
    }

    private struct Heap {
        var a: [(c: Float, d: Int32)] = []
        mutating func push(_ c: Float, _ d: Int32) {
            a.append((c, d)); var i = a.count - 1
            while i > 0 { let p = (i - 1) / 2; if a[p].c <= c { break }; a[i] = a[p]; i = p }
            a[i] = (c, d)
        }
        mutating func pop() -> (c: Float, d: Int32)? {
            guard let top = a.first else { return nil }
            let l = a.removeLast(), n = a.count
            if n > 0 {
                var i = 0
                while true {
                    var k = 2 * i + 1
                    if k >= n { break }
                    if k + 1 < n, a[k + 1].c < a[k].c { k += 1 }
                    if a[k].c >= l.c { break }
                    a[i] = a[k]; i = k
                }
                a[i] = l
            }
            return top
        }
    }

    private func search(_ a: GeoPoint, _ s: [Roads.Hit], _ b: GeoPoint, _ t: [Roads.Hit], wide: Bool) -> Result? {
        let r = roads
        var cost = [Float](repeating: .infinity, count: r.edges * 2), from = [Int32](repeating: -1, count: r.edges * 2)
        var done = [Bool](repeating: false, count: r.edges * 2)
        var goal: [Int: Roads.Hit] = [:]
        for h in t { goal[h.line] = h }
        var best: (c: Double, line: Int, prev: Int)?
        var heap = Heap()
        func left(_ n: Int) -> Double { r.at(n).distance(to: b) / 27.8 }   // 時速100km でまっすぐ行けた時
        for h in s {
            let l = max(0.1, r.length(h.line)), c = seconds(h.line) * max(0, l - h.along) / l + h.offset * 0.3
            // 同じ道の先に行き先がある
            if let g = goal[h.line], g.along >= h.along {
                let k = seconds(h.line) * (g.along - h.along) / l
                if k < best?.c ?? .infinity { best = (k, h.line, -1) }
            }
            if Float(c) < cost[h.line] { cost[h.line] = Float(c); from[h.line] = -1; heap.push(Float(c + left(r.end(h.line))), Int32(h.line)) }
        }
        while let x = heap.pop() {
            let d = Int(x.d)
            if let q = best, Double(x.c) >= q.c { break }
            if done[d] { continue }
            done[d] = true
            let n = r.end(d), base = Double(cost[d]), heading = r.arriving(d), out = r.outRange(n)
            for i in out {
                let o = r.out(i)
                if o == d ^ 1 && out.count > 1 { continue }       // Uターンは行き止まりだけ
                if done[o] || !usable(o) || r.banned(d, o) { continue }
                let k = r.kind(o)
                if !wide, k >= 5 {
                    let near = min(r.at(n).distance(to: a), r.at(n).distance(to: b))
                    if near > (k == 5 ? 4000 : 2000) { continue }
                }
                var step = Self.turn(Self.swing(heading, r.leaving(o))) + (o == d ^ 1 ? 40 : 0)
                if k == 7, r.kind(d) != 7 { step += 25 }          // 敷地の中を抜け道にしない
                let go = seconds(o)
                if let g = goal[o] {
                    let c = base + step + go * g.along / max(0.1, r.length(o)) + g.offset * 0.3
                    if c < best?.c ?? .infinity { best = (c, o, d) }
                }
                let c = Float(base + step + go)
                if c < cost[o] { cost[o] = c; from[o] = Int32(d); heap.push(c + Float(left(r.end(o))), Int32(o)) }
            }
        }
        guard let q = best else { return nil }
        var path = [q.line], p = q.prev
        while p >= 0 { path.append(p); p = Int(from[p]) }
        path.reverse()
        guard let h = s.first(where: { $0.line == path[0] }), let g = goal[q.line] else { return nil }
        return build(path, h, g, q.c)
    }

    // MARK: 案内の文

    private func build(_ path: [Int], _ s: Roads.Hit, _ g: Roads.Hit, _ time: Double) -> Result {
        var steps: [RouteStepIn] = [], pts: [GeoPoint] = [], total = 0.0
        var byName: [String: Double] = [:], tolls = false
        for (i, d) in path.enumerated() {
            var c = roads.shape(d)
            var a = 0.0, b = roads.length(d)
            if i == path.count - 1 { c = Self.cut(c, to: g.along); c.append(g.point); b = g.along }
            if i == 0 { c = [s.point] + Self.drop(c, s.along); a = s.along }
            pts += c
            let l = max(0, b - a)
            total += l
            if roads.flags(d) & 8 != 0 { tolls = true }
            let n = roads.name(d).isEmpty ? roads.ref(d) : roads.name(d)
            if !n.isEmpty { byName[n, default: 0] += l * (roads.kind(d) < 2 ? 2 : 1) }
            if i + 1 < path.count, let t = say(path, i) {
                // 大きい交差点は点がいくつかに分かれている。すぐ隣の「斜め」は、曲がる方にまとめる
                let near = zip(pts, pts.dropFirst()).reduce(0) { $0 + $1.0.distance(to: $1.1) } < 30, slight = t.contains("斜め")
                let end = [c.last ?? roads.at(roads.end(d))]
                if near, slight, !steps.isEmpty { continue }
                if near, let p = steps.last, p.text.contains("斜め") {
                    steps[steps.count - 1] = RouteStepIn(points: p.points + pts, text: t)
                } else {
                    steps.append(RouteStepIn(points: pts, text: t))
                }
                pts = end
            }
        }
        steps.append(RouteStepIn(points: pts, text: "目的地付近です"))
        return Result(steps: steps, time: time, length: total, name: byName.max { $0.value < $1.value }?.key ?? "", tolls: tolls)
    }
    private static func cut(_ p: [GeoPoint], to m: Double) -> [GeoPoint] {
        var out = [p[0]], run = 0.0
        for i in 1..<p.count { run += p[i - 1].distance(to: p[i]); if run >= m { break }; out.append(p[i]) }
        return out
    }
    private static func drop(_ p: [GeoPoint], _ m: Double) -> [GeoPoint] {
        var run = 0.0
        for i in 1..<p.count { run += p[i - 1].distance(to: p[i]); if run > m { return Array(p[i...]) } }
        return [p[p.count - 1]]
    }

    /// 曲がり角の文。まっすぐ行くだけの所は無し
    private func say(_ path: [Int], _ i: Int) -> String? {
        let r = roads, a = path[i], b = path[i + 1], n = r.end(a)
        if b == a ^ 1 { return "Uターン" }
        // 分かれ道かどうか。敷地に入る道は数えない
        let others = r.outRange(n).map { r.out($0) }.filter { $0 != b && $0 != a ^ 1 && (r.kind($0) < 7 || r.kind(b) == 7) }
        guard !others.isEmpty else { return nil }
        let h = r.arriving(a, over: 25), w = Self.swing(h, r.leaving(b, over: 25))
        let to = way(b, path, i + 1)
        if r.kind(a) == 0 || r.kind(b) == 0 {
            // 高速の分かれ道・入口・出口
            guard let o = others.min(by: { abs(Self.swing(h, r.leaving($0, over: 25))) < abs(Self.swing(h, r.leaving($1, over: 25))) }) else { return nil }
            let side = w - Self.swing(h, r.leaving(o, over: 25))
            let ramp = r.flags(b) & 4 != 0
            // 本線をそのまま走る時は言わない
            if !ramp, r.flags(a) & 4 == 0 { return nil }
            if abs(w) > 50 { return "\(w < 0 ? "左" : "右")方向 \(to)" }
            return "\(side < 0 ? "左" : "右")車線を走行して\(to.isEmpty ? (r.kind(b) == 0 ? "高速の分岐へ" : "進む") : to)"
        }
        let at = cross(n, path, i), x = at.isEmpty ? "" : "\(at)で"
        let m = abs(w), d = w < 0 ? "左" : "右"
        if m > 160 { return "\(x)Uターン" }
        if m >= 55 { return "\(x)\(d)方向 \(to)" }
        // 少しだけ曲がる時は、もっとまっすぐな道がほかにある時と、大きい道から外れる時だけ
        let rival = others.map { abs(Self.swing(h, r.leaving($0, over: 25))) }.min() ?? 180
        let same = r.nameId(a) == r.nameId(b) && r.nameId(a) != 0
        if m >= 25, !same || rival < m { return "\(x)斜め\(d)方向 \(to)" }
        if rival < m - 5, !same, rival < 40 { return "\(x)斜め\(d)方向 \(to)" }
        return nil
    }
    private func way(_ d: Int, _ path: [Int], _ i: Int) -> String {
        // 入った所に名前が無くても、すぐ先の道の名前を使う
        var run = 0.0
        for k in i..<path.count {
            let n = roads.name(path[k]), f = roads.ref(path[k])
            if !n.isEmpty { return n + "へ" }
            if !f.isEmpty { return (roads.kind(path[k]) == 1 ? "国道\(f)号" : f) + "へ" }
            run += roads.length(path[k])
            if run > (roads.kind(d) == 0 || roads.flags(d) & 4 != 0 ? 1500 : 60) { break }
        }
        return ""
    }
    /// 交差点の名前。大きい交差点は点が分かれているので、すぐ前後も見る
    private func cross(_ n: Int, _ path: [Int], _ i: Int) -> String {
        let r = roads
        if !r.crossing(n).isEmpty { return r.crossing(n) }
        if r.length(path[i]) < 40, !r.crossing(r.start(path[i])).isEmpty { return r.crossing(r.start(path[i])) }
        for k in r.outRange(n) where r.length(r.out(k)) < 40 { let c = r.crossing(r.end(r.out(k))); if !c.isEmpty { return c } }
        return ""
    }
}

extension Roads {
    /// 道の終わりの向き・始まりの向き（over m ぶん離れた所を見る。0 ならすぐ隣の点）
    func arriving(_ d: Int, over: Double = 0) -> Double {
        let s = shape(d ^ 1)
        return Self.toward(s, over, back: true)
    }
    func leaving(_ d: Int, over: Double = 0) -> Double { Self.toward(shape(d), over, back: false) }
    private static func toward(_ s: [GeoPoint], _ over: Double, back: Bool) -> Double {
        var run = 0.0, k = 1
        while k < s.count - 1 { run += s[k - 1].distance(to: s[k]); if run >= over, run > 0 { break }; k += 1 }
        return back ? s[k].bearing(to: s[0]) : s[0].bearing(to: s[k])
    }
}
