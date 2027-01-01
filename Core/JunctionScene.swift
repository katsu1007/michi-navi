import Foundation

/// 360 × 210 の仮想画面。端末と走行テストで同じ投影結果を使う。
struct JunctionScene {
    struct Face: Codable {
        let color: String
        let points: [CGPoint]
    }
    struct Sign: Codable {
        let x: Double
        let text: String
    }
    var faces: [Face] = []
    var signs: [Sign] = []
    private(set) var approachHint: String?

    /// 案内の距離・発声キーは変えず、描画用に進入路と退出路の境を探す。
    static func corner(plan: RoutePlan, turn: Maneuver) -> Double {
        let at = turn.along
        let right = turn.kind == .right || turn.kind == .slightRight
        // 隣の案内との中間を越えない。短い点列の揺れは前後8mでならす。
        let previous = plan.maneuvers.last { $0.along < at }
        let following = plan.maneuvers.first { $0.along > at }
        let low = max(at - 24, previous.map { ($0.along + at) / 2 } ?? 0)
        let high = min(at + 24, following.map { ($0.along + at) / 2 } ?? plan.length)
        guard let start = plan.index(low) else { return at }
        var best = at, largest = 0.0
        for i in start..<plan.cum.count {
            let s = plan.cum[i]
            if s > high { break }
            guard s >= low, s >= 1, plan.length - s > 1,
                  let a = plan.point(max(0, s - 8)), let b = plan.point(min(plan.length, s + 8)) else { continue }
            let node = plan.points[i]
            let delta = (node.bearing(to: b) - a.bearing(to: node) + 540).truncatingRemainder(dividingBy: 360) - 180
            let change = right ? delta : -delta
            if change > largest || (change == largest && abs(s - at) < abs(best - at)) {
                best = s
                largest = change
            }
        }
        return best
    }

    /// 同じ側に曲がれる手前の枝があっても、通過後は案内を残さない。
    static func bypassHint(plan: RoutePlan, update: GuidanceTracker.Update,
                           branches: [[GeoPoint]]) -> String? {
        guard update.showJunction, update.snapped != nil else { return nil }
        let right = update.next.kind == .right || update.next.kind == .slightRight
        let corner = Self.corner(plan: plan, turn: update.next)
        for road in branches {
            guard let node = road.first, let tip = road.first(where: { node.distance(to: $0) > 3 }),
                  let match = plan.match(node, from: update.along, to: corner),
                  match.offset < 4, match.along > update.along + 4,
                  (12...75).contains(corner - match.along),
                  let incoming = plan.bearing(max(0, match.along - 5)),
                  let outgoing = plan.bearing(match.along + 5),
                  angleGap(incoming, outgoing) < 20 else { continue }
            let angle = (node.bearing(to: tip) - incoming + 540).truncatingRemainder(dividingBy: 360) - 180
            if (40...135).contains(abs(angle)), (angle > 0) == right {
                return "手前は直進"
            }
        }
        return nil
    }

    /// 進入路に接続する枝だけを拾う。交差するだけの高架を分岐にしない。
    static func branches(plan: RoutePlan, corner: Double, roads: Roads) -> [[GeoPoint]] {
        guard let center = plan.point(corner) else { return [] }
        let start = max(0, corner - 170)
        var visited = Set<Int>()
        var result: [[GeoPoint]] = []
        for hit in roads.near(center, within: 175) {
            let node = roads.start(hit.line)
            guard visited.insert(node).inserted else { continue }
            let at = roads.at(node)
            guard let match = plan.match(at, from: start, to: corner),
                  match.offset < 4, match.along <= corner + 1,
                  let bearing = plan.bearing(max(0, match.along - 4)) else { continue }
            for index in roads.outRange(node) {
                let line = roads.out(index)
                let shape = roads.shape(line)
                guard let p = shape.first(where: { at.distance(to: $0) > 3 }) else { continue }
                let direction = at.bearing(to: p)
                if angleGap(direction, bearing) > 150 { continue }
                if match.along < corner - 5 && angleGap(direction, bearing) < 28 { continue }
                result.append(shape)
            }
        }
        return result
    }

