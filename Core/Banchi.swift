import Foundation

struct BanchiPoint: Equatable {
    var at: GeoPoint
    var numbers: [Int]
    var branch = 0   // 枝番（0＝無し）

    /// 続いた番号は「74〜96」にまとめる。長くなる時は途中で「ほか」
    var label: String {
        if branch > 0, let n = numbers.first { return "\(n)-\(branch)" }
        var parts: [String] = []
        var i = 0
        while i < numbers.count {
            var j = i
            while j + 1 < numbers.count, numbers[j + 1] == numbers[j] + 1 { j += 1 }
            if j - i >= 2 { parts.append("\(numbers[i])〜\(numbers[j])") } else { parts += numbers[i...j].map(String.init) }
            i = j + 1
        }
        return parts.count <= 4 ? parts.joined(separator: "・") : parts.prefix(3).joined(separator: "・") + " ほか"
    }
}

/// 番号の点（Resources/chiban.bin＝土地ごと、banchi.bin＝街区ごと。作り方と形は tools/make-numbers.py）
final class BanchiStore {
    private let d: Data
    private var cells: [Int64: (start: Int, count: Int)] = [:]

    init?(_ data: Data) {
        d = data
        guard data.count >= 8, data.prefix(4) == Data("BAN1".utf8) else { return nil }
        let n = u32(4)
        guard data.count >= 8 + n * 16 else { return nil }
        for i in 0..<n {
            let o = 8 + i * 16
            cells[Self.key(u32(o), u32(o + 4))] = (u32(o + 8), u32(o + 12))
        }
    }
    private static func key(_ a: Int, _ b: Int) -> Int64 { Int64(a) * 100_000 + Int64(b) }
    private func u16(_ o: Int) -> Int { Int(d[d.startIndex + o]) | Int(d[d.startIndex + o + 1]) << 8 }
    private func u32(_ o: Int) -> Int { u16(o) | u16(o + 2) << 16 }

    func points(south: Double, west: Double, north: Double, east: Double, limit: Int = 400) -> [BanchiPoint] {
        guard north - south < 0.05, east - west < 0.05, north > south, east > west else { return [] }
        var out: [BanchiPoint] = []
        for a in Int((south * 100).rounded(.down))...Int((north * 100).rounded(.down)) {
            for b in Int((west * 100).rounded(.down))...Int((east * 100).rounded(.down)) {
                guard let c = cells[Self.key(a, b)] else { continue }
                var o = c.start
                for _ in 0..<c.count {
                    guard o + 8 <= d.count else { break }
                    let n = u16(o + 4)
                    let p = GeoPoint(lat: Double(a * 10_000 + u16(o)) / 1e6, lon: Double(b * 10_000 + u16(o + 2)) / 1e6)
                    if p.lat >= south, p.lat <= north, p.lon >= west, p.lon <= east, o + 8 + n * 4 <= d.count {
                        out.append(BanchiPoint(at: p, numbers: (0..<n).map { u32(o + 8 + $0 * 4) }, branch: u16(o + 6)))
                        if out.count >= limit { return out }
                    }
                    o += 8 + n * 4
                }
            }
        }
        return out
    }
}
