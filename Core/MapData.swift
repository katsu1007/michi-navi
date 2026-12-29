import Foundation

/// オフラインの地図の中身（Resources/map.bin。形と作り方は tools/make-map.py）。描くのは Sources/OfflineMap.swift
final class MapData: @unchecked Sendable {
    private let keep: NSData
    private let p: UnsafeRawPointer
    private let nFine: Int, nCoarse: Int, nNames: Int
    private let oFine: Int, oCoarse: Int, oName: Int, oText: Int
    let labels: Int
    static let fine = 0.01, coarse = 0.1
    /// 地図のデータがある四角（愛知県のまわり）
    static func covers(_ g: GeoPoint) -> Bool { g.lat > 34.4 && g.lat < 35.6 && g.lon > 136.5 && g.lon < 138 }

    init?(_ data: Data) {
        guard data.count > 36, data.prefix(4) == Data("MAP1".utf8) else { return nil }
        keep = data as NSData
        p = keep.bytes
        let q = p
        let h = (0..<8).map { Int(q.loadUnaligned(fromByteOffset: 4 + $0 * 4, as: UInt32.self)) }
        nFine = h[0]; nCoarse = h[1]; nNames = h[2]; labels = h[3]
        oFine = h[4]; oCoarse = h[5]; oName = h[6]; oText = h[7]
        guard oFine == 36 + (nFine + nCoarse + nNames) * 16, oText == oName + labels * 16, data.count >= oText else { return nil }
    }
    @inline(__always) private func u32(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
    @inline(__always) private func i32(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int32.self)) }
    @inline(__always) private func u16(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
    @inline(__always) private func i16(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int16.self)) }
    @inline(__always) private func i8(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int8.self)) }
    @inline(__always) private func u8(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt8.self)) }

    private func row(_ from: Int, _ n: Int, _ x: Int, _ y: Int) -> (Int, Int)? {
        var lo = 0, hi = n
        while lo < hi {
            let m = (lo + hi) / 2, o = 36 + (from + m) * 16
            if (i32(o), i32(o + 4)) < (x, y) { lo = m + 1 } else { hi = m }
        }
        let o = 36 + (from + lo) * 16
        guard lo < n, i32(o) == x, i32(o + 4) == y else { return nil }
        return (u32(o + 8), u32(o + 12))
    }
    private static func cells(_ a: Double, _ b: Double, _ s: Double) -> ClosedRange<Int> { Int((a / s).rounded(.down))...Int((b / s).rounded(.down)) }

    /// 四角にかかる形を1つずつ渡す（種類、輪の並び。輪は緯度・経度の並び）
    func shapes(south: Double, west: Double, north: Double, east: Double, near: Bool, want: (Int) -> Bool, _ body: (Int, [[GeoPoint]]) -> Void) {
        let size = near ? Self.fine : Self.coarse, unit = near ? 2e-6 : 1e-5
        for x in Self.cells(south, north, size) {
            for y in Self.cells(west, east, size) {
                guard let (s, n) = near ? row(0, nFine, x, y) : row(nFine, nCoarse, x, y) else { continue }
                var o = (near ? oFine : oCoarse) + s
                let stop = o + n, la0 = Double(x) * size, lo0 = Double(y) * size
                while o < stop {
                    let kind = u8(o), rings = u8(o + 1), ok = want(kind)
                    o += 2
                    var out: [[GeoPoint]] = []
                    for _ in 0..<rings {
                        let c = u16(o)
                        var a = i16(o + 2), b = i16(o + 4)
                        o += 6
                        var r: [GeoPoint] = []
                        if ok { r.reserveCapacity(c); r.append(GeoPoint(lat: la0 + Double(a) * unit, lon: lo0 + Double(b) * unit)) }
                        for _ in 1..<max(1, c) {
                            let d = i8(o)
                            if d == -128 { a += i16(o + 1); b += i16(o + 3); o += 5 } else { a += d; b += i8(o + 1); o += 2 }
                            if ok { r.append(GeoPoint(lat: la0 + Double(a) * unit, lon: lo0 + Double(b) * unit)) }
                        }
                        if ok { out.append(r) }
                    }
                    if ok { body(kind, out) }
                }
            }
        }
    }

    struct Label: Equatable { var id: Int; var at: GeoPoint; var name: String; var kind: Int; var zoom: Int }
    private func label(_ i: Int) -> Label {
        let o = oName + i * 16
        return Label(id: i, at: GeoPoint(lat: Double(i32(o)) / 1e6, lon: Double(i32(o + 4)) / 1e6), name: text(i), kind: u8(o + 14), zoom: u8(o + 15))
    }
    private func text(_ i: Int) -> String {
        let o = oName + i * 16
        return String(decoding: UnsafeRawBufferPointer(start: p + oText + u32(o + 8), count: u16(o + 12)), as: UTF8.self)
    }
    /// この拡大で出す名前。大きい物から
    func labels(south: Double, west: Double, north: Double, east: Double, zoom: Double, limit: Int) -> [Label] {
        var out: [Label] = []
        for x in Self.cells(south, north, Self.fine) {
            for y in Self.cells(west, east, Self.fine) {
                guard let (s, n) = row(nFine + nCoarse, nNames, x, y) else { continue }
                for i in s..<(s + n) {
                    if Double(u8(oName + i * 16 + 15)) > zoom { break }   // マスの中は、早く出す物から並んでいる
                    let l = label(i)
                    if l.at.lat >= south, l.at.lat <= north, l.at.lon >= west, l.at.lon <= east { out.append(l) }
                }
            }
        }
        out.sort { ($0.zoom, $0.kind, $0.id) < ($1.zoom, $1.kind, $1.id) }
        return Array(out.prefix(limit))
    }

    /// 名前で探す（電波が無い時）。ぴったり・頭から合う物を先に、近い順
    func search(_ q: String, near g: GeoPoint?, limit: Int = 30) -> [Label] {
        let words = q.split(whereSeparator: { $0 == " " || $0 == "　" }).map { Self.fold(String($0)) }.filter { !$0.isEmpty }
        guard !words.isEmpty else { return [] }
        var hit: [(Label, Double)] = []
        for i in 0..<labels {
            let n = Self.fold(text(i))
            guard words.allSatisfy({ n.contains($0) }) else { continue }
            let l = label(i)
            // 15km で「頭から合う」1つ分くらい
            let far = g.map { $0.distance(to: l.at) / 15_000 } ?? 0
            hit.append((l, far + (n == words[0] ? 0 : n.hasPrefix(words[0]) ? 1 : 2) + (l.kind == 5 ? 1.5 : 0)))
        }
        return hit.sorted { $0.1 < $1.1 }.prefix(limit).map(\.0)
    }
    /// 種類で探す（近い順）
    func nearby(_ kinds: Set<Int>, _ g: GeoPoint, within r: Double = 8000, limit: Int = 25) -> [Label] {
        let dy = r / 111_000, dx = dy / cos(g.lat * .pi / 180)
        return labels(south: g.lat - dy, west: g.lon - dx, north: g.lat + dy, east: g.lon + dx, zoom: 99, limit: .max)
            .filter { kinds.contains($0.kind) }.sorted { g.distance(to: $0.at) < g.distance(to: $1.at) }.prefix(limit).map { $0 }
    }
    static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }
    static let kindNames = ["市", "区・町", "町名", "地名", "駅", "交差点", "コンビニ", "ガソリンスタンド", "病院", "学校", "公園", "寺社", "お店", "食事", "公共の施設", "休憩所", "駐車場", "その他"]
}
