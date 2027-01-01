import Foundation

/// 案内の声を、割れないように大きくする
enum Loud {
    /// boost＝設定の値（1 ふつう＝そのまま、2.8 大きい、5 とても大きい）。大きい所は天井で抑えて、小さい所を持ち上げる。
    /// 音の天井は決まっているので、車の音に消える低い音を削り、耳に届きやすい高さ（3kHz あたり）を持ち上げてから大きくする
    static func up(_ x: [Float], rate: Double, boost: Float) -> [Float] {
        guard boost > 1, rate > 0, x.contains(where: { abs($0) > 0.0001 }) else { return x }
        let z = clear(x, rate)
        guard let peak = z.map(abs).max(), peak > 0.0001 else { return x }
        let k = 0.9 / peak
        // 少し先の音まで見て、大きい音が来る前に下げておく（5ミリ秒）
        let ahead = max(1, Int(rate * 0.005)), back = Float(exp(-1 / (rate * 0.04)))
        // 天井より少し上まで押して、角を丸めて収める（とがった所だけが下がり、全体は大きくなる）
        let much = boost > 4, push: Float = much ? 2.2 : 1.5, lift: Float = much ? 8 : 4
        var out = z, env: Float = 0
        for i in z.indices {
            let n = min(z.count - 1, i + ahead)
            env = max(abs(z[n] * k), env * back)
            out[i] = 0.98 * tanh(z[i] * k * min(lift, 0.95 / max(env, 0.0001)) * push)
        }
        return out
    }

    /// 録音の声（もともと大きくて、怒鳴っている）を大きくする。up は波の形をつぶすので、怒鳴り声だと割れて聞こえる。
    /// こちらは音量のつまみだけを、ゆっくり動かす。波の形は変えない
    static func clean(_ x: [Float], rate: Double, boost: Float) -> [Float] {
        guard rate > 0, let top = x.map(abs).max(), top > 0.0001 else { return x }
        let roof: Float = 0.9, lift: Float = boost <= 1 ? 1 : boost > 4 ? 2.6 : 1.8
        // 鳴らす時は、音の点と点の間も作り直される。そこの山の方が高いことがあるので（24000Hz の録音で 1.3倍 になった）、先に計算しておく
        let tap = (0..<12).map { j -> Float in let d = Float(j) + 0.5; return sin(.pi * d) / (.pi * d) * pow(cos(.pi * d / 25), 2) }
        let high = x.indices.map { i -> Float in
            var v: Float = 0
            for j in 0..<12 { v += tap[j] * ((i - j >= 0 ? x[i - j] : 0) + (i + 1 + j < x.count ? x[i + 1 + j] : 0)) }
            return max(abs(x[i]), abs(v))
        }
        // 1ミリ秒ごとの山の高さから、そこで上げてよい量を決める
        let h = max(1, Int(rate / 1000)), n = (x.count + h - 1) / h
        let most = (0..<n).map { k in min(lift, roof / max(0.0001, high[(k * h)..<min(x.count, (k + 1) * h)].max() ?? 0)) }
        // 前後12ミリ秒の一番低い所に合わせてから、ならす（急に動かすと、それも割れて聞こえる）
        let r = 12
        let low = (0..<n).map { k in most[max(0, k - r)...min(n - 1, k + r)].min()! }
        let g = (0..<n).map { k -> Float in let w = low[max(0, k - r)...min(n - 1, k + r)]; return w.reduce(0, +) / Float(w.count) }
        return x.indices.map { i in
            let t = Float(i) / Float(h) - 0.5, k = max(0, min(n - 1, Int(t.rounded(.down)))), m = min(n - 1, k + 1), f = max(0, min(1, t - Float(k)))
            return max(-roof, min(roof, x[i] * (g[k] * (1 - f) + g[m] * f)))
        }
    }

    /// 150Hz より下を削り、3kHz のまわりを 6dB 持ち上げる
    private static func clear(_ x: [Float], _ rate: Double) -> [Float] {
        func run(_ x: [Double], _ b: (Double, Double, Double), _ a: (Double, Double, Double)) -> [Double] {
            var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
            return x.map { v in
                let y = (b.0 * v + b.1 * x1 + b.2 * x2 - a.1 * y1 - a.2 * y2) / a.0
                x2 = x1; x1 = v; y2 = y1; y1 = y
                return y
            }
        }
        var y = x.map(Double.init)
        let w = 2 * Double.pi * 150 / rate, c = cos(w), q = sin(w) / (2 * 0.707)
        y = run(y, ((1 + c) / 2, -(1 + c), (1 + c) / 2), (1 + q, -2 * c, 1 - q))
        guard rate > 8000 else { return y.map(Float.init) }
        let g = pow(10, 6.0 / 40), w2 = 2 * Double.pi * 3000 / rate, c2 = cos(w2), q2 = sin(w2) / (2 * 0.7)
        y = run(y, (1 + q2 * g, -2 * c2, 1 - q2 * g), (1 + q2 / g, -2 * c2, 1 - q2 / g))
        return y.map(Float.init)
    }

    static func rms(_ x: [Float]) -> Double { x.isEmpty ? 0 : (x.reduce(0.0) { $0 + Double($1 * $1) } / Double(x.count)).squareRoot() }

    /// 鳴らせる形（16bit・モノラルの WAV）
    static func wav(_ x: [Float], rate: Double) -> Data {
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        let r = Int(rate)
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + x.count * 2); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(r); u32(r * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(x.count * 2)
        for v in x { withUnsafeBytes(of: Int16(max(-1, min(1, v)) * 32767).littleEndian) { d.append(contentsOf: $0) } }
        return d
    }
}
