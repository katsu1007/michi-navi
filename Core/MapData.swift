import Foundation

/// オフラインの地図の中身（Resources/map.bin。形と作り方は tools/make-map.py）。描くのは Sources/OfflineMap.swift
/// 地域ごとのデータをいくつでも渡せる
final class MapData: @unchecked Sendable {
    private final class Part {
        let keep: NSData
        let p: UnsafeRawPointer
        let nFine: Int, nCoarse: Int, nNames: Int
        let oFine: Int, oCoarse: Int, oName: Int, oText: Int
        let labels: Int
        var label0 = 0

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
        @inline(__always) func u32(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt32.self)) }
        @inline(__always) func i32(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int32.self)) }
        @inline(__always) func u16(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt16.self)) }
        @inline(__always) func i16(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int16.self)) }
        @inline(__always) func i8(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: Int8.self)) }
        @inline(__always) func u8(_ o: Int) -> Int { Int(p.loadUnaligned(fromByteOffset: o, as: UInt8.self)) }

        func row(_ from: Int, _ n: Int, _ x: Int, _ y: Int) -> (Int, Int)? {
            var lo = 0, hi = n
            while lo < hi {
                let m = (lo + hi) / 2, o = 36 + (from + m) * 16
                if (i32(o), i32(o + 4)) < (x, y) { lo = m + 1 } else { hi = m }
            }
            let o = 36 + (from + lo) * 16
            guard lo < n, i32(o) == x, i32(o + 4) == y else { return nil }
            return (u32(o + 8), u32(o + 12))
        }
        func text(_ i: Int) -> String {
            let o = oName + i * 16
            return String(decoding: UnsafeRawBufferPointer(start: p + oText + u32(o + 8), count: u16(o + 12)), as: UTF8.self)
        }
        func label(_ i: Int) -> Label {
            let o = oName + i * 16
            return Label(id: label0 + i, at: GeoPoint(lat: Double(i32(o)) / 1e6, lon: Double(i32(o + 4)) / 1e6), name: text(i), kind: u8(o + 14), zoom: u8(o + 15))
        }
    }
    static let fine = 0.01, coarse = 0.1
    private let parts: [Part]
    /// データのある範囲（粗いマスの番号）
    private let box: (south: Int, north: Int, west: Int, east: Int)

    convenience init?(_ data: Data) { self.init([data]) }
    init?(_ list: [Data]) {
        let ps = list.compactMap(Part.init)
        guard !ps.isEmpty, ps.count == list.count else { return nil }
        var n = 0, b = (south: Int.max, north: Int.min, west: Int.max, east: Int.min)
        for q in ps {
            q.label0 = n; n += q.labels
            for i in q.nFine..<(q.nFine + q.nCoarse) {
                let x = q.i32(36 + i * 16), y = q.i32(40 + i * 16)
                b = (min(b.south, x), max(b.north, x), min(b.west, y), max(b.east, y))
            }
        }
        parts = ps; box = b
    }
    /// この場所の地図が入っているか
    func covers(_ g: GeoPoint) -> Bool {
        // 何も描く物が無いマスもあるので、となりのマスまで見る
        let x = Int((g.lat / Self.fine).rounded(.down)), y = Int((g.lon / Self.fine).rounded(.down))
        return parts.contains { q in (-1...1).contains { a in (-1...1).contains { q.row(0, q.nFine, x + a, y + $0) != nil } } }
    }
    /// 見る範囲のマス。引いた時に世界中のマスを調べないように、データのある所だけにする
    private func cells(_ a: Double, _ b: Double, _ s: Double, _ lo: Int, _ hi: Int) -> Range<Int> {
        let k = s == Self.fine ? 10 : 1, from = max(Int((a / s).rounded(.down)), lo * k), to = min(Int((b / s).rounded(.down)), hi * k + k - 1)
        return from <= to ? from..<(to + 1) : 0..<0
    }

    /// 四角にかかる形を1つずつ渡す（種類、輪の並び。輪は緯度・経度の並び）
    func shapes(south: Double, west: Double, north: Double, east: Double, near: Bool, want: (Int) -> Bool, _ body: (Int, [[GeoPoint]]) -> Void) {
        let size = near ? Self.fine : Self.coarse, unit = near ? 2e-6 : 1e-5
        for x in cells(south, north, size, box.south, box.north) {
            for y in cells(west, east, size, box.west, box.east) {
                // 県境の粗いマスは、どちらの地域にも同じ物が入っているので、先の1つだけ
                for q in parts {
                    guard let (s, n) = near ? q.row(0, q.nFine, x, y) : q.row(q.nFine, q.nCoarse, x, y) else { continue }
                    var o = (near ? q.oFine : q.oCoarse) + s
                    let stop = o + n, la0 = Double(x) * size, lo0 = Double(y) * size
                    while o < stop {
                        let kind = q.u8(o), rings = q.u8(o + 1), ok = want(kind)
                        o += 2
                        var out: [[GeoPoint]] = []
                        for _ in 0..<rings {
                            let c = q.u16(o)
                            var a = q.i16(o + 2), b = q.i16(o + 4)
                            o += 6
                            var r: [GeoPoint] = []
                            if ok { r.reserveCapacity(c); r.append(GeoPoint(lat: la0 + Double(a) * unit, lon: lo0 + Double(b) * unit)) }
                            for _ in 1..<max(1, c) {
                                let d = q.i8(o)
                                if d == -128 { a += q.i16(o + 1); b += q.i16(o + 3); o += 5 } else { a += d; b += q.i8(o + 1); o += 2 }
                                if ok { r.append(GeoPoint(lat: la0 + Double(a) * unit, lon: lo0 + Double(b) * unit)) }
                            }
                            if ok { out.append(r) }
                        }
                        if ok { body(kind, out) }
                    }
                    break
                }
            }
        }
    }

    struct Label: Equatable { var id: Int; var at: GeoPoint; var name: String; var kind: Int; var zoom: Int }
    /// この拡大で出す名前。大きい物から
    func labels(south: Double, west: Double, north: Double, east: Double, zoom: Double, limit: Int) -> [Label] {
        var out: [Label] = []
        for x in cells(south, north, Self.fine, box.south, box.north) {
            for y in cells(west, east, Self.fine, box.west, box.east) {
                for q in parts {
                    guard let (s, n) = q.row(q.nFine + q.nCoarse, q.nNames, x, y) else { continue }
                    for i in s..<(s + n) {
                        if Double(q.u8(q.oName + i * 16 + 15)) > zoom { break }   // マスの中は、早く出す物から並んでいる
                        let l = q.label(i)
                        if l.at.lat >= south, l.at.lat <= north, l.at.lon >= west, l.at.lon <= east { out.append(l) }
                    }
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
        for q in parts { for i in 0..<q.labels {
            let n = Self.fold(q.text(i))
            guard words.allSatisfy({ n.contains($0) }) else { continue }
            let l = q.label(i)
            // 15km で「頭から合う」1つ分くらい
            let far = g.map { $0.distance(to: l.at) / 15_000 } ?? 0
            hit.append((l, far + (n == words[0] ? 0 : n.hasPrefix(words[0]) ? 1 : 2) + (l.kind == 5 ? 1.5 : 0)))
        } }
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
