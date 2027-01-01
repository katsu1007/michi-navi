import Foundation

// 案内の計算だけ（画面にも Apple の地図にも触らない）。Tests/main.swift で確かめる。

struct GeoPoint: Equatable {
    var lat: Double
    var lon: Double

    /// 自分を原点にした、東・北の m
    func offset(to p: GeoPoint) -> (x: Double, y: Double) {
        let r = 6_371_000.0 * Double.pi / 180
        return ((p.lon - lon) * r * cos(lat * .pi / 180), (p.lat - lat) * r)
    }
    func distance(to p: GeoPoint) -> Double {
        let o = offset(to: p)
        return (o.x * o.x + o.y * o.y).squareRoot()
    }
    /// 北を0とした時計回りの角度
    func bearing(to p: GeoPoint) -> Double {
        let o = offset(to: p)
        let a = atan2(o.x, o.y) * 180 / .pi
        return a < 0 ? a + 360 : a
    }
}

func angleGap(_ a: Double, _ b: Double) -> Double {
    let d = abs(a - b).truncatingRemainder(dividingBy: 360)
    return d > 180 ? 360 - d : d
}

enum TurnKind: String {
    case left, right, slightLeft, slightRight, keepLeft, keepRight, uturn, straight, arrive

    static func from(_ t: String) -> TurnKind {
        if t.contains("目的地") || t.contains("駐車を準備") { return .arrive }
        if t.contains("Uターン") || t.contains("Ｕターン") { return .uturn }
        // 名前に「左」「右」が入る交差点があるので、案内の言い方そのものを探す
        let table: [(String, TurnKind)] = [
            ("斜め左", .slightLeft), ("斜め右", .slightRight),
            ("左車線", .keepLeft), ("右車線", .keepRight),
            ("左方向", .left), ("右方向", .right), ("左折", .left), ("右折", .right),
        ]
        for (w, k) in table where t.contains(w) { return k }
        return .straight
    }
}

struct Maneuver {
    var along: Double      // 出発からの m
    var text: String
    var kind: TurnKind
}

struct RouteStepIn {
    var points: [GeoPoint]
    var text: String
}

/// Apple のルートは「案内の文は、その区間の終わりで曲がる」形で来る（tools/probe.swift で確かめた）
struct RoutePlan {
    private(set) var points: [GeoPoint] = []
    private(set) var cum: [Double] = []
    private(set) var maneuvers: [Maneuver] = []
    var length: Double { cum.last ?? 0 }

    init(steps: [RouteStepIn]) {
        for s in steps {
            for p in s.points {
                if let l = points.last {
                    let d = l.distance(to: p)
                    if d < 0.05 { continue }
                    cum.append(length + d)
                } else {
                    cum.append(0)
                }
                points.append(p)
            }
            let t = s.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || points.isEmpty { continue }
            let k = TurnKind.from(t)
            if k == .arrive { break }
            maneuvers.append(Maneuver(along: length, text: t, kind: k))
        }
        // 終わりで曲がる案内は意味が無いので、着く案内に替える
        while let l = maneuvers.last, l.along > length - 1 { maneuvers.removeLast() }
        maneuvers.append(Maneuver(along: length, text: "目的地付近です", kind: .arrive))
    }

    struct Match { var along: Double; var offset: Double; var point: GeoPoint; var bearing: Double }

    /// 線の上で一番近い所。cost を渡すと、近さのほかに「続き具合」も入れて選ぶ
    func match(_ p: GeoPoint, from lo: Double = 0, to hi: Double = .infinity, cost: ((Match) -> Double)? = nil) -> Match? {
        var best: Match?, low = Double.infinity
        guard points.count > 1 else { return nil }
        for i in 0..<(points.count - 1) {
            if cum[i + 1] < lo || cum[i] > hi { continue }
            let a = points[i], b = points[i + 1]
            let v = a.offset(to: b), w = a.offset(to: p)
            let l2 = v.x * v.x + v.y * v.y
            let t = l2 > 0 ? min(1, max(0, (v.x * w.x + v.y * w.y) / l2)) : 0
            let dx = w.x - v.x * t, dy = w.y - v.y * t
            let off = (dx * dx + dy * dy).squareRoot()
            if cost == nil, off >= low { continue }
            let m = Match(along: cum[i] + (cum[i + 1] - cum[i]) * t, offset: off,
                          point: GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t),
                          bearing: a.bearing(to: b))
            let c = cost?(m) ?? off
            if c < low { low = c; best = m }
        }
        return best
    }

    /// 今いる所から先の線（通った所を消すため）
    func ahead(of along: Double) -> [GeoPoint] {
        guard let i = cum.firstIndex(where: { $0 > along }), i > 0 else { return points.suffix(1).map { $0 } }
        let t = (along - cum[i - 1]) / (cum[i] - cum[i - 1])
        let a = points[i - 1], b = points[i]
        let s = GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
        return [s] + points[i...]
    }
}

