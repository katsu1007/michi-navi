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
    private let memo = Memo()

    /// どれをいつ言ったか（同じ言い方を続けて出さないため）
    private final class Memo { var n = 0; var at: [Int: Int] = [:] }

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

    /// 案内の合間のひとりごと。毎回ちがう組み合わせで、n 個まで、決めた秒に収まるだけ続ける
    static let chat = "罵"
    func chatter(_ n: Int, within: Double = .infinity) -> [Float]? {
        var o: [Float] = [], k = 0
        for p in order(Self.chat) where k < n {
            let gap = k == 0 ? 0 : Int(rate * Double.random(in: 0.2...0.5))
            guard Double(o.count + gap + p.count) <= within * rate else { continue }
            o += [Float](repeating: 0, count: gap) + tell(p)
            k += 1
        }
        return k > 0 ? o : nil
    }
    /// 言ってよい順。最近言った 2/3 は後ろへ回し、残りは毎回ちがう順
    private func order(_ k: String) -> [Clip] {
        let all = (clips[k] ?? []).sorted { memo.at[$0.from, default: 0] < memo.at[$1.from, default: 0] }
        let said = all.filter { memo.at[$0.from] != nil }.count, late = min(said, all.count * 2 / 3)
        return all.dropLast(late).shuffled() + all.suffix(late)
    }
    private func tell(_ p: Clip) -> [Float] { memo.n += 1; memo.at[p.from] = memo.n; return read(p) }
    private func read(_ p: Clip) -> [Float] {
        (p.from..<p.from + p.count).map { Float(Int16(bitPattern: UInt16(pcm[$0 * 2]) | UInt16(pcm[$0 * 2 + 1]) << 8)) / 32768 }
    }

    /// 案内の言葉（Cue）を音にする。1つでも録音が無ければ nil（いつもの声で言う）。同じ案内に録音がいくつかあれば、最近言っていない物
    func samples(_ cue: [Cue]) -> [Float]? {
        guard !cue.isEmpty else { return nil }
        var out: [Float] = []
        for c in cue {
            guard let k = c.keys.first(where: has), let p = order(k).first else { return nil }
            if !out.isEmpty { out += [Float](repeating: 0, count: Int(rate * 0.25)) }
            out += tell(p)
        }
        return out
    }
}

/// ひとりごとを言う時を決める。案内の声とぶつけない
struct ChatterClock {
    private var next: Double?
    /// every＝平均の間（秒。0 なら言わない）、quiet＝次の案内を言い始めるまでの m。言ってよければ、使ってよい秒を返す
    mutating func due(now: Double, every: Double, quiet: Double, speed: Double, busy: Bool = false, roll: Double = .random(in: 0.5...1.5)) -> Double? {
        guard every > 0 else { next = nil; return nil }
        guard let n = next else { next = now + every * roll; return nil }
        // 止まっている時も、すぐ動き出すつもりで見る。案内との間は 1.5秒 空ける
        let room = min(quiet / max(speed, 8) - 1.5, 12)
        guard now >= n, !busy, room >= 4 else { return nil }
        next = now + every * roll
        return room
    }
}

/// 案内の中身を、文ではなく種類で表した物。keys は、合う録音を探す順番
enum Cue: Equatable {
    case ahead(Double, TurnKind), soon(TurnKind), then(TurnKind), lane(left: Bool)
    case start, reroute, camera, near, arrived

    var keys: [String] {
        switch self {
        case let .ahead(m, k):
            // 車線を保つ案内は、近づくほど言い方を変える（遠・近・直。その録音が無ければ、いつもの「寄」）
            guard let t = Self.turn(k) else { return Self.side(k).flatMap { [(m >= 550 ? "遠" : "近") + $0, $0] } }
            let d = m >= 950 ? Int((m / 1000 * 2).rounded()) * 500 : Int(max(1, (m / 100).rounded())) * 100
            return ["\(d)\(t)", "先\(t)"]
        case let .soon(k): return Self.turn(k).map { ["直\($0)"] } ?? Self.side(k).flatMap { ["直" + $0, $0] }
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
