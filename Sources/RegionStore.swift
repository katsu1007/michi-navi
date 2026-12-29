import CryptoKit
import SwiftUI

/// オフラインの地図を、地域ごとに足したり消したりする。愛知県はアプリに初めから入っている
@MainActor
final class RegionStore: ObservableObject {
    struct Installed: Codable, Equatable, Identifiable { var id: String; var name: String; var date: String; var map: String; var roads: String; var raw: Int }
    @Published private(set) var installed: [Installed] = []
    @Published private(set) var list: RegionList?
    @Published private(set) var loading = false
    /// 一覧をもらえなかった時など
    @Published private(set) var message: String?
    /// ダウンロード中の割合（0〜1）。1 になったら、開いて確かめている所
    @Published private(set) var progress: [String: Double] = [:]
    /// 入れた・消した時に、地図を読み直してもらう
    var changed: () -> Void = {}

    private static let base = URL(string: "https://github.com/katsu1007/michi-navi/releases/download/maps/")!
    private let dir: URL
    private var jobs: [String: Task<Void, Never>] = [:]

    init() {
        let fm = FileManager.default
        var d = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("regions", isDirectory: true)
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        // また取れる物なので、iCloud のバックアップには入れない
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? d.setResourceValues(v)
        dir = d
        if let x = try? Data(contentsOf: d.appendingPathComponent("installed.json")), let l = try? JSONDecoder().decode([Installed].self, from: x) {
            installed = l.filter { fm.fileExists(atPath: d.appendingPathComponent($0.map).path) && fm.fileExists(atPath: d.appendingPathComponent($0.roads).path) }
        }
        clean()
    }

    /// 入れた地域のデータ。壊れて開けない物は飛ばす
    func data() -> [(map: Data, roads: Data)] {
        installed.compactMap { i in
            guard let m = try? Data(contentsOf: dir.appendingPathComponent(i.map), options: .mappedIfSafe),
                  let r = try? Data(contentsOf: dir.appendingPathComponent(i.roads), options: .mappedIfSafe),
                  MapData(m) != nil, Roads(r) != nil else { return nil }
            return (m, r)
        }
    }

    func refresh() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        var q = URLRequest(url: Self.base.appendingPathComponent("regions.json"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        q.httpMethod = "GET"
        guard let (d, r) = try? await URLSession.shared.data(for: q), (r as? HTTPURLResponse)?.statusCode == 200, let l = RegionList.read(d) else {
            message = "地域の一覧を取れませんでした。電波のある所で、もう一度お試しください。"
            return
        }
        guard l.format == RegionList.format else { message = "新しい形の地図です。アプリを新しくすると使えます。"; return }
        list = l
        message = nil
    }

    func newer(_ r: RegionList.Region) -> Bool {
        guard let l = list, let i = installed.first(where: { $0.id == r.id }) else { return false }
        return l.date > i.date
    }

    func download(_ r: RegionList.Region) {
        guard jobs[r.id] == nil, let date = list?.date else { return }
        progress[r.id] = 0
        message = nil
        jobs[r.id] = Task {
            // ほかのアプリに少し切り替えても続ける
            let more = MoreTime()
            defer {
                jobs[r.id] = nil
                progress[r.id] = nil
                more.end()
            }
            do {
                var done = 0, name: [String: String] = [:]
                for f in r.files {
                    let start = done
                    let tmp = try await Fetcher().get(Self.base.appendingPathComponent(f.file)) { n in
                        Task { @MainActor in if self.jobs[r.id] != nil { self.progress[r.id] = min(0.99, Double(start + n) / Double(r.size)) } }
                    }
                    try Task.checkCancellation()
                    let to = dir.appendingPathComponent("\(r.id)-\(f.kind)-\(date).bin")
                    try await Self.unpack(tmp, to, f)
                    name[f.kind] = to.lastPathComponent
                    done += f.size
                    #if DEBUG
                    // 「やめる」を押す試験のために、1つ目の後で待つ
                    if f != r.files.last, ProcessInfo.processInfo.environment["DEMO_SLOW"] == r.id { try await Task.sleep(for: .seconds(60)) }
                    #endif
                }
                progress[r.id] = 1
                try Task.checkCancellation()
                guard let m = name["map"], let o = name["roads"] else { return }
                installed.removeAll { $0.id == r.id }
                installed.append(Installed(id: r.id, name: r.name, date: date, map: m, roads: o, raw: r.raw))
                save(r.id)
            } catch is CancellationError {
                clean(r.id)
            } catch {
                clean(r.id)
                if (error as? URLError)?.code == .cancelled { return }
                message = (error as NSError).code == NSFileWriteOutOfSpaceError
                    ? "スマホの空きが足りません。\(r.name)には、約\(RegionList.megabytes(r.raw))の空きが要ります。"
                    : "\(r.name)をダウンロードできませんでした。電波のある所で、もう一度お試しください。"
            }
        }
    }
    func cancel(_ id: String) { jobs[id]?.cancel() }

    func remove(_ id: String) {
        installed.removeAll { $0.id == id }
        save()
    }

    private func save(_ job: String? = nil) {
        try? JSONEncoder().encode(installed).write(to: dir.appendingPathComponent("installed.json"), options: .atomic)
        changed()
        clean(job)
    }
    /// 使っていない物（途中でやめた物・古い版）を片付ける
    private func clean(_ job: String? = nil) {
        let busy = jobs.keys.filter { $0 != job }      // ほかにダウンロード中の地域の物は、触らない
        let keep = Set(installed.flatMap { [$0.map, $0.roads] } + ["installed.json"])
        for u in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where !keep.contains(u.lastPathComponent) && !busy.contains(where: { u.lastPathComponent.hasPrefix($0 + "-") }) {
            try? FileManager.default.removeItem(at: u)
        }
    }

    /// 開いて、中身が正しいか確かめてから置く
    nonisolated private static func unpack(_ from: URL, _ to: URL, _ f: RegionList.File) async throws {
        try await Task.detached(priority: .userInitiated) {
            defer { try? FileManager.default.removeItem(at: from) }
            let d = try (NSData(contentsOf: from, options: .mappedIfSafe)).decompressed(using: .zlib) as Data
            guard d.count == f.raw, SHA256.hash(data: d).map({ String(format: "%02x", $0) }).joined() == f.sha256 else { throw URLError(.cannotDecodeContentData) }
            guard f.kind == "map" ? MapData(d) != nil : Roads(d) != nil else { throw URLError(.cannotDecodeContentData) }
            try d.write(to: to, options: .atomic)
        }.value
    }
}

/// ほかのアプリに切り替えた後も、少しの間続ける
@MainActor
private final class MoreTime {
    private var id = UIBackgroundTaskIdentifier.invalid
    init() { id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() } }
    func end() { if id != .invalid { UIApplication.shared.endBackgroundTask(id); id = .invalid } }
}

