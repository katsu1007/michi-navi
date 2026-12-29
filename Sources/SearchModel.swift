import MapKit

struct Place: Identifiable, Codable, Equatable {
    var id: String { "\(name)|\(lat)|\(lon)" }
    var name: String
    var address: String
    var lat: Double
    var lon: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }

    init(name: String, address: String, lat: Double, lon: Double) {
        self.name = name; self.address = address; self.lat = lat; self.lon = lon
    }
    init(_ l: MapData.Label) {
        self.init(name: l.name, address: MapData.kindNames[min(l.kind, MapData.kindNames.count - 1)], lat: l.at.lat, lon: l.at.lon)
    }
    init(_ m: MKMapItem) {
        let p = m.placemark
        let parts = [p.administrativeArea, p.locality, p.subLocality, p.thoroughfare, p.subThoroughfare].compactMap { $0 }
        // 同じ言葉が続く時（町の名前が2回来る事がある）は1つにする
        var a = ""
        for s in parts where !a.hasSuffix(s) { a += s }
        name = m.name ?? (a.isEmpty ? "選んだ場所" : a)
        address = a
        lat = p.coordinate.latitude
        lon = p.coordinate.longitude
    }
}

struct QuickCategory: Identifiable {
    let id: String
    let icon: String
    let kinds: [MKPointOfInterestCategory]
    static let all: [QuickCategory] = [
        .init(id: "ガソリン", icon: "fuelpump.fill", kinds: [.gasStation]),
        .init(id: "充電", icon: "ev.charger.fill", kinds: [.evCharger]),
        .init(id: "コーヒー", icon: "cup.and.saucer.fill", kinds: [.cafe, .bakery]),
        .init(id: "ごはん", icon: "fork.knife", kinds: [.restaurant]),
        .init(id: "お店", icon: "cart.fill", kinds: [.foodMarket, .store]),
        .init(id: "駐車場", icon: "parkingsign", kinds: [.parking]),
    ]
}