enum NavText {
    static func shown(_ m: Double) -> String {
        if m >= 10_000 { return "\(Int((m / 1000).rounded())) km" }
        if m >= 1000 { return String(format: "%.1f km", m / 1000) }
        let step = m >= 100 ? 50.0 : 10.0
        return "\(Int((m / step).rounded() * step)) m"
    }
    static func spoken(_ m: Double) -> String {
        if m >= 950 {
            let k = (m / 1000 * 2).rounded() / 2
            return k == k.rounded() ? "\(Int(k))キロ" : "\(k)キロ"
        }
        return "\(Int(max(1, (m / 100).rounded())) * 100)メートル"
    }
    static func phrase(_ m: Maneuver) -> String {
        // 「県道62号（名古屋方面）へ」→「県道62号、名古屋方面へ」。文の切れ目が自然になる
        var s = m.text
        for c in [" ", "　", "（", "("] { s = s.replacingOccurrences(of: c, with: "、") }
        for c in ["）", ")"] { s = s.replacingOccurrences(of: c, with: "") }
        while s.contains("、、") { s = s.replacingOccurrences(of: "、、", with: "、") }
        return s.trimmingCharacters(in: CharacterSet(charactersIn: "、"))
    }
}

/// 走りながら、次の案内・声・道を外れた・着いた を決める
final class GuidanceTracker {
    /// 曲がる前に寄っておく側（道のデータが読めてから入る）
    var sides: [RoadGuide.Side] = []
    struct Update {
        var along: Double
        var offset: Double
        var snapped: GeoPoint?
        var bearing: Double
        var next: Maneuver
        var after: Maneuver?
        var toNext: Double
        var remaining: Double
        var speech: String?
        /// speech と同じ中身を、録音の声で言うための印
        var cue: [Cue] = []
        /// 次の案内を言い始めるまでの m（ひとりごとを言ってよいかを決める）
        var quiet = 0.0
        /// 交差点を過ぎた時と直前の案内が来た時に古い順番待ちを破棄する。
        func invalidatesVoice(at corner: Double?) -> Bool {
            guard let corner else { return false }
            return snapped == nil || corner != next.along || (showJunction && speech != nil)
        }
        var showJunction = false
        var turnDistance: String {
            if showJunction && toNext < 5 { return "ここ" }
            return NavText.shown(toNext)
        }

        var followingDistance: String? {
            guard let after, after.kind != .arrive else { return nil }
            let gap = after.along - next.along
            guard gap > 0, gap < 400 else { return nil }
            return gap < 10 ? "すぐ" : NavText.shown(gap) + "先"
        }
        var offRoute = false
        var arrived = false
    }

    let plan: RoutePlan
    private var along = 0.0
    private var joined = false
    private var offCount = 0
    private var wrongCount = 0
    private var stopped = 0
    private var done = false
    private var stages: [Int: Double] = [:]   // 曲がり角ごとに、もう言った一番近い距離

    init(plan: RoutePlan) { self.plan = plan }

