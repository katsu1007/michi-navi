import Foundation

/// 録音しておいた声（ふつうの WAV に「どこからどこまでが、どの案内か」の目次を足した物）。
/// 1文まるごとの録音だけを鳴らす。言葉の途中で切って繋ぐと、右と左を聞き間違える
struct VoicePack {
    struct Clip: Codable { var key: String; var from: Int; var count: Int }
    struct Index: Codable { var name: String; var clips: [Clip] }

    let name: String
    let rate: Double
    private let pcm: Data            // 16bit・モノラル
    private let clips: [String: [Clip]]

    init?(_ file: Data) {
        let d = Data(file)
        func u32(_ i: Int) -> Int { (0..<4).reduce(0) { $0 | Int(d[i + $1]) << (8 * $1) } }
        func u16(_ i: Int) -> Int { Int(d[i]) | Int(d[i + 1]) << 8 }
        guard d.count > 44, d.prefix(4) == Data("RIFF".utf8), d[8..<12] == Data("WAVE".utf8) else { return nil }
        var i = 12, r = 0, ok = false, body: Data?, index: Index?
        while i + 8 <= d.count {
            let n = u32(i + 4), s = i + 8
            guard n <= d.count - s else { break }
            switch String(decoding: d[i..<i + 4], as: UTF8.self) {
            case "fmt ": guard n >= 16 else { return nil }; ok = u16(s) == 1 && u16(s + 2) == 1 && u16(s + 14) == 16; r = u32(s + 4)
            case "data": body = Data(d[s..<s + n])
            case "koe ": index = try? JSONDecoder().decode(Index.self, from: Data(d[s..<s + n]))
            default: break
            }
            i = s + n + (n & 1)
        }
        guard ok, r > 0, let b = body, let x = index else { return nil }
        let good = x.clips.filter { $0.from >= 0 && $0.count > 0 && $0.from <= b.count / 2 && $0.count <= b.count / 2 - $0.from }
        guard !good.isEmpty else { return nil }
        name = x.name; rate = Double(r); pcm = b
        clips = Dictionary(grouping: good, by: \.key)
    }

    func has(_ k: String) -> Bool { clips[k] != nil }

    /// 案内の合間のひとりごと。毎回ちがう組み合わせで、n 個を続ける
    static let chat = "罵"
    func chatter(_ n: Int) -> [Float]? {
        guard let all = clips[Self.chat], n > 0 else { return nil }
        return all.shuffled().prefix(n).reduce(into: [Float]()) { o, p in
            if !o.isEmpty { o += [Float](repeating: 0, count: Int(rate * Double.random(in: 0.2...0.5))) }
            o += read(p)
        }
    }
    private func read(_ p: Clip) -> [Float] {
        (p.from..<p.from + p.count).map { Float(Int16(bitPattern: UInt16(pcm[$0 * 2]) | UInt16(pcm[$0 * 2 + 1]) << 8)) / 32768 }
    }

    /// 案内の言葉（Cue）を音にする。1つでも録音が無ければ nil（いつもの声で言う）。同じ案内に録音がいくつかあれば、どれか
    func samples(_ cue: [Cue]) -> [Float]? {
        guard !cue.isEmpty else { return nil }
        var out: [Float] = []
        for c in cue {
            guard let k = c.keys.first(where: has), let p = clips[k]?.randomElement() else { return nil }
            if !out.isEmpty { out += [Float](repeating: 0, count: Int(rate * 0.25)) }
            out += read(p)
        }
        return out
    }
}

/// ひとりごとを言ってよい時を決める。案内の声とぶつけない
struct ChatterClock {
    private var next: Double?
    /// every＝平均の間（秒。0 なら言わない）、toNext＝次の曲がり角までの m
    mutating func due(now: Double, every: Double, toNext: Double, speed: Double, roll: Double = .random(in: 0.5...1.5)) -> Bool {
        guard every > 0 else { next = nil; return false }
        guard let n = next else { next = now + every * roll; return false }
        guard now >= n, Self.free(toNext, speed) else { return false }
        next = now + every * roll
        return true
    }
    /// 15秒のうちに、次の案内を言い始めない所（声の決まりは GuidanceTracker.speech：2000・1000・500／700・300・曲がる直前）
    static func free(_ d: Double, _ v: Double) -> Bool {
        let run = v * 15 + 30
        return ([2000, 1000, 700, 500, 300, max(60, v * 7)] as [Double]).allSatisfy { d <= $0 * 0.6 || d > $0 + run } && d > 250
    }
}

/// 案内の中身を、文ではなく種類で表した物。keys は、合う録音を探す順番
enum Cue: Equatable {
    case ahead(Double, TurnKind), soon(TurnKind), then(TurnKind), lane(left: Bool)
    case start, reroute, camera, near, arrived

    var keys: [String] {
        switch self {
        case let .ahead(m, k):
            guard let t = Self.turn(k) else { return Self.side(k) }
            let d = m >= 950 ? Int((m / 1000 * 2).rounded()) * 500 : Int(max(1, (m / 100).rounded())) * 100
            return ["\(d)\(t)", "先\(t)"]
        case let .soon(k): return Self.turn(k).map { ["直\($0)"] } ?? Self.side(k)
        case let .then(k): return Self.turn(k).map { ["次\($0)", "先\($0)"] } ?? Self.side(k)
        case let .lane(left): return [left ? "寄左" : "寄右"]
        case .start: return ["始"]
        case .reroute: return ["引"]
        case .camera: return ["オ"]
        case .near: return ["近"]
        case .arrived: return ["着"]
        }
    }
    private static func turn(_ k: TurnKind) -> String? {
        switch k {
        case .left: "左"
        case .right: "右"
        case .slightLeft: "斜左"
        case .slightRight: "斜右"
        case .uturn: "U"
        case .straight: "直進"
        case .keepLeft, .keepRight, .arrive: nil
        }
    }
    private static func side(_ k: TurnKind) -> [String] { k == .keepLeft ? ["寄左"] : k == .keepRight ? ["寄右"] : [] }
}
