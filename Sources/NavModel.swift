import Combine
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
    /// スマホの中だけで計算したルート（渋滞は入っていない）
    let own: Bool

    init(_ r: Router.Result) {
        name = r.name; distance = r.length; time = r.time; tolls = r.tolls; own = true
        plan = RoutePlan(steps: r.steps)
    }
    init(_ r: MKRoute) {
        own = false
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
    /// 矢印のボタンを押した回数（地図の大きさも元に戻す）
    @Published var recenter = 0
    @Published private(set) var rough = false
    @Published private(set) var weatherHere: Weather?
    @Published private(set) var weatherThere: Weather?

    /// 道のデータから分かる事（車線・制限速度・オービスまでの m）
    @Published private(set) var lanes: RoadGuide.Lanes?
    @Published private(set) var limit = 0
    @Published private(set) var cameraAhead: Double?

    let prefs: Prefs
    /// アプリに入っている愛知と、ダウンロードした地域を合わせた物
    @Published private(set) var roads: Roads?
    private(set) var mapData: MapData?
    let regions = RegionStore()
    let cams = CameraModel()
    private var roadGuide: RoadGuide?, guideRoads: Roads?
    private var line: Int?
    private var memo = CameraMemo()
    /// 曲がる前に寄っておく側（true＝左）
    @Published private(set) var side: Bool?
    let link = Link()
    @Published private(set) var online = true
    /// 自前の地図を出すか
    var offlineMap: Bool { (prefs.ownMap || !online) && mapData != nil && roads != nil }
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
    private var pace = 1.0                       // 秒の目安に掛けて、本当の時間に合わせる
    private var saidReroute = Date.distantPast
    private var lastUpgrade = Date.distantPast
    private var waiting = false                  // 現在地が分かったら、ルートを調べる
    private var lastFix = Date.distantPast, lastStep = Date.distantPast
    private var coastSpeed = 0.0, coasted = 0
    /// 位置が届かない間（トンネルなど）、さっきの速さで進めている
    @Published private(set) var guessing = false
    private var coasting: Task<Void, Never>?
    /// 自前の地図を出しているのに、データの外にいる
    @Published private(set) var outside = false
    private var lastEta = Date.distantPast
    private var noticeTicket = 0
    private var bag = Set<AnyCancellable>()

    override init() {
        let p = Prefs()
        prefs = p
        voice = Voice(p)
        super.init()
        cams.changed = { [weak self] in self?.camerasChanged() }
        regions.changed = { [weak self] in self?.loadData() }
        loadData()
        link.$online.receive(on: DispatchQueue.main).sink { [weak self] ok in self?.linkChanged(ok) }.store(in: &bag)
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .automotiveNavigation
        // 初めのままだと、しばらく止まっている間に位置が来なくなり、走り出しても戻らない
        manager.pausesLocationUpdatesAutomatically = false
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
        // 案内していない時のオービスの声も、最初から大きい声で言えるように
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.voice.warm() }
    }

    private func loadData() {
        func own(_ n: String) -> Data? { Bundle.main.url(forResource: n, withExtension: "bin").flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } }
        let more = regions.data()
        mapData = own("map").flatMap { MapData([$0] + more.map(\.map)) }
        roads = own("roads").flatMap { Roads([$0] + more.map(\.roads)) }
        search.data = mapData
        cams.load(roads)
        line = nil       // 道の番号が変わるので、探し直す（案内中のルートは、引いた時のデータのまま見る）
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
        guard l.horizontalAccuracy >= 0, l.horizontalAccuracy < (phase == .guide ? 100 : 20_000), l.timestamp.timeIntervalSinceNow > -10 else { return }
        #if DEBUG
        if phase == .guide, ProcessInfo.processInfo.environment["DEMO_TUNNEL"] != nil {
            let t = Date().timeIntervalSince(startedAt)
            if t > 26, t < 80 { return }
            if guessing { DebugLog.add("推定おわり \(Int(guide?.along ?? 0))m") ; checkGuess = true }
        }
        #endif
        last = l
        lastFix = Date()
        lastStep = l.timestamp
        if guessing { guessing = false }
        let out = offlineMap && !(mapData?.covers(GeoPoint(l.coordinate)) ?? false)
        if out != outside { outside = out }
        if waiting { waiting = false; if phase == .place || phase == .choose { load() } }
        weather(l)
        let v = max(0, l.speed)
        speedKmh = Int((v * 3.6).rounded())
        search.center = l.coordinate
        // 止まっている時の向きは当てにならないので、前の向きのまま
        let course: Double? = l.course >= 0 && v > 1.5 ? l.course : nil
        var p = Puck(lat: l.coordinate.latitude, lon: l.coordinate.longitude, heading: course ?? puck?.heading ?? 0)

        if l.speed >= 0 { coastSpeed = v }
        coasted = 0
        if phase == .guide, let t = tracker,
           let u = t.update(GeoPoint(l.coordinate), course: course, speed: v, accuracy: l.horizontalAccuracy) {
            #if DEBUG
            if checkGuess { checkGuess = false; DebugLog.add("本当の位置 \(Int(u.along))m") }
            #endif
            guide = u
            voice.synchronize(u)
            if let s = u.snapped, u.offset < 25 { p.lat = s.lat; p.lon = s.lon; p.heading = u.bearing }
            arrival = Date().addingTimeInterval(rest(u.along) * pace)
            if let s = u.speech { voice.say(s, u.cue, corner: u.arrived ? nil : u.next.along) } else { chatter(u.quiet, v) }
            if u.arrived {
                puck = p
                finish(say: "目的地付近に着きました。")
                return
            }
            if u.offRoute { reroute() } else {
                refreshEta(l)
                // 電波が戻っていたら、渋滞も見たルートに引き直す。曲がり角のすぐ前ではしない
                if online, current?.own == true, u.toNext > 400, Date().timeIntervalSince(lastUpgrade) > 60 { lastUpgrade = Date(); reroute(quiet: true) }
            }
            onRoute(u, v)
        } else if phase != .guide {
            onRoad(GeoPoint(l.coordinate), course, v)
        }
        puck = p
    }

    private var chatClock = ChatterClock()
    private func chatter(_ quiet: Double, _ speed: Double) {
        let on = prefs.voice && prefs.usePack && prefs.packChat
        if let s = chatClock.due(now: Date().timeIntervalSinceReferenceDate, every: on ? prefs.chatEvery : 0, quiet: quiet, speed: max(0, speed), busy: voice.busy) { voice.chatter(.random(in: 2...4), within: s) }
    }

    /// 行き先までの秒の目安（道ごとの速さ。道のデータが重なるまでは距離のまま）
    private func rest(_ along: Double) -> Double {
        roadGuide?.seconds(from: along) ?? max(0, (current?.plan.length ?? 0) - along)
    }

    /// トンネルなどで位置が届かない間、ルートの上をさっきの速さで進める。次の曲がり角までで止める
    private func coast() {
        guard phase == .guide, let t = tracker, let g = guide, g.snapped != nil, coastSpeed > 4, coasted < 300,
              Date().timeIntervalSince(lastFix) > 2.5 else { return }
        let s = g.along + coastSpeed * max(0, Date().timeIntervalSince(lastStep))
        guard s < g.next.along - 5, t.plan.length - s > 90, let p = t.plan.point(s), let b = t.plan.bearing(s),
              let u = t.update(p, course: b, speed: coastSpeed, accuracy: 10), !u.arrived, !u.offRoute else { return }
        coasted += 1
        lastStep = Date()
        if !guessing {
            guessing = true
            #if DEBUG
            DebugLog.add("推定はじめ \(Int(g.along))m")
            #endif
        }
        guide = u
        voice.synchronize(u)
        arrival = Date().addingTimeInterval(rest(u.along) * pace)
        if let w = u.speech { voice.say(w, u.cue, corner: u.next.along) } else { chatter(u.quiet, coastSpeed) }
        onRoute(u, coastSpeed)
        puck = Puck(lat: p.lat, lon: p.lon, heading: b)
    }

    // MARK: 道のデータ

    private func onRoute(_ u: GuidanceTracker.Update, _ v: Double) {
        guard let r = guideRoads, let g = roadGuide, u.snapped != nil else { lanes = nil; side = nil; limit = 0; cameraAhead = nil; return }
        let fast = v > 19.4
        let candidate = g.lanes(u.along, reach: fast ? 800 : 350)
        if prefs.lanes, let candidate, abs(candidate.at - u.next.along) <= 12,
           candidate.kind == u.next.kind, candidate.lanes.allSatisfy({ ways in
               !ways.isEmpty && ways.allSatisfy { ["left", "right", "through", "reverse", "sharp_left", "sharp_right",
                                                   "slight_left", "slight_right", "merge_to_left", "merge_to_right"].contains($0) }
           }) {
            lanes = candidate
        } else {
            lanes = nil
        }
        let upcomingSide = g.side(u.along)
        side = prefs.lanes && lanes == nil && upcomingSide?.at == u.next.along ? upcomingSide?.left : nil
        limit = prefs.limit ? g.limit(u.along, r) : 0
        let c = g.cameras.first { $0.at > u.along - 10 }
        warn(c.map { max(0, $0.at - u.along) }, c?.place, fast)
    }
    /// 案内していない時も、今の道の制限速度とオービスは出す
    private func onRoad(_ g: GeoPoint, _ course: Double?, _ v: Double) {
        lanes = nil
        side = nil
        guard let r = roads, let c = course else { return }   // 止まっている間は前のまま
        line = r.now(g, course: c, last: line)
        limit = prefs.limit ? line.map(r.limit) ?? 0 : 0
        // 前の方にあって、進む線から 40m 以内の物
        var ahead: (p: GeoPoint, d: Double)?
        let high = line.map { r.kind($0) == 0 }
        for k in cams.list where k.maybe != true && k.fits(course: c, high: high) {
            let d = g.distance(to: k.at), a = angleGap(c, g.bearing(to: k.at))
            guard d < 1200, a < 90, d * sin(a * .pi / 180) < 40, d < ahead?.d ?? .infinity else { continue }
            ahead = (k.at, d)
        }
        warn(ahead?.d, ahead?.p, v > 19.4)
    }
    private func warn(_ d: Double?, _ at: GeoPoint?, _ fast: Bool) {
        guard prefs.camera, let d, let at, d < (fast ? 1000 : 500) else { cameraAhead = nil; return }
        cameraAhead = d
        if memo.tell(at, now: Date().timeIntervalSinceReferenceDate) { voice.say("\(NavText.spoken(d))先に、オービスの情報があります。", [.camera]) }
    }

    #if DEBUG
    private var startedAt = Date.distantPast, checkGuess = false
    func demoOffline() { bag = []; linkChanged(false) }
    #endif
    private func linkChanged(_ ok: Bool) {
        guard ok != online else { return }
        online = ok
        search.online = ok
        if ok { lastUpgrade = .distantPast }
    }

    // MARK: オービスを足す

    /// 案内中に足した・消した時も、すぐ効くように
    private func camerasChanged() {
        if let p = current?.plan, let r = guideRoads { roadGuide?.watch(cams.list, p, r) }
        objectWillChange.send()
    }
    /// 今走っている所に足す
    func addCameraHere() {
        // 止まっている間は新しい位置が来ないことがある
        guard let l = last, l.timestamp.timeIntervalSinceNow > -10 || l.speed < 1.5 || guessing, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 50 else { return flash("現在地がはっきりしないので、足せませんでした。") }
        let moving = l.course >= 0 && l.speed > 1.5
        let here = puck.map { GeoPoint(lat: $0.lat, lon: $0.lon) } ?? GeoPoint(l.coordinate)
        var high: Bool?
        if let r = phase == .guide ? guideRoads : roads {
            let d = phase == .guide ? guide.flatMap { u in roadGuide?.spans.first { $0.to > u.along }?.line } : line
            high = d.map { r.kind($0) == 0 }
        }
        put(SpeedCamera(lat: here.lat, lon: here.lon, heading: moving ? l.course : nil, high: high))
    }
    /// 地図で選んだ所の近くに、高速道路と下の道の両方があるか（どちらに付いているか聞くため）
    func roadKinds(near p: Place) -> Set<Bool> {
        Set((roads?.near(GeoPoint(lat: p.lat, lon: p.lon), within: 40) ?? []).map { roads?.kind($0.line) == 0 })
    }
    func addCamera(at p: Place, high: Bool?) {
        let g = GeoPoint(lat: p.lat, lon: p.lon), h = roads?.near(g, within: 40).first { high == nil || (roads?.kind($0.line) == 0) == high }
        let q = h?.point ?? g
        put(SpeedCamera(lat: q.lat, lon: q.lon, axis: h?.bearing, high: high ?? h.map { roads?.kind($0.line) == 0 }))
        cancel()
    }
    private func put(_ c: SpeedCamera) {
        if cams.add(c) { UINotificationFeedbackGenerator().notificationOccurred(.success) } else { flash("ここのオービスは、もう入っています。") }
    }

    // MARK: 行き先とルート

    /// 選んだ場所を見せて、合っているか確かめてもらう。ルートは裏で先に調べておく
    func show(_ p: Place) {
        guard phase != .guide else { return }   // 調べている間に案内が始まっていたら、画面を変えない
        picking += 1
        voice.warm()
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
        guard let l = last else { loading = false; waiting = true; notice = "現在地が分かるまでお待ちください。"; return }
        loading = true
        notice = nil
        Task {
            do {
                let r = try await routes(from: l.coordinate, to: p, alternates: true)
                guard mine == ticket else { return }
                choices = r
                chosen = r.first?.id
                if r.isEmpty { notice = online ? "ルートが見つかりませんでした。" : "電波が無く、スマホの中の地図でも道が見つかりませんでした（入っている地域だけ使えます）。" }
            } catch {
                guard mine == ticket else { return }
                notice = "ルートを出せませんでした。もう一度お試しください。"
            }
            loading = false
        }
    }

    private var picking = 0
    func pickOnMap(_ c: CLLocationCoordinate2D) {
        guard phase != .guide else { return }
        picking += 1
        let mine = picking
        Task {
            let m = try? await limited(5) {
                try await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude),
                                                              preferredLocale: Locale(identifier: "ja_JP")).first
            }
            guard mine == picking else { return }   // 待つ間に、別の場所を選んだ・やめた
            var p = m.map { Place(MKMapItem(placemark: MKPlacemark(placemark: $0))) } ?? Place(name: "選んだ場所", address: "", lat: 0, lon: 0)
            p.lat = c.latitude
            p.lon = c.longitude
            show(p)
        }
    }

    /// 電波がある時は Apple のルート。無い時と、返事が無い時は、スマホの中で計算する
    private func routes(from: CLLocationCoordinate2D, to: Place, alternates: Bool) async throws -> [RouteChoice] {
        if online {
            do {
                let r = try await limited(alternates ? 10 : 7) { try await self.appleRoutes(from: from, to: to) }
                if alternates, !r.isEmpty { return r }
                // 引き直す時は、すぐUターンになるルートより、今の向きで走れるルートを選ぶ
                if let f = r.first {
                    guard let l = last, l.course >= 0, l.speed > 3 else { return [f] }
                    let ok = r.first { angleGap(l.course, $0.plan.bearing(min(5, $0.plan.length / 2)) ?? l.course) < 100 && $0.time < f.time * 1.3 + 180 }
                    return [ok ?? f]
                }
            } catch {
                let own = await ownRoutes(from: from, to: to, alternates: alternates)
                if own.isEmpty { throw error }
                return own
            }
        }
        return await ownRoutes(from: from, to: to, alternates: alternates)
    }

    private func ownRoutes(from: CLLocationCoordinate2D, to: Place, alternates: Bool) async -> [RouteChoice] {
        guard let r = roads else { return [] }
        let a = GeoPoint(from), b = GeoPoint(to.coordinate), tolls = prefs.avoidTolls, high = prefs.avoidHighways
        let course = last.flatMap { $0.course >= 0 && $0.speed > 1.5 ? $0.course : nil }
        return await Task.detached(priority: .userInitiated) {
            var out: [RouteChoice] = []
            if let x = Router(roads: r, avoidTolls: tolls, avoidHighways: high).find(from: a, course: course, to: b) { out.append(RouteChoice(x)) }
            // 高速を通る時は、高速なしも並べる
            if alternates, !high, let f = out.first, f.tolls,
               let y = Router(roads: r, avoidTolls: true, avoidHighways: false).find(from: a, course: course, to: b) { out.append(RouteChoice(y)) }
            return out.filter { $0.plan.points.count > 1 }
        }.value
    }

    private func appleRoutes(from: CLLocationCoordinate2D, to: Place) async throws -> [RouteChoice] {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DEMO_WEAK"] != nil { try await Task.sleep(for: .seconds(90)) }
        #endif
        let r = MKDirections.Request()
        r.source = MKMapItem(placemark: MKPlacemark(coordinate: from))
        r.destination = MKMapItem(placemark: MKPlacemark(coordinate: to.coordinate))
        r.transportType = .automobile
        r.requestsAlternateRoutes = true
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
        manager.showsBackgroundLocationIndicator = true
        weatherThere = nil
        weatherAt = .distantPast
        voice.say("案内を始めます。実際の交通ルールに従って走ってください。", [.start])
        #if DEBUG
        startedAt = Date()
        #endif
        lastUpgrade = Date()
        coasting?.cancel()
        coasting = Task { @MainActor [weak self] in
            while !Task.isCancelled { try? await Task.sleep(for: .seconds(1)); self?.coast() }
        }
        if let l = last { moved(l) }
    }

    private func use(_ r: RouteChoice) {
        current = r
        tracker = GuidanceTracker(plan: r.plan)
        voice.synchronize(nil)
        guide = nil
        pace = r.time / max(1, r.plan.length)
        arrival = Date().addingTimeInterval(r.time)
        lastEta = Date()
        roadGuide = nil
        lanes = nil
        side = nil
        guard let data = roads else { return }
        let id = r.id, plan = r.plan, list = cams.list
        Task.detached(priority: .userInitiated) {
            let g = RoadGuide(plan, data, cameras: list)
            await MainActor.run {
                guard self.current?.id == id else { return }
                // 着く時刻は今のまま、減り方だけを道ごとの速さに替える
                let at = self.guide?.along ?? 0, old = self.rest(at), new = g.seconds(from: at)
                if new > 1 { self.pace *= old / new; self.roadGuide = g; self.guideRoads = data }
                if self.cams.list != list { self.camerasChanged() }   // 調べている間に足した・消した
                self.tracker?.sides = g.sides
            }
        }
    }

    func cancel() {
        ticket += 1
        picking += 1
        waiting = false
        loading = false
        choices = []
        chosen = nil
        target = nil
        notice = nil
        phase = .browse
        follow = true
    }

    func tryVoice() { voice.stop(); voice.say("300メートル先、右方向です。", [.ahead(300, .right)]) }
    /// 録音の声のファイルを読み込む。使えたら、その名前
    func loadVoice(_ u: URL) -> String? { voice.load(u) }
    func tryChatter() { voice.stop(); voice.chatter(6) }
    func dropVoice() { voice.stop(); voice.drop() }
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
        coasting?.cancel()
        guessing = false
        tracker = nil
        current = nil
        voice.synchronize(nil)
        guide = nil
        arrival = nil
        UIApplication.shared.isIdleTimerDisabled = false
        manager.allowsBackgroundLocationUpdates = false
        weatherThere = nil
        roadGuide = nil
        lanes = nil
        side = nil
        cameraAhead = nil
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

    private func reroute(quiet: Bool = false) {
        guard !rerouting, Date().timeIntervalSince(lastReroute) > 8, let l = last, let t = target else { return }
        rerouting = true
        lastReroute = Date()
        if !quiet { flash("ルートを引き直しています") }
        Task {
            defer { rerouting = false }
            guard let r = try? await routes(from: l.coordinate, to: t, alternates: false).first else {
                if phase == .guide, !quiet { flash("引き直せませんでした。もう一度試します。") }
                return
            }
            guard phase == .guide, target == t else { return }
            if quiet, r.own { return }
            use(r)
            if quiet { return }
            notice = nil
            // 引き直しが続く時に、何度も同じ事を言わない
            if Date().timeIntervalSince(saidReroute) > 30 { voice.say("ルートを引き直しました。", [.reroute]) }
            saidReroute = Date()
        }
    }

    /// 「有料道路を使わない」などを変えた時
    func rulesChanged() {
        if phase == .guide { lastReroute = .distantPast; reroute() } else if phase != .browse { load() }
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
            if abs(e.distance - g.remaining) < g.remaining * 0.15 { pace = e.expectedTravelTime / max(1, rest(g.along)) }
        }
    }
}