    func update(_ p: GeoPoint, course: Double?, speed: Double, accuracy: Double) -> Update? {
        guard !done, plan.points.count > 1 else { return nil }
        let limit = max(35, min(accuracy, 60) * 1.5)
        // 道が重なる所（高速の入口の輪など）で先の道と取り違えないように、さっきの続きと、進む向きも見る
        let guess = along + speed
        var m = plan.match(p, from: along - 50, to: along + max(300, speed * 15)) { h in
            h.offset + (h.offset > limit ? 1000 : 0) + max(0, abs(h.along - guess) - 15) * 0.08 + (course.map { max(0, angleGap($0, h.bearing) - 30) * 0.3 } ?? 0)
        }
        if m == nil || m!.offset > limit, let g = plan.match(p), g.offset < 25 || m == nil { m = g }
        guard let hit = m else { return nil }

        let on = hit.offset <= limit
        if on {
            joined = true
            offCount = 0
            along = hit.along
        } else if joined || hit.offset > 150 {
            offCount += 1
        }
        if on, speed > 4, let c = course, angleGap(c, hit.bearing) > 120 { wrongCount += 1 } else { wrongCount = 0 }

        // 旋回中は、出口側に進んだことを確認するまで同じ角を表示・発声する。
        let idx = plan.maneuvers.indices.first { i in
            let turn = plan.maneuvers[i]
            switch turn.kind {
            case .left, .right, .slightLeft, .slightRight:
                let gap = i + 1 < plan.maneuvers.count ? plan.maneuvers[i + 1].along - turn.along : 0
                return along < turn.along + min(4, gap / 2)
            default: return turn.along > along + 2
            }
        } ?? plan.maneuvers.count - 1
        let next = plan.maneuvers[idx]
        let after = idx + 1 < plan.maneuvers.count ? plan.maneuvers[idx + 1] : nil
        let d = max(0, next.along - along)
        let left = max(0, plan.length - along)
        var u = Update(along: along, offset: hit.offset, snapped: on ? hit.point : nil, bearing: hit.bearing,
                       next: next, after: after, toNext: d, remaining: left)
        // 手前の赤信号で終わらせない。曲がり角が残っていなくて、しばらく止まっている時だけ
        stopped = speed < 1 ? stopped + 1 : 0
        if on, left < 30 || (left < 80 && next.kind == .arrive && stopped >= 20) {
            done = true
            u.arrived = true
            u.speech = "目的地付近です。お疲れさまでした。"
            u.cue = [.arrived]
            return u
        }
        if offCount >= 3 || wrongCount >= 4 {
            offCount = 0
            wrongCount = 0
            u.offRoute = true
            return u
        }
        if on, let (s, c) = speech(idx, d, speed) { u.speech = s; u.cue = c } else if on { u.quiet = max(0, quiet(idx, d, speed)) }
        switch u.next.kind {
        case .left, .right, .slightLeft, .slightRight:
            u.showJunction = on && stages[idx] == 0
        default: break
        }
        return u
    }

    /// 次に言い始める所まで、あと何 m か。決まりは speech と同じ
    private func quiet(_ i: Int, _ d: Double, _ speed: Double) -> Double {
        let spent = stages[i] ?? .infinity
        if plan.maneuvers[i].kind == .arrive { return d - (spent > 300 && d > 300 ? 300 : 60) }
        let soon = max(60, speed * 7)
        if spent <= 0 { return 0 }   // もう曲がる直前
        let marks: [Double] = speed > 19.4 ? [2000, 1000, 500] : [700, 300]
        return d - (marks.first { $0 < spent && $0 < d && $0 > soon } ?? soon)
    }

    private func speech(_ i: Int, _ d: Double, _ speed: Double) -> (String, [Cue])? {
        let m = plan.maneuvers[i]
        let soon = max(60, speed * 7)
        let spent = stages[i] ?? .infinity
        if m.kind == .arrive {
            guard d <= 300, spent > 300 else { return nil }
            stages[i] = 300
            return d > 150 ? ("\(NavText.spoken(d))先、\(m.text)。", [.near]) : nil
        }
        if d <= soon {
            guard spent > 0 else { return nil }
            stages[i] = 0
            var s = "まもなく、\(NavText.phrase(m))。", c: [Cue] = [.soon(m.kind)]
            if i + 1 < plan.maneuvers.count {
                let n = plan.maneuvers[i + 1]
                if n.kind != .arrive, n.along - m.along < 200 { s += "その先、\(NavText.phrase(n))。"; c.append(.then(n.kind)) }
            }
            return (s, c)
        }
        let marks: [Double] = speed > 19.4 ? [2000, 1000, 500] : [700, 300]
        guard let mark = marks.last(where: { d <= $0 }), mark < spent else { return nil }
        stages[i] = mark
        // 曲がってすぐ次の角が近い時は、中途半端な所で言わず次の段まで待つ
        guard d > mark * 0.6 else { return nil }
        var s = "\(NavText.spoken(d))先、\(NavText.phrase(m))。", c: [Cue] = [.ahead(d, m.kind)]
        // 「右車線を走行して」の案内には、もう入っている
        if mark == 300 || mark == 1000, m.kind != .keepLeft, m.kind != .keepRight, let side = sides.first(where: { $0.at == m.along }) { s += "\(side.left ? "左" : "右")側の車線を走ってください。"; c.append(.lane(left: side.left)) }
        return (s, c)
    }
}
