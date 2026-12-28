import Foundation

/// 案内の声を、割れないように大きくする
enum Loud {
    /// boost＝何倍まで持ち上げるか。大きい所は天井で抑えて、小さい所を持ち上げる
    static func up(_ x: [Float], rate: Double, boost: Float) -> [Float] {
        guard let peak = x.map(abs).max(), peak > 0.0001, rate > 0 else { return x }
        let k = 0.9 / peak
        guard boost > 1 else { return x }
        // 少し先の音まで見て、大きい音が来る前に下げておく（5ミリ秒）
        let ahead = max(1, Int(rate * 0.005)), back = Float(exp(-1 / (rate * 0.08)))
        var out = x, env: Float = 0
        for i in x.indices {
            let n = min(x.count - 1, i + ahead)
            env = max(abs(x[n] * k), env * back)
            let v = x[i] * k * min(boost, 0.95 / max(env, 0.0001))
            out[i] = max(-0.98, min(0.98, v))
        }
        return out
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
