import Foundation

/// オービス（固定式）。初めから入っている物と、自分で足した物
struct SpeedCamera: Codable, Equatable {
    var lat: Double
    var lon: Double
    var limit = 0
    /// 取り締まる車の進む向き（分からない時は nil）
    var heading: Double?
    /// 付いている道の向き（heading が分からない時だけ使う。逆向きも同じとみなす）
    var axis: Double?
    /// 高速道路（自動車専用の道）に付いているか。高架の下の道で鳴らさないため
    var high: Bool?
    var own = false
    /// 昔の情報だけで、今あるか分からない物。地図に灰色で出すだけで、声や画面では知らせない
    var maybe: Bool?

    var at: GeoPoint { GeoPoint(lat: lat, lon: lon) }

    /// この道を、この向きに走っている時に知らせるか。分からない事は止めない
    func fits(course: Double?, high h: Bool?) -> Bool {
        if let high, let h, high != h { return false }
        guard let c = course else { return true }
        if let a = heading { return angleGap(a, c) < 60 }
        if let a = axis { let g = angleGap(a, c); return min(g, 180 - g) < 50 }
        return true
    }

    /// 道のデータから、付いている道の種類と向きを足す
    func placed(on r: Roads) -> SpeedCamera {
        var c = self
        guard high == nil || (heading == nil && axis == nil), let h = r.near(at, within: 25).first(where: { high == nil || (r.kind($0.line) == 0) == high }) else { return c }
        if c.high == nil { c.high = r.kind(h.line) == 0 }
        if c.heading == nil, c.axis == nil { c.axis = h.bearing }
        return c
    }
}

extension SpeedCamera {
    /// 手元で足した一覧（orbis.json。[緯度, 経度, 進む向き(-1＝不明), 高速なら1・下の道なら0, 制限, 昔の情報だけなら1（無くてもよい）]）
    static func read(_ d: Data) -> [SpeedCamera] {
        guard let a = try? JSONDecoder().decode([[Double]].self, from: d) else { return [] }
        return a.filter { $0.count == 5 || $0.count == 6 }.map { SpeedCamera(lat: $0[0], lon: $0[1], limit: Int($0[4]), heading: $0[2] < 0 ? nil : $0[2], high: $0[3] == 1, maybe: $0.count == 6 && $0[5] == 1 ? true : nil) }
    }
}

/// 足した物と消した物の控え
struct CameraBook: Codable, Equatable {
    private(set) var own: [SpeedCamera] = []
    private(set) var gone: [SpeedCamera] = []

    /// 地図のデータに無くて、あると確かめた所
    static let known = [
        // 名古屋第二環状自動車道 小野町1丁目の交差点の上。東へ走る車（2027-01-01）
        SpeedCamera(lat: 35.224765, lon: 136.96379, limit: 60, heading: 88, high: true),
    ]

    private static func same(_ a: SpeedCamera, _ b: SpeedCamera) -> Bool {
        guard a.at.distance(to: b.at) < 40, a.high == nil || b.high == nil || a.high == b.high else { return false }
        if let x = a.heading, let y = b.heading { return angleGap(x, y) < 60 }
        return true
    }

    /// 今使う物ぜんぶ
    func all(_ data: [SpeedCamera]) -> [SpeedCamera] {
        (data + Self.known).filter { c in !gone.contains { $0.at.distance(to: c.at) < 1 } } + own
    }
    /// 手元の一覧と重なる物は、手元の方を使う
    static func merged(_ data: [SpeedCamera], _ more: [SpeedCamera]) -> [SpeedCamera] {
        data.filter { c in !more.contains { same($0, c) } } + more
    }
    /// 今もあると分かった物を、声でも知らせるようにする
    mutating func trust(_ c: SpeedCamera, _ data: [SpeedCamera]) {
        remove(c)
        var c = c; c.maybe = nil
        _ = add(c, data)
    }
    /// 足す。同じ所にもうあれば false
    mutating func add(_ c: SpeedCamera, _ data: [SpeedCamera]) -> Bool {
        guard !all(data).contains(where: { Self.same($0, c) }) else { return false }
        var c = c; c.own = true
        own.append(c)
        return true
    }
    mutating func remove(_ c: SpeedCamera) {
        if c.own { own.removeAll { $0.at == c.at && $0.heading == c.heading } } else { gone.append(c) }
    }
    mutating func bringBack() { gone = [] }
}

/// 料金所
struct TollGate: Equatable {
    var at: GeoPoint
    var name: String
    static func read(_ d: Data) -> [TollGate] {
        guard let a = try? JSONSerialization.jsonObject(with: d) as? [[Any]] else { return [] }
        return a.compactMap { x in
            guard x.count == 3, let la = x[0] as? Double, let lo = x[1] as? Double, let n = x[2] as? String else { return nil }
            return TollGate(at: GeoPoint(lat: la, lon: lo), name: n.isEmpty ? "料金所" : n)
        }
    }
}
