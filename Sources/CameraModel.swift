import SwiftUI

/// オービスの一覧。足した物・消した物はスマホに残す
@MainActor
final class CameraModel: ObservableObject {
    @Published private(set) var list: [SpeedCamera] = []
    @Published private(set) var book = CameraBook()
    /// 今足した物（取り消しのボタンを少しの間出す）
    @Published private(set) var fresh: SpeedCamera?
    /// 地図の印を押した物
    @Published var picked: SpeedCamera?
    let tolls: [TollGate]
    private var data: [SpeedCamera] = []
    /// 配るファイルには入れない。自分の iPhone に入れる物にだけ、手元で足す
    private let more = Bundle.main.url(forResource: "orbis", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.map(SpeedCamera.read) ?? []
    private var ticket = 0
    var changed: (() -> Void)?

    init() {
        tolls = Bundle.main.url(forResource: "tolls", withExtension: "json").flatMap { try? Data(contentsOf: $0) }.map(TollGate.read) ?? []
        if let d = UserDefaults.standard.data(forKey: "cameras"), let b = try? JSONDecoder().decode(CameraBook.self, from: d) { book = b }
        refresh()
    }

    func load(_ r: Roads?) { data = CameraBook.merged(r?.cameras ?? [], more).map { c in r.map { c.placed(on: $0) } ?? c }; refresh() }

    func add(_ c: SpeedCamera) -> Bool {
        guard book.add(c, data) else { return false }
        store()
        fresh = list.last
        ticket += 1
        let mine = ticket
        Task {
            try? await Task.sleep(for: .seconds(8))
            if mine == ticket { fresh = nil }
        }
        return true
    }
    func undo() { if let c = fresh { remove(c) } }
    func remove(_ c: SpeedCamera) { book.remove(c); fresh = nil; store() }
    func trust(_ c: SpeedCamera) { book.trust(c, data); store() }
    func bringBack() { book.bringBack(); store() }

    private func store() {
        if let d = try? JSONEncoder().encode(book) { UserDefaults.standard.set(d, forKey: "cameras") }
        refresh()
    }
    private func refresh() { list = book.all(data); changed?() }
}