/// 進み具合の分かるダウンロード1つ
private final class Fetcher: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private var wait: CheckedContinuation<URL, Error>?
    private var step: (Int) -> Void = { _ in }
    private var got: Result<URL, Error>?, over: Result<URL, Error>?

    func get(_ u: URL, _ step: @escaping (Int) -> Void) async throws -> URL {
        self.step = step
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 40
        let s = URLSession(configuration: c, delegate: self, delegateQueue: nil), t = s.downloadTask(with: u)
        defer { s.finishTasksAndInvalidate() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (k: CheckedContinuation<URL, Error>) in
                // 始める前に取りやめになっていても、返事が抜けないように、同じ列で見る
                s.delegateQueue.addOperation { if let o = self.over { k.resume(with: o) } else { self.wait = k; t.resume() } }
            }
        } onCancel: { t.cancel() }
    }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData n: Int64, totalBytesWritten all: Int64, totalBytesExpectedToWrite: Int64) { step(Int(all)) }
    func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo u: URL) {
        guard (t.response as? HTTPURLResponse)?.statusCode == 200 else { got = .failure(URLError(.badServerResponse)); return }
        // ここを出ると消されるので、先に動かす
        let to = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        got = Result { try FileManager.default.moveItem(at: u, to: to); return to }
    }
    func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError e: Error?) {
        let r: Result<URL, Error> = e.map { .failure($0) } ?? got ?? .failure(URLError(.unknown))
        over = r
        wait?.resume(with: r)
        wait = nil
    }
}

/// 設定の「オフラインの地図」
struct RegionsPage: View {
    @EnvironmentObject var store: RegionStore
    @State private var asking: RegionStore.Installed?

    var body: some View {
        Form {
            Section {
                row("愛知県のまわり", "アプリに入っています") { EmptyView() }
                ForEach(store.list?.regions ?? []) { r in remote(r) }
                // 一覧が取れない時も、入れた物は見えて、消せるように
                ForEach(store.installed.filter { i in !(store.list?.regions.contains { $0.id == i.id } ?? false) }) { i in
                    row(i.name, "入っています（\(RegionList.megabytes(i.raw))）") { trash(i) }
                }
                if store.loading && store.list == nil { HStack { ProgressView(); Text("地域の一覧を調べています") } }
                if let m = store.message {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(m)
                        Button("もう一度") { Task { await store.refresh() } }.buttonStyle(.bordered)
                    }
                }
            } footer: {
                Text("入れた地域では、電波が無くても、地図・検索・道案内が使えます。県をまたぐ道案内もできます。大きいので、Wi-Fi でのダウンロードをおすすめします。ダウンロードの間は、この画面を開いたままにしてください。")
            }
        }
        .navigationTitle("オフラインの地図").navigationBarTitleDisplayMode(.inline)
        .task { await store.refresh() }
        .confirmationDialog("\(asking?.name ?? "")の地図を消します。", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), titleVisibility: .visible, presenting: asking) { i in
            Button("消す", role: .destructive) { store.remove(i.id) }
        } message: { _ in Text("電波のある所で、また入れられます。") }
    }

    @ViewBuilder private func remote(_ r: RegionList.Region) -> some View {
        let have = store.installed.first { $0.id == r.id }
        if let p = store.progress[r.id] {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(r.name)
                    Spacer()
                    Button("やめる") { store.cancel(r.id) }.buttonStyle(.bordered)
                }
                ProgressView(value: p)
                Text(p >= 1 ? "開いています" : "ダウンロードしています　\(Int(p * 100))%").font(.footnote).foregroundStyle(.secondary).monospacedDigit()
            }
        } else if let i = have {
            row(r.name, store.newer(r) ? "新しい地図があります" : "入っています（\(RegionList.megabytes(i.raw))）") {
                if store.newer(r) { Button("更新") { store.download(r) }.buttonStyle(.bordered) }
                trash(i)
            }
        } else {
            row(r.name, "ダウンロード \(RegionList.megabytes(r.size))・入れた後 \(RegionList.megabytes(r.raw))") {
                Button("入れる") { store.download(r) }.buttonStyle(.borderedProminent).accessibilityLabel("\(r.name)の地図を入れる")
            }
        }
    }
    private func trash(_ i: RegionStore.Installed) -> some View {
        Button(role: .destructive) { asking = i } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
            .buttonStyle(.borderless).accessibilityLabel("\(i.name)の地図を消す")
    }
    private func row(_ name: String, _ sub: String, @ViewBuilder _ right: () -> some View) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                Text(sub).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
            right()
        }
    }
}
