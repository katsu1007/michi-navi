import CoreLocation
import SwiftUI

/// 設定。端末に残る
final class Prefs: ObservableObject {
    @AppStorage("voice") var voice = true
    /// 選んだ声（空＝入っている中で一番きれいな声）
    @AppStorage("voiceId") var voiceId = ""
    @AppStorage("voiceRate") var voiceRate = 1.0
    /// 声を何倍まで持ち上げるか
    @AppStorage("voiceBoost") var voiceBoost = 2.8
    /// 読み込んだ録音の声の名前（空＝無い）と、それを使うか
    @AppStorage("packName") var packName = ""
    @AppStorage("packOwn") var packOwn = false
    @AppStorage("packMet") var packMet = false
    @AppStorage("usePack") var usePack = false
    /// 録音に「ひとりごと」があるか。あれば、平均で何秒おきに言うか（0＝言わない）
    @AppStorage("packChat") var packChat = false
    @AppStorage("chatEvery") var chatEvery = 240.0
    /// 選んだ声を大きくできず、iPhone のそのままの声で話した
    @Published var plainVoice = false
    /// 話している間だけ、音楽を小さくする
    @AppStorage("duck") var duck = false
    @AppStorage("avoidTolls") var avoidTolls = false
    @AppStorage("avoidHighways") var avoidHighways = false
    @AppStorage("northUp") var northUp = false
    @AppStorage("banchi") var banchi = true
    @AppStorage("traffic") var traffic = true
    @AppStorage("photo") var photo = false
    @AppStorage("weather") var weather = true
    @AppStorage("lanes") var lanes = true
    @AppStorage("limit") var limit = true
    @AppStorage("camera") var camera = true
    /// オービスと料金所の印を地図に出す
    @AppStorage("showCams") var showCams = true
    @AppStorage("showTolls") var showTolls = true
    /// 自前の地図をいつも使う（切ってある時は、電波が無い時だけ）
    @AppStorage("ownMap") var ownMap = false
    @AppStorage("look") var look = "auto"
    @AppStorage("icon") var icon = "car"

    var scheme: ColorScheme? { look == "light" ? .light : look == "dark" ? .dark : nil }
}

#if DEBUG
enum DebugLog {
    static func tile(_ s: String, _ d: Data) {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let u = dir.appendingPathComponent("tiles.txt")
        try? (((try? String(contentsOf: u, encoding: .utf8)) ?? "") + s + "\n").write(to: u, atomically: true, encoding: .utf8)
        try? d.write(to: dir.appendingPathComponent("tile.png"))
    }
    static func add(_ s: String) {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("said.txt")
        let st = UIApplication.shared.applicationState == .background ? "裏" : "表"
        let old = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        try? (old + "\(st) \(s)\n").write(to: u, atomically: true, encoding: .utf8)
    }
}
#endif

private final class Once { var open = true }
/// 返事を待つ時間を決める。電波が弱いと、エラーにもならずに長く待つ事があるため
@MainActor
func limited<T>(_ seconds: Double, _ work: @escaping @MainActor () async throws -> T) async throws -> T {
    let o = Once()
    return try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
        Task { @MainActor in
            do { let v = try await work(); if o.open { o.open = false; c.resume(returning: v) } }
            catch { if o.open { o.open = false; c.resume(throwing: error) } }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if o.open { o.open = false; c.resume(throwing: URLError(.timedOut)) }
        }
    }
}

/// 天気（Open-Meteo）。場所は約10kmに丸めて送る
struct Weather: Equatable {
    var temp: Int
    var icon: String
    var word: String

    static func at(_ c: CLLocationCoordinate2D, _ when: Date) async -> Weather? {
        struct Res: Decodable {
            struct H: Decodable { let time: [Double]; let temperature_2m: [Double?]; let weather_code: [Int?]; let is_day: [Int?] }
            let hourly: H
        }
        let s = String(format: "https://api.open-meteo.com/v1/forecast?latitude=%.1f&longitude=%.1f&hourly=temperature_2m,weather_code,is_day&timeformat=unixtime&forecast_days=2", c.latitude, c.longitude)
        guard let u = URL(string: s), let (d, _) = try? await URLSession.shared.data(from: u),
              let h = try? JSONDecoder().decode(Res.self, from: d).hourly,
              let i = h.time.indices.min(by: { abs(h.time[$0] - when.timeIntervalSince1970) < abs(h.time[$1] - when.timeIntervalSince1970) }),
              i < h.temperature_2m.count, i < h.weather_code.count, i < h.is_day.count,
              let t = h.temperature_2m[i], let k = h.weather_code[i] else { return nil }
        let day = h.is_day[i] != 0
        let (icon, word): (String, String) = switch k {
        case 0, 1: (day ? "sun.max.fill" : "moon.stars.fill", "晴れ")
        case 2: (day ? "cloud.sun.fill" : "cloud.moon.fill", "晴れ時々くもり")
        case 3: ("cloud.fill", "くもり")
        case 45, 48: ("cloud.fog.fill", "霧")
        case 71...77, 85, 86: ("cloud.snow.fill", "雪")
        case 95...99: ("cloud.bolt.rain.fill", "雷雨")
        default: ("cloud.rain.fill", "雨")
        }
        return Weather(temp: Int(t.rounded()), icon: icon, word: word)
    }
}
