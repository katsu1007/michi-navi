import MapKit
import SwiftUI

extension GeoPoint {
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

struct RouteChoice: Identifiable {
    let id = UUID()
    let name: String
    let distance: Double
    let time: TimeInterval
    let tolls: Bool
    let plan: RoutePlan

    init(_ r: MKRoute) {
        name = r.name
        distance = r.distance
        time = r.expectedTravelTime
        tolls = r.hasTolls
        plan = RoutePlan(steps: r.steps.filter { $0.transportType != .walking }.map { s in
            let n = s.polyline.pointCount, p = s.polyline.points()
            return RouteStepIn(points: (0..<n).map { GeoPoint(p[$0].coordinate) }, text: s.instructions)
        })
    }
}

struct Puck: Equatable {
    var lat: Double
    var lon: Double
    var heading: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}

@MainActor
final class NavModel: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// place＝行き先が合っているか確かめる画面
    enum Phase { case browse, place, choose, guide }

    @Published private(set) var phase: Phase = .browse
    @Published private(set) var puck: Puck?
    @Published private(set) var speedKmh = 0
    @Published private(set) var target: Place?
    @Published private(set) var choices: [RouteChoice] = []
    @Published var chosen: UUID?
    @Published private(set) var loading = false
    @Published private(set) var notice: String?
    @Published private(set) var guide: GuidanceTracker.Update?
    @Published private(set) var arrival: Date?
    @Published private(set) var denied = false
    @Published var follow = true
    @Published private(set) var rough = false
    @Published private(set) var weatherHere: Weather?
    @Published private(set) var weatherThere: Weather?

    let prefs: Prefs
    let search = SearchModel()
    let saved = SavedModel()
    private let voice: Voice
    private let manager = CLLocationManager()
    private var last: CLLocation?
    private var tracker: GuidanceTracker?
    private var current: RouteChoice?
    private var ticket = 0
    private var rerouting = false
    private var lastReroute = Date.distantPast
    private var secondsPerMeter = 0.0
    private var lastEta = Date.distantPast
    private var noticeTicket = 0