    init?(plan: RoutePlan, update: GuidanceTracker.Update, branches: [[GeoPoint]],
          lanes: RoadGuide.Lanes?, signs: [Sign] = []) {
        guard update.showJunction else { return nil }
        let corner = Self.corner(plan: plan, turn: update.next)
        let distance = max(0, corner - update.along)
        let back = max(0, corner - max(10, distance))
        let end = min(plan.length, corner + 26, update.after?.along ?? plan.length)
        guard let origin = plan.point(back), let center = plan.point(corner),
              let exit = plan.point(end), end > corner + 1 else { return nil }
        self.signs = signs
        approachHint = Self.bypassHint(plan: plan, update: update, branches: branches)
        let incoming = plan.point(max(0, corner - 8)) ?? origin
        let heading = incoming.bearing(to: center) * .pi / 180
        let depth = max(10, distance)
        // 遠い角でも手前の分岐を読めるよう、奥行きだけを圧縮する。
        let compression = min(1, 30 / depth)
        func local(_ p: GeoPoint) -> CGPoint {
            let v = center.offset(to: p)
            return CGPoint(x: v.x * cos(heading) - v.y * sin(heading),
                           y: depth + v.x * sin(heading) + v.y * cos(heading))
        }
        // 多車線でも一番外の車線と矢印が画面に収まる縮尺にする。
        let lateralScale = min(35, 320 / (3.2 * Double(max(1, lanes?.lanes.count ?? 0))))
        func project(_ p: CGPoint) -> CGPoint {
            let progress = min(1, max(0, p.y / depth))
            let z = max(-2, p.y * compression * (0.25 + 0.75 * progress))
            let scale = 12 / (12 + z)
            return CGPoint(x: 180 + lateralScale * p.x * scale, y: 53 + 155 * scale)
        }
        func face(_ color: String, _ points: [CGPoint]) {
            faces.append(Face(color: color, points: points))
        }
        func band(_ path: [CGPoint], _ width: Double, _ color: String, offset: Double = 0) {
            var previous: (left: CGPoint, right: CGPoint)?
            for (a,b) in zip(path, path.dropFirst()) {
                let dx = b.x - a.x, dy = b.y - a.y
                let length = hypot(dx, dy)
                guard length > 0.001, min(a.y,b.y) < depth + 95, max(a.y,b.y) >= 0 else { continue }
                func edge(_ p: CGPoint, _ side: Double) -> CGPoint {
                    let delta = (offset + side * width / 2) / length
                    return project(CGPoint(x: p.x + dy * delta, y: p.y - dx * delta))
                }
                let start = project(a), finish = project(b)
                let x = finish.x - start.x, y = finish.y - start.y
                let span = hypot(x,y)
                let minimum = width * (width > 5 ? 2.2 : 3.4)
                if offset == 0 && span > 0.01 {
                    func join(_ p: CGPoint, _ side: Double) -> CGPoint {
                        let projected = edge(p, side)
                        let middle = project(p)
                        let across = abs((projected.x - middle.x) * y - (projected.y - middle.y) * x) / span
                        if across >= minimum / 2 { return projected }
                        return CGPoint(x: middle.x - side * y / span * minimum / 2,
                                       y: middle.y + side * x / span * minimum / 2)
                    }
                    let left = join(a,-1), right = join(a,1)
                    let endLeft = join(b,-1), endRight = join(b,1)
                    if let previous {
                        face(color, [previous.left, left, start])
                        face(color, [previous.right, right, start])
                    }
                    previous = (endLeft, endRight)
                    face(color, [left, right, endRight, endLeft])
                    if width == 3.05 {
                        let r = min(5, hypot(left.x - right.x, left.y - right.y) / 2)
                        face(color, (0..<10).map { i in
                            let angle = Double(i) * .pi / 5
                            return CGPoint(x: start.x + r * cos(angle), y: start.y + r * sin(angle))
                        })
                    }
                } else {
                    face(color, [edge(a,-1), edge(a,1), edge(b,1), edge(b,-1)])
                }
            }
        }
        func strip(_ top: Double, _ bottom: Double, _ color: String) {
            face(color, [CGPoint(x: 0,y: top), CGPoint(x: 360,y: top),
                         CGPoint(x: 360,y: bottom), CGPoint(x: 0,y: bottom)])
        }
        for i in 0..<32 {
            let value = 0x0A1930 + i * 0x020202
            strip(Double(i*2), Double(i*2+2), String(format: "%06X", value))
        }
        // 背景の遠景。道路・車線情報とは独立したシルエット。
        for i in 0..<36 {
            let x = Double(i * 10)
            let top = Double(43 + (i * i * 7 + i * 13) % 21)
            face("1B303E", [CGPoint(x:x,y:64), CGPoint(x:x,y:top),
                            CGPoint(x:x+11,y:top), CGPoint(x:x+11,y:64)])
        }
        strip(64, 210, "233C38")
        strip(64, 77, "314C48")
        // カーブの手前は道なりの距離で奥行きを取り、横の振れだけを画面内に縮める。
        let samples = Array(stride(from: back, to: corner, by: 2.0)) + [corner]
        let spread = samples.compactMap(plan.point).map { abs(local($0).x) }.max() ?? 0
        let factor = min(1, 3 / max(3, spread))
        func entry(_ s: Double) -> CGPoint {
            let x = plan.point(s).map { local($0).x } ?? 0
            return CGPoint(x: x * factor, y: depth + s - corner)
        }
        let approach = samples.map(entry)
        let departure = stride(from: corner, to: end, by: 2.0).compactMap(plan.point).map(local) + [local(exit)]
        let sideRoads = branches.compactMap { road -> [CGPoint]? in
            guard let first = road.first, let hit = plan.match(first, from: back, to: corner),
                  hit.offset < 4, hit.along >= back, hit.along <= corner + 1 else { return nil }
            let anchor = entry(hit.along), start = local(first)
            return road.map {
                let p = local($0)
                return CGPoint(x: anchor.x + p.x - start.x, y: anchor.y + p.y - start.y)
            }
        }
        let count = lanes?.lanes.count ?? 0
        let width = count > 0 ? Double(count) * 3.2 : 8.2
        let roads = [approach, departure] + sideRoads
        for (i,path) in roads.enumerated() {
            band(path, (i == 0 ? width : 7.6) + 0.48, "95A5A6")
        }
        for (i,path) in roads.enumerated() {
            band(path, i == 0 ? width : 7.6, "434B55")
        }
        let good = lanes?.good.indices.filter { lanes?.good[$0] == true } ?? []
        let chosen = good.min { abs(2 * $0 + 1 - count) < abs(2 * $1 + 1 - count) }
        let shift = chosen.map { (Double($0) + 0.5) * 3.2 - width / 2 } ?? 0
        for i in good {
            band(approach, 3.05, "008C60", offset: (Double(i) + 0.5) * 3.2 - width / 2)
        }
        if count > 1 {
            for i in 1..<count {
                for j in stride(from: 0, to: approach.count - 1, by: 3) {
                    band([approach[j], approach[j+1]], 0.12, "F5F7F6", offset: Double(i) * 3.2 - width / 2)
                }
            }
        }
        // 交差点内を丸め、手前の枝には曲がらず出口の実際の向きに沿わせる。
        let radius = min(5, (end - corner) * 0.4)
        let before = approach.filter { $0.y < depth - radius }.map { CGPoint(x: $0.x + shift, y: $0.y) }
        let a = CGPoint(x: shift, y: depth - radius)
        let b = local(plan.point(corner + radius)!)
        let bend = (0...12).map { i -> CGPoint in
            let t = Double(i) / 12, u = 1 - t
            return CGPoint(x: (1 - t*t) * shift + t*t*b.x, y: u*u*a.y + 2*u*t*depth + t*t*b.y)
        }
        let tail = departure.filter { hypot($0.x, $0.y - depth) > radius }
        let path = before + bend + tail
        band(path, 3.05, "009D68")

        // 出口の先で道が戻る場合も、矢印は最初の分岐を示す。路面と緑の経路はそのまま残す。
        let right = update.next.kind == .right || update.next.kind == .slightRight
        let side: CGFloat = right ? 1 : -1
        var arrow = Array(path.prefix { abs(project($0).x - 180) < 158 })
        guard arrow.count >= 2 else { return nil }
        let start = min(before.count + bend.count - 1, arrow.count - 1)
        var peak = start
        for i in start..<arrow.count {
            let gain = side * (project(arrow[i]).x - project(arrow[peak]).x)
            if gain < -1 { break }
            if gain >= 0 { peak = i }
        }
        arrow.removeSubrange((peak+1)...)
        // 経路線が分岐後もしばらく直線なら、道路を作り変えず白い先端だけで案内側を示す。
        // ほぼ直進の出口は緑の帯の中で白線の終端を寄せ、縮小しても左右を判別できるようにする。
        let endPoint = project(arrow[peak])
        if side * (endPoint.x - 180) < 12 {
            for i in arrow.indices {
                let p = project(arrow[i])
                let t = max(0, 1 - hypot(p.x - endPoint.x, p.y - endPoint.y) / 18)
                arrow[i].x += side * 1.1 * t * t
            }
        }
        let tip = project(arrow[peak])
        let prev = arrow.dropLast().reversed().lazy.map(project).first {
            hypot(tip.x - $0.x, tip.y - $0.y) >= 12
        } ?? project(arrow[0])
        let dx = max(0.8 * abs(tip.y - prev.y), side * (tip.x - prev.x), 0.01)
        let angle = atan2(tip.y - prev.y, side * dx)
        band(arrow, 0.72, "FFFFFF")
        func wing(_ side: Double) -> CGPoint {
            CGPoint(x: tip.x - 19 * cos(angle + side), y: tip.y - 19 * sin(angle + side))
        }
        face("FFFFFF", [tip, wing(-0.55), wing(0.55)])
        let marker = project(update.along < corner ? entry(update.along) : local(update.snapped ?? center))
        let x = min(345, max(15, marker.x)), y = min(194, marker.y)
        face("61C3FF", [CGPoint(x:x,y:y-11), CGPoint(x:x+10,y:y+9), CGPoint(x:x,y:y+5), CGPoint(x:x-10,y:y+9)])
    }
}
