import Foundation

/// ダウンロードできる地域の一覧（release「maps」の regions.json。作り方は tools/pack-maps.py）
struct RegionList: Codable, Equatable {
    /// データの形。アプリが読めるのはこの番号だけ（pack-maps.py と同じ数にする）
    static let format = 1
    struct File: Codable, Equatable { var kind: String; var file: String; var size: Int; var raw: Int; var sha256: String }
    struct Region: Codable, Equatable, Identifiable {
        var id: String
        var name: String
        var files: [File]
        var size: Int { files.reduce(0) { $0 + $1.size } }
        var raw: Int { files.reduce(0) { $0 + $1.raw } }
    }
    var format: Int
    var date: String
    var regions: [Region]

    static func read(_ d: Data) -> RegionList? {
        guard let l = try? JSONDecoder().decode(RegionList.self, from: d) else { return nil }
        // 名前をそのまま置き場所に使うので、変な字の入った物は読まない
        let ok = l.regions.allSatisfy { r in
            safe(r.id) && Set(r.files.map(\.kind)) == ["map", "roads"] && r.files.count == 2 && r.files.allSatisfy { safe($0.file) && $0.size > 0 && $0.raw > 0 }
        }
        return ok ? l : nil
    }
    private static func safe(_ s: String) -> Bool {
        !s.isEmpty && !s.hasPrefix(".") && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
    }
    static func megabytes(_ n: Int) -> String { "\(max(1, Int((Double(n) / 1e6).rounded())))MB" }
}