    override init() {
        let p = Prefs()
        prefs = p
        voice = Voice(p)
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    var route: RouteChoice? { phase == .guide ? current : choices.first { $0.id == chosen } }

    // MARK: 現在地

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus, r = m.accuracyAuthorization == .reducedAccuracy
        Task { @MainActor in
            self.denied = s == .denied || s == .restricted
            self.rough = !self.denied && r
            if !self.denied { self.manager.startUpdatingLocation() }
        }
    }
    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        guard let x = l.last else { return }
        Task { @MainActor in self.moved(x) }
    }

    private func moved(_ l: CLLocation) {
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy < (phase == .guide ? 200 : 20_000), l.timestamp.timeIntervalSinceNow > -10 else { return }
        last = l
        weather(l)
        let v = max(0, l.speed)
        speedKmh = Int((v * 3.6).rounded())
        search.center = l.coordinate
        // 止まっている時の向きは当てにならないので、前の向きのまま
        let course: Double? = l.course >= 0 && v > 1.5 ? l.course : nil
        var p = Puck(lat: l.coordinate.latitude, lon: l.coordinate.longitude, heading: course ?? puck?.heading ?? 0)

        if phase == .guide, let t = tracker,
           let u = t.update(GeoPoint(l.coordinate), course: course, speed: v, accuracy: l.horizontalAccuracy) {
            guide = u
            if let s = u.snapped, u.offset < 25 { p.lat = s.lat; p.lon = s.lon; p.heading = u.bearing }
            arrival = Date().addingTimeInterval(u.remaining * secondsPerMeter)
            if let s = u.speech { voice.say(s) }
            if u.arrived {
                puck = p
                finish(say: "目的地付近に着きました。")
                return
            }
            if u.offRoute { reroute() } else { refreshEta(l) }
        }
        puck = p
    }

    // MARK: 行き先とルート

    /// 選んだ場所を見せて、合っているか確かめてもらう。ルートは裏で先に調べておく
    func show(_ p: Place) {
        search.remember(p)
        target = p
        phase = .place
        load()
    }
    func openRoutes() { if phase == .place { phase = .choose } }
    func backToPlace() { if phase == .choose { phase = .place } }

    func load() {
        guard let p = target else { return }
        follow = false
        choices = []
        chosen = nil
        ticket += 1
        let mine = ticket
        guard let l = last else { notice = "現在地が分かるまでお待ちください。"; return }
        loading = true
        notice = nil
        Task {
            do {
                let r = try await routes(from: l.coordinate, to: p, alternates: true)
                guard mine == ticket else { return }
                choices = r
                chosen = r.first?.id
                if r.isEmpty { notice = "ルートが見つかりませんでした。" }
            } catch {
                guard mine == ticket else { return }
                notice = "ルートを出せませんでした。通信を確かめてください。"
            }
            loading = false
        }
    }

    func pickOnMap(_ c: CLLocationCoordinate2D) {
        guard phase != .guide else { return }
        Task {
            let m = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude),
                                                                   preferredLocale: Locale(identifier: "ja_JP")).first
            var p = m.map { Place(MKMapItem(placemark: MKPlacemark(placemark: $0))) } ?? Place(name: "選んだ場所", address: "", lat: 0, lon: 0)
            p.lat = c.latitude
            p.lon = c.longitude
            show(p)
        }
    }

    private func routes(from: CLLocationCoordinate2D, to: Place, alternates: Bool) async throws -> [RouteChoice] {
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.coordinate))
        r.transportType = .automobile
        r.requestsAlternateRoutes = alternates
        r.tollPreference = prefs.avoidTolls ? .avoid : .any
        r.highwayPreference = prefs.avoidHighways ? .avoid : .any
        return try await MKDirections(request: r).calculate().routes.map(RouteChoice.init).filter { $0.plan.points.count > 1 }
    }

    func start() {
        guard let r = route, target != nil else { return }
        search.clear()
        phase = .guide
        follow = true
        use(r)
        UIApplication.shared.isIdleTimerDisabled = true
        // 別のアプリを開いても、画面を消しても案内を続ける（LiveContainer も location と audio を持っている）
        manager.allowsBackgroundLocationUpdates = true
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        weatherThere = nil
        weatherAt = .distantPast
        voice.say("案内を始めます。実際の交通ルールに従って走ってください。")
        if let l = last { moved(l) }
    }

    private func use(_ r: RouteChoice) {
        current = r
        tracker = GuidanceTracker(plan: r.plan)
        guide = nil
        secondsPerMeter = r.time / max(1, r.plan.length)
        arrival = Date().addingTimeInterval(r.time)
        lastEta = Date()
    }

    func cancel() {
        ticket += 1
        loading = false
        choices = []
        chosen = nil
        target = nil
        notice = nil
        phase = .browse
        follow = true
    }

    func hush() { if !prefs.voice { voice.stop() } }

    private var weatherAt = Date.distantPast
    private func weather(_ l: CLLocation) {
        guard prefs.weather else {
            if weatherHere != nil || weatherThere != nil { weatherHere = nil; weatherThere = nil }
            weatherAt = .distantPast
            return
        }
        guard Date().timeIntervalSince(weatherAt) > 1200 else { return }
        weatherAt = Date()
        let goal = phase == .guide ? target : nil, when = arrival ?? Date()
        Task {
            // 取れなかった時は2分後にもう一度
            if let w = await Weather.at(l.coordinate, Date()) { weatherHere = w } else { weatherAt = Date().addingTimeInterval(-1080) }
            if let g = goal { let w = await Weather.at(g.coordinate, when); if phase == .guide, target == g { weatherThere = w } }
        }
    }

    func stop() { voice.stop(); finish(say: nil) }

    private func finish(say: String?) {
        tracker = nil
        current = nil
        guide = nil
        arrival = nil
        UIApplication.shared.isIdleTimerDisabled = false
        manager.allowsBackgroundLocationUpdates = false
        weatherThere = nil
        cancel()
        if let s = say { flash(s) }
    }

    private func flash(_ s: String) {
        noticeTicket += 1
        let mine = noticeTicket
        notice = s
        Task {
            try? await Task.sleep(for: .seconds(6))
            if mine == noticeTicket, notice == s { notice = nil }
        }
    }

    private func reroute() {
        guard !rerouting, Date().timeIntervalSince(lastReroute) > 8, let l = last, let t = target else { return }
        rerouting = true
        lastReroute = Date()
        flash("ルートを引き直しています")
        Task {
            defer { rerouting = false }
            guard let r = try? await routes(from: l.coordinate, to: t, alternates: false).first else {
                if phase == .guide { flash("引き直せませんでした。もう一度試します。") }
                return
            }
            guard phase == .guide, target == t else { return }
            use(r)
            notice = nil
            voice.say("ルートを引き直しました。")
        }
    }

    /// 渋滞で変わるので、着く時刻を3分ごとに聞き直す
    private func refreshEta(_ l: CLLocation) {
        guard Date().timeIntervalSince(lastEta) > 180, let t = target else { return }
        lastEta = Date()
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: l.coordinate))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: t.coordinate))
        r.transportType = .automobile
        r.tollPreference = prefs.avoidTolls ? .avoid : .any
        r.highwayPreference = prefs.avoidHighways ? .avoid : .any
        Task {
            guard let e = try? await MKDirections(request: r).calculateETA(), phase == .guide, let g = guide, g.remaining > 500 else { return }
            // 違う道の時間が返る事があるので、距離が近い時だけ使う
            if abs(e.distance - g.remaining) < g.remaining * 0.15 { secondsPerMeter = e.expectedTravelTime / g.remaining }
        }
    }
}