/// 打つたびに候補を出す（Apple の検索）
@MainActor
final class SearchModel: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var text = "" {
        didSet { if text != oldValue { changed() } }
    }
    @Published private(set) var hints: [MKLocalSearchCompletion] = []
    @Published private(set) var results: [Place] = []
    @Published private(set) var busy = false
    @Published private(set) var message: String?
    @Published private(set) var recent: [Place] = []
    @Published private(set) var words: [String] = []

    var center: CLLocationCoordinate2D? {
        didSet {
            guard let c = center else { return }
            // 少し動いただけで作り直さない
            if let o = lastCenter, GeoPoint(o).distance(to: GeoPoint(c)) < 2000 { return }
            lastCenter = c
            completer.region = MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
    }
    private var lastCenter: CLLocationCoordinate2D?
    private let completer = MKLocalSearchCompleter()
    private var ticket = 0
    /// 電波が無い時は、スマホの中の名前から探す
    var data: MapData?
    var online = true {
        // 打っている途中で電波が切れた・戻った時は、探し直す
        didSet { if online != oldValue, !text.isEmpty, results.isEmpty { changed() } }
    }
    private var own: Task<Void, Never>?

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .query]
        if let d = UserDefaults.standard.data(forKey: "recent"), let r = try? JSONDecoder().decode([Place].self, from: d) { recent = r }
        words = UserDefaults.standard.stringArray(forKey: "words") ?? []
    }

    private func changed() {
        ticket += 1
        busy = false
        results = []
        message = nil
        let q = text.trimmingCharacters(in: .whitespaces)
        own?.cancel()
        if q.isEmpty { completer.cancel(); hints = []; return }
        if online || data == nil { completer.queryFragment = q } else {
            hints = []
            own = Task {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                let l = await names(q)
                if !Task.isCancelled, text.trimmingCharacters(in: .whitespaces) == q { results = l; if l.isEmpty { message = Self.none } }
            }
        }
    }
    private static let none = "見つかりませんでした。電波が無い時は、スマホの中の名前（駅・町・お店など）だけ探せます。"

    private func names(_ q: String) async -> [Place] {
        guard let d = data else { return [] }
        let g = center.map { GeoPoint($0) }
        return await Task.detached(priority: .userInitiated) { d.search(q, near: g).map(Place.init) }.value
    }

    func clear() { text = ""; results = []; message = nil }

    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        let r = c.results
        Task { @MainActor in if !self.text.isEmpty { self.hints = r } }
    }
    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            guard !self.text.isEmpty, self.hints.isEmpty, self.results.isEmpty else { return }
            // 電波が弱い時も、スマホの中の名前から出す
            let q = self.text, l = await self.names(q)
            guard self.text == q, self.hints.isEmpty, self.results.isEmpty, !self.busy else { return }
            self.results = l
            if l.isEmpty { self.message = "候補を出せませんでした。通信を確かめてください。" }
        }
    }

    /// 1つに決まればその場所を返す。いくつもある時は results に並べる
    func pick(_ h: MKLocalSearchCompletion) async -> Place? {
        remember(word: h.title)
        return await run(MKLocalSearch(request: MKLocalSearch.Request(completion: h)), direct: true) { await self.names(h.title) }
    }
    func submit() async -> Place? {
        remember(word: text)
        if !online, data != nil { results = await names(text); message = results.isEmpty ? Self.none : nil; return nil }
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = text
        if let c = center { r.region = MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000) }
        let q = text
        return await run(MKLocalSearch(request: r), direct: false) { await self.names(q) }
    }
    func near(_ q: QuickCategory) async {
        guard let c = center else { message = "現在地が分かるまでお待ちください。"; return }
        if !online, let d = data {
            results = kinds(q, d, c)
            message = results.isEmpty ? "近くには見つかりませんでした。電波が無い時は、スマホの中の名前だけ探せます。" : nil
            return
        }
        let r = MKLocalPointsOfInterestRequest(center: c, radius: 8000)
        r.pointOfInterestFilter = MKPointOfInterestFilter(including: q.kinds)
        _ = await run(MKLocalSearch(request: r), direct: false) { self.data.map { self.kinds(q, $0, c) } ?? [] }
    }
    private func kinds(_ q: QuickCategory, _ d: MapData, _ c: CLLocationCoordinate2D) -> [Place] {
        let k: Set<Int> = ["ガソリン": [7], "コーヒー": [13], "ごはん": [13], "お店": [6, 12], "駐車場": [16]][q.id] ?? []
        return d.nearby(k, GeoPoint(c)).map(Place.init)
    }
    /// 探す画面を閉じた時。後から返事が来ても使わない
    func halt() { ticket += 1; busy = false }

    private func run(_ s: MKLocalSearch, direct: Bool, _ spare: @MainActor () async -> [Place]) async -> Place? {
        ticket += 1
        let mine = ticket
        busy = true
        message = nil
        do {
            let res = try await limited(8) { try await s.start() }
            guard mine == ticket else { return nil }
            busy = false
            var list = res.mapItems.map(Place.init)
            if direct, list.count == 1 { return list[0] }
            if let c = center {
                let g = GeoPoint(c)
                list.sort { g.distance(to: GeoPoint($0.coordinate)) < g.distance(to: GeoPoint($1.coordinate)) }
            }
            results = list
            if list.isEmpty { message = "見つかりませんでした。" }
        } catch {
            guard mine == ticket else { return nil }
            // 返事が無い時は、スマホの中の名前から
            let l = await spare()
            guard mine == ticket else { return nil }
            busy = false
            results = l
            if !l.isEmpty { return nil }
            message = "見つかりませんでした。言葉を変えるか、通信を確かめてください。"
        }
        return nil
    }

    func remember(_ p: Place) {
        recent.removeAll { $0.id == p.id }
        recent.insert(p, at: 0)
        recent = Array(recent.prefix(50))
        save()
    }
    private func remember(word w: String) {
        let w = w.trimmingCharacters(in: .whitespaces)
        guard !w.isEmpty else { return }
        words.removeAll { $0 == w }
        words.insert(w, at: 0)
        words = Array(words.prefix(30))
        UserDefaults.standard.set(words, forKey: "words")
    }
    func forget(word w: String) { words.removeAll { $0 == w }; UserDefaults.standard.set(words, forKey: "words") }
    func forgetAll() { recent = []; words = []; save(); UserDefaults.standard.set(words, forKey: "words") }
    func forget(_ p: Place) { recent.removeAll { $0.id == p.id }; save() }
    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(recent), forKey: "recent") }
}
