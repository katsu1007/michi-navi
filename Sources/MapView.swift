import MapKit
import SwiftUI
import UIKit.UIGestureRecognizerSubclass

/// 指が触れた・動かした・離れたを、地図が動いている途中でもすぐ知る。地図の操作の邪魔はしない
final class TouchWatch: UIGestureRecognizer {
    var down: (CGPoint) -> Void = { _ in }, moved: () -> Void = {}, up: (CGPoint) -> Void = { _ in }
    private var starts: [ObjectIdentifier: CGPoint] = [:]
    private var last = CGPoint.zero, lifted = Date.distantPast, told = false
    private(set) var most = 0
    /// 2本の指の真ん中が動いた量（つまむ・広げるだけなら小さい）
    var shift: CGFloat { hypot(midNow.x - midAt.x, midNow.y - midAt.y) }
    private var midAt = CGPoint.zero, midNow = CGPoint.zero, spots: [ObjectIdentifier: CGPoint] = [:]
    private func middle() -> CGPoint {
        let n = CGFloat(max(1, spots.count))
        return CGPoint(x: spots.values.map(\.x).reduce(0, +) / n, y: spots.values.map(\.y).reduce(0, +) / n)
    }
    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false; delaysTouchesBegan = false; delaysTouchesEnded = false
    }
    override func canPrevent(_ g: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by g: UIGestureRecognizer) -> Bool { false }
    private func tell() { if !told { told = true; moved() } }
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent) {
        let fresh = starts.isEmpty
        for x in t { last = x.location(in: view); starts[ObjectIdentifier(x)] = last; spots[ObjectIdentifier(x)] = last }
        if fresh { told = false; most = 0; down(last) }
        if starts.count > most { most = starts.count; midAt = middle(); midNow = midAt }
        // 2本の指と、続けて2回（拡大）は、動かす前から「自分で動かす」と見る
        if starts.count > 1 || fresh && Date().timeIntervalSince(lifted) < 0.35 { tell() }
    }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent) {
        for x in t {
            last = x.location(in: view)
            if starts[ObjectIdentifier(x)] != nil { spots[ObjectIdentifier(x)] = last }
            if let a = starts[ObjectIdentifier(x)], hypot(last.x - a.x, last.y - a.y) > 8 { tell() }
        }
        if starts.count == most { midNow = middle() }
    }
    private func leave(_ t: Set<UITouch>) {
        for x in t { last = x.location(in: view); starts[ObjectIdentifier(x)] = nil; spots[ObjectIdentifier(x)] = nil }
        if starts.isEmpty { lifted = Date(); up(last); state = .failed }
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent) { leave(t) }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent) { leave(t) }
    override func reset() { spots = [:]; if !starts.isEmpty { starts = [:]; up(last) } }
}

final class PuckAnnotation: NSObject, MKAnnotation { @objc dynamic var coordinate = CLLocationCoordinate2D() }
final class BanchiAnnotation: NSObject, MKAnnotation {
    let coordinate: CLLocationCoordinate2D
    let label: String
    init(_ p: BanchiPoint) { coordinate = p.at.coordinate; label = p.label }
}

/// 番地の字。地図を回しても字は立ったまま
final class BanchiView: MKAnnotationView {
    private let text = UILabel()
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        text.font = .systemFont(ofSize: 12, weight: .semibold)
        text.textColor = .label
        text.textAlignment = .center
        text.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.72)
        text.layer.cornerRadius = 4
        text.clipsToBounds = true
        addSubview(text)
        isEnabled = false
        collisionMode = .rectangle
        displayPriority = .defaultLow
        zPriority = .min
    }
    required init?(coder: NSCoder) { fatalError() }
    func show(_ s: String) {
        text.text = s
        let z = text.intrinsicContentSize
        frame.size = CGSize(width: z.width + 8, height: z.height + 3)
        text.frame = bounds
        accessibilityLabel = "番地 \(s)"
    }
}
final class SavedAnnotation: NSObject, MKAnnotation {
    let saved: SavedPlace
    var coordinate: CLLocationCoordinate2D { saved.place.coordinate }
    var title: String? { saved.place.name }
    init(_ s: SavedPlace) { saved = s }
}
final class CameraAnnotation: NSObject, MKAnnotation {
    let camera: SpeedCamera
    var coordinate: CLLocationCoordinate2D { camera.at.coordinate }
    init(_ c: SpeedCamera) { camera = c }
    static let image = badge("camera.fill", UIColor(red: 0.86, green: 0.16, blue: 0.12, alpha: 1), 30)
    static let old = badge("camera.fill", UIColor(white: 0.55, alpha: 1), 24)
}
final class TollAnnotation: NSObject, MKAnnotation {
    let gate: TollGate
    var coordinate: CLLocationCoordinate2D { gate.at.coordinate }
    var title: String? { gate.name }
    init(_ g: TollGate) { gate = g }
    static let image = badge("yensign", UIColor(red: 0.10, green: 0.50, blue: 0.28, alpha: 1), 24)
}
/// 白いふちの丸い印
private func badge(_ icon: String, _ color: UIColor, _ size: CGFloat) -> UIImage {
    UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { _ in
        let r = CGRect(x: 0, y: 0, width: size, height: size)
        UIColor.white.setFill(); UIBezierPath(ovalIn: r).fill()
        color.setFill(); UIBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
        guard let g = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.42, weight: .bold))?.withTintColor(.white, renderingMode: .alwaysOriginal) else { return }
        g.draw(at: CGPoint(x: (size - g.size.width) / 2, y: (size - g.size.height) / 2))
    }
}
/// オービスが撮っている向きの扇
final class CameraFan: MKPolygon {}
final class RouteLine: MKPolyline { var main = true; var casing = false }

struct MapView: UIViewRepresentable {
    @ObservedObject var nav: NavModel
    @ObservedObject var search: SearchModel
    @ObservedObject var prefs: Prefs
    @ObservedObject var saved: SavedModel
    var insets: UIEdgeInsets

    func makeCoordinator() -> Coordinator { Coordinator(nav) }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.showsCompass = false
        m.showsUserLocation = false
        m.isPitchEnabled = true
        #if DEBUG
        // 画面の確かめ用
        if let t = ProcessInfo.processInfo.environment["DEMO_AT"]?.split(separator: ",").compactMap({ Double($0) }), t.count == 3 {
            nav.follow = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                m.setCamera(MKMapCamera(lookingAtCenter: .init(latitude: t[0], longitude: t[1]), fromDistance: t[2], pitch: 0, heading: 0), animated: false)
            }
        }
        #endif
        m.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.long(_:))))
        context.coordinator.watch(m)
        return m
    }

    func updateUIView(_ m: MKMapView, context: Context) {
        m.layoutMargins = insets
        context.coordinator.sync(m, search.results, insets)
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        private let nav: NavModel
        private let puck = PuckAnnotation()
        private var shownPuck: Puck?
        private var wasFollow = false
        private var wasNorth = false
        private var wasGuide = false
        private var lineKey = ""
        private var pinKey = ""
        private var pinSpot = ""
        private var pins: [MKPointAnnotation] = []
        private var places: [ObjectIdentifier: Place] = [:]
        private var back: Task<Void, Never>?
        private var numbers: [BanchiAnnotation] = []
        /// 愛知・岐阜・三重（番号の無い物が愛知）
        private static func load(_ n: String) -> [BanchiStore] {
            [n, n + "-21", n + "-24"].compactMap { Bundle.main.url(forResource: $0, withExtension: "bin") }
                .compactMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }.compactMap(BanchiStore.init)
        }
        private lazy var blocks = Self.load("banchi")
        private lazy var lots = Self.load("chiban")
        private var style = ""
        private var icon = ""

        init(_ n: NavModel) { nav = n }

        func sync(_ m: MKMapView, _ results: [Place], _ insets: UIEdgeInsets) {
            ownSync(m)
            lookSync(m)
            savedSync(m)
            spotsSync(m)
            pinsSync(m, results, insets)
            linesSync(m, insets)
            puckSync(m)
            if nav.prefs.banchi != numbersOn || nav.phase != numbersPhase { numbersSync(m) }
        }

        private func lookSync(_ m: MKMapView) {
            let p = nav.prefs
            // 自前の地図の間は、Apple のお店の印と渋滞を出さない
            let own = ownMap != nil, s = "\(p.photo)|\(p.traffic)|\(own)"
            if s != style {
                style = s
                if p.photo {
                    let c = MKHybridMapConfiguration(elevationStyle: .flat); c.showsTraffic = p.traffic; m.preferredConfiguration = c
                } else {
                    let c = MKStandardMapConfiguration(elevationStyle: .flat); c.showsTraffic = p.traffic && !own
                    if own { c.pointOfInterestFilter = .excludingAll }
                    m.preferredConfiguration = c
                }
            }
            if p.icon != icon {
                icon = p.icon
                m.view(for: puck)?.image = PuckArt.image(icon)
            }
        }

        // MARK: 自前の地図

        private var ownMap: OfflineOverlay?
        private var ownData: MapData?
        private var names: [LabelAnnotation] = []
        private func ownSync(_ m: MKMapView) {
            let on = nav.offlineMap && !nav.prefs.photo || nav.offlineMap && !nav.online, dark = m.traitCollection.userInterfaceStyle == .dark
            if !on {
                guard let o = ownMap else { return }
                m.removeOverlay(o); ownMap = nil
                lineKey = ""
                style = ""
                m.removeAnnotations(names); names = []
                return
            }
            guard let d = nav.mapData, let r = nav.roads else { return }
            if ownMap?.dark == dark, ownData === d { return }
            if let o = ownMap { m.removeOverlay(o) }
            // 地域を入れた・消した時は、名前の番号も変わるので出し直す
            if ownData !== d { m.removeAnnotations(names); names = []; ownData = d }
            let o = OfflineOverlay(d, r, dark: dark)
            ownMap = o
            // Apple の字も隠す。道の線は、その上に引き直す
            #if DEBUG
            let v = ProcessInfo.processInfo.environment["DEMO_TILE"] ?? ""
            if v.contains("a") { m.addOverlay(o, level: .aboveLabels) } else if v.contains("r") { m.addOverlay(o, level: .aboveRoads) } else { m.insertOverlay(o, at: 0, level: .aboveLabels) }
            #else
            m.insertOverlay(o, at: 0, level: .aboveLabels)
            #endif
            lineKey = ""
            style = ""
            namesSync(m)
        }
        private func namesSync(_ m: MKMapView) {
            guard ownMap != nil, let d = nav.mapData, m.bounds.width > 0 else { return }
            let r = m.region, z = log2(360 / r.span.longitudeDelta * Double(m.bounds.width) / 256)
            let want = r.span.latitudeDelta > 1.5 ? [] : d.labels(
                south: r.center.latitude - r.span.latitudeDelta / 2, west: r.center.longitude - r.span.longitudeDelta / 2,
                north: r.center.latitude + r.span.latitudeDelta / 2, east: r.center.longitude + r.span.longitudeDelta / 2, zoom: z + 0.3, limit: 160)
            let ids = Set(want.map(\.id)), old = Set(names.map(\.label.id))
            m.removeAnnotations(names.filter { !ids.contains($0.label.id) })
            let new = want.filter { !old.contains($0.id) }.map(LabelAnnotation.init)
            m.addAnnotations(new)
            names = names.filter { ids.contains($0.label.id) } + new
        }

        private var savedPins: [SavedAnnotation] = []
        private func savedSync(_ m: MKMapView) {
            // 行き先を見ている間は、その場所の印と重ならないようにする
            let want = nav.saved.list.filter { s in nav.target.map { nav.saved.find($0)?.id != s.id } ?? true }
            guard want != savedPins.map(\.saved) else { return }
            m.removeAnnotations(savedPins)
            savedPins = want.map(SavedAnnotation.init)
            m.addAnnotations(savedPins)
        }

        private var camPins: [CameraAnnotation] = [], camFans: [CameraFan] = [], tollPins: [TollAnnotation] = []
        private var fansOwn = false
        /// オービスと料金所の印。引いて見ている時は、地図が埋まるので出さない
        private func spotsSync(_ m: MKMapView) {
            let far = m.camera.centerCoordinateDistance, p = nav.prefs, own = ownMap != nil
            let want = p.showCams && far < 60_000 ? nav.cams.list : []
            if want != camPins.map(\.camera) || own != fansOwn {
                fansOwn = own
                m.removeAnnotations(camPins); m.removeOverlays(camFans)
                camPins = want.map(CameraAnnotation.init)
                camFans = want.compactMap { c in
                    // 走ってくる車の方を向く
                    guard let h = c.heading, c.maybe != true else { return nil }
                    let o = MKMapPoint(c.at.coordinate), k = MKMapPointsPerMeterAtLatitude(c.lat) * 70
                    let arc = stride(from: -24.0, through: 24, by: 6).map { d -> MKMapPoint in
                        let a = (h + 180 + d) * .pi / 180
                        return MKMapPoint(x: o.x + sin(a) * k, y: o.y - cos(a) * k)
                    }
                    return CameraFan(points: [o] + arc, count: arc.count + 1)
                }
                m.addAnnotations(camPins)
                m.addOverlays(camFans, level: own ? .aboveLabels : .aboveRoads)
            }
            let gates = p.showTolls && far < 12_000
            if gates == tollPins.isEmpty, !nav.cams.tolls.isEmpty {
                m.removeAnnotations(tollPins)
                tollPins = gates ? nav.cams.tolls.map(TollAnnotation.init) : []
                m.addAnnotations(tollPins)
            }
        }

        private var numbersOn = false
        private var numbersPhase = NavModel.Phase.browse

        /// ぐっと拡大した時だけ番地を出す。走っている間は、自分で地図を触った時と、着く手前だけ
        private func numbersSync(_ m: MKMapView) {
            numbersOn = nav.prefs.banchi
            numbersPhase = nav.phase
            let driving = nav.phase == .guide && nav.follow && (nav.guide?.remaining ?? .infinity) > 400
            var want: [BanchiPoint] = []
            let far = m.camera.centerCoordinateDistance
            if nav.prefs.banchi, !driving, far < 1100 {
                let r = m.region
                func find(_ s: [BanchiStore]) -> [BanchiPoint] {
                    s.flatMap { $0.points(south: r.center.latitude - r.span.latitudeDelta / 2, west: r.center.longitude - r.span.longitudeDelta / 2,
                              north: r.center.latitude + r.span.latitudeDelta / 2, east: r.center.longitude + r.span.longitudeDelta / 2, limit: 700) }
                }
                // 土地ごとの番号は細かいので、もう少し近づいてから
                want = (far < 600 ? find(lots) : []) + find(blocks)
            }
            func key(_ c: CLLocationCoordinate2D) -> String { String(format: "%.6f,%.6f", c.latitude, c.longitude) }
            let keep = Set(want.map { key($0.at.coordinate) })
            let old = Set(numbers.map { key($0.coordinate) })
            let gone = numbers.filter { !keep.contains(key($0.coordinate)) }
            let new = want.filter { !old.contains(key($0.at.coordinate)) }.map(BanchiAnnotation.init)
            m.removeAnnotations(gone)
            m.addAnnotations(new)
            numbers = numbers.filter { keep.contains(key($0.coordinate)) } + new
        }

        func mapView(_ m: MKMapView, regionDidChangeAnimated animated: Bool) {
            // 車を追いかけて少しずつ動かしている間は、1コマごとには出し直さない（位置が来るたびに1回）
            guard link == nil || fingers || !nav.follow else { return }
            numbersSync(m); namesSync(m); spotsSync(m)
        }

        // MARK: 追いかける動き

        /// 地図の見え方。1コマずつ自分で動かす（任せると、動いている間は指で触っても地図が動かない）
        private struct Look { var lat, lon, far: Double; var pitch: CGFloat; var heading: Double }
        private var link: CADisplayLink?
        private weak var map: MKMapView?
        private var lookFrom: Look?, lookTo: Look?, lookNow: Look?
        private var carFrom: Puck?, carTo: Puck?, carNow: Puck?
        private var glideAt = 0.0, glideFor = 1.0, glideEase = false

        private func glide(_ m: MKMapView, to look: Look?, car: Puck, seconds: Double, ease: Bool) {
            map = m
            let c = m.camera
            // 追いかけ続けている時は前の続きから。指で動かした後は、今見えている所から
            lookFrom = look == nil ? nil : lookNow ?? Look(lat: c.centerCoordinate.latitude, lon: c.centerCoordinate.longitude,
                                                          far: c.centerCoordinateDistance, pitch: c.pitch, heading: c.heading)
            lookTo = look
            carFrom = carNow ?? car; carTo = car
            glideAt = CACurrentMediaTime(); glideFor = max(seconds, 0.01); glideEase = ease
            if link == nil {
                let l = CADisplayLink(target: self, selector: #selector(step))
                l.add(to: .main, forMode: .common); link = l
            }
        }
        @objc private func step() {
            guard let m = map, let a = carFrom, let b = carTo else { link?.invalidate(); link = nil; return }
            var k = min(1, max(0, (CACurrentMediaTime() - glideAt) / glideFor))
            let done = k >= 1
            if glideEase { k = k * k * (3 - 2 * k) }
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * k }
            func turn(_ x: Double, _ y: Double) -> Double { x + ((y - x + 540).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) * k - 180 * k }
            let car = Puck(lat: mix(a.lat, b.lat), lon: mix(a.lon, b.lon), heading: turn(a.heading, b.heading))
            carNow = car
            if let f = lookFrom, let t = lookTo {
                let n = Look(lat: mix(f.lat, t.lat), lon: mix(f.lon, t.lon), far: mix(f.far, t.far),
                             pitch: CGFloat(mix(Double(f.pitch), Double(t.pitch))), heading: turn(f.heading, t.heading))
                lookNow = n
                m.setCamera(MKMapCamera(lookingAtCenter: .init(latitude: n.lat, longitude: n.lon), fromDistance: n.far, pitch: n.pitch, heading: n.heading), animated: false)
            }
            puck.coordinate = car.coordinate
            m.view(for: puck)?.transform = CGAffineTransform(rotationAngle: (car.heading - (lookNow?.heading ?? m.camera.heading)) * .pi / 180)
            if done { link?.invalidate(); link = nil }
        }

        // MARK: 指

        private var fingers = false
        /// 自分で決めた大きさ（拡大・縮小した時）。矢印のボタンと、案内の始まり・終わりで、速さに合わせた大きさに戻す
        private var myFar: Double?
        private var farDown = 0.0, chasing = false, judge: Task<Void, Never>?, wasRecenter = 0

        /// 指を離して、地図の動きが収まってから見る。大きさだけ変えた時は、その大きさのまま追いかけ続ける
        private func lifted(_ m: MKMapView, _ w: TouchWatch) {
            guard nav.phase == .guide || nav.phase == .browse else { return }
            let still = w.most == 1 || w.shift < 60
            judge?.cancel()
            judge = Task { @MainActor [weak self, weak m] in
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled, let self, let m else { return }
                self.judge = nil
                guard self.nav.phase == .guide || self.nav.phase == .browse else { return }
                let far = m.camera.centerCoordinateDistance, zoomed = self.farDown > 0 && abs(far / self.farDown - 1) > 0.05
                if zoomed { self.myFar = far }
                if zoomed, still, self.chasing { self.nav.follow = true; return }
                guard self.nav.phase == .guide, !self.nav.follow else { return }
                self.back = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: .seconds(9.4))
                    guard !Task.isCancelled, let self, !self.fingers, self.nav.phase == .guide else { return }
                    self.nav.follow = true
                }
            }
        }
        func watch(_ m: MKMapView) {
            let w = TouchWatch()
            w.down = { [weak self, weak m] at in
                guard let self, let m else { return }
                #if DEBUG
                self.probe(m, at, "触った")
                #endif
                // 触った瞬間に地図を止める。車だけは動かし続ける
                self.fingers = true
                // 続けて触っている間は、最初に触った時と比べる
                if self.judge == nil { self.farDown = m.camera.centerCoordinateDistance; self.chasing = self.nav.follow }
                self.judge?.cancel()
                self.lookFrom = nil; self.lookTo = nil; self.lookNow = nil
            }
            w.moved = { [weak self] in
                guard let self else { return }
                self.back?.cancel()
                if self.nav.follow { self.nav.follow = false }
            }
            w.up = { [weak self, weak m, weak w] at in
                guard let self, let m, let w else { return }
                self.fingers = false
                #if DEBUG
                self.probe(m, at, "離した", w.most)
                #endif
                self.back?.cancel()
                // 軽く触っただけなら、止めた所からすぐ追いかけ直す
                if self.nav.follow { self.judge = nil; self.wasFollow = false; self.puckSync(m); return }
                self.lifted(m, w)
            }
            m.addGestureRecognizer(w)
        }
        #if DEBUG
        /// 確かめ用：指で動かした分だけ地図が動いたか、画面が固まらなかったか
        private var farWas = 0, grabbed = CLLocationCoordinate2D(), grabAt = CGPoint.zero, stall: Stall?
        private final class Stall {
            var last = CACurrentMediaTime(), worst = 0.0, link: CADisplayLink?
            @objc func tick() { let n = CACurrentMediaTime(); worst = max(worst, n - last); last = n }
        }
        private func probe(_ m: MKMapView, _ at: CGPoint, _ what: String, _ count: Int = 0) {
            if what == "触った" {
                farWas = Int(m.camera.centerCoordinateDistance)
                grabbed = m.convert(at, toCoordinateFrom: m); grabAt = at
                let s = Stall(); s.link = CADisplayLink(target: s, selector: #selector(Stall.tick)); s.link?.add(to: .main, forMode: .common); stall = s
                return
            }
            let p = m.convert(grabbed, toPointTo: m), follow = nav.follow
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                let q = m.convert(self.grabbed, toPointTo: m)
                self.stall?.link?.invalidate()
                DebugLog.add("指の動き \(Int(hypot(at.x - self.grabAt.x, at.y - self.grabAt.y))) ずれ \(Int(hypot(p.x - at.x, p.y - at.y))) 3秒後のずれ \(Int(hypot(q.x - at.x, q.y - at.y))) 追尾 \(follow)→\(self.nav.follow) 本数 \(count) 遠さ \(self.farWas)→\(Int(m.camera.centerCoordinateDistance)) 一番長い固まり \(Int((self.stall?.worst ?? 0) * 1000))ms 番地 \(self.numbers.count) 速さ \(self.nav.speedKmh)")
            }
        }
        #endif

        private var lastMapSize = CGSize.zero
        private func puckSync(_ m: MKMapView) {
            guard let p = nav.puck, UIApplication.shared.applicationState != .background else { return }
            let guide = nav.phase == .guide
            let first = shownPuck == nil
            let resized = lastMapSize != m.bounds.size
            lastMapSize = m.bounds.size
            let changed = resized || p != shownPuck || nav.follow != wasFollow || nav.prefs.northUp != wasNorth || guide != wasGuide || nav.recenter != wasRecenter
            guard changed else { return }
            let entering = first || (nav.follow && !wasFollow) || guide != wasGuide || nav.prefs.northUp != wasNorth || nav.recenter != wasRecenter
            if guide != wasGuide || nav.recenter != wasRecenter { myFar = nil; judge?.cancel(); judge = nil }
            wasRecenter = nav.recenter
            shownPuck = p; wasFollow = nav.follow; wasNorth = nav.prefs.northUp; wasGuide = guide
            if first { puck.coordinate = p.coordinate; m.addAnnotation(puck) }

            let northUp = nav.prefs.northUp
            let heading = northUp ? 0 : p.heading
            var cam: MKMapCamera?
            if nav.follow, !fingers {
                // 速いほど遠くまで見せる。自分で大きさを決めた時は、そのまま
                let far = myFar ?? (guide ? 700 + Double(min(nav.speedKmh, 100)) * 14 : 2200)
                let pitch: CGFloat = guide && !northUp ? 50 : 0
                // 進む向きが上の時だけ、見る場所を進む方へずらす（先が広く見える）。
                // 北が上の時は、どちらへ走っても車を真ん中に置く（ずらすと、向きによって端や下の枠へ寄る）
                let a = p.heading * .pi / 180
                let wide = m.bounds.width > m.bounds.height
                let d = guide && !northUp ? far * (wide ? 0.08 : 0.16) : 0
                let k = 6_371_000.0 * Double.pi / 180
                let c = CLLocationCoordinate2D(latitude: p.lat + cos(a) * d / k,
                                               longitude: p.lon + sin(a) * d / (k * cos(p.lat * .pi / 180)))
                cam = MKMapCamera(lookingAtCenter: c, fromDistance: far, pitch: pitch, heading: heading)
            }
            if first {
                if let c = cam { m.setCamera(c, animated: false) }
                carNow = p
            }
            if cam == nil { lookNow = nil }
            #if DEBUG
            if entering { DebugLog.add("指の動き 追いかけ直す 遠さ \(Int(cam?.centerCoordinateDistance ?? 0)) 自分で \(Int(myFar ?? 0))") }
            #endif
            glide(m, to: cam.map { Look(lat: $0.centerCoordinate.latitude, lon: $0.centerCoordinate.longitude, far: $0.centerCoordinateDistance, pitch: $0.pitch, heading: $0.heading) },
                  car: p, seconds: first ? 0 : entering ? 0.6 : 1, ease: entering)
            if cam != nil { numbersSync(m); namesSync(m) }
        }

        private func linesSync(_ m: MKMapView, _ insets: UIEdgeInsets) {
            let r = nav.route
            var key = "\(nav.phase)|\(r?.id.uuidString ?? "-")|\(nav.choices.count)"
            let step = nav.phase == .guide ? Int((nav.guide?.along ?? 0) / 15) : 0
            let fresh = !lineKey.hasPrefix(key + "#")
            key += "#\(step)"
            // 道が並ぶと下の札が大きくなるので、決まってからもう一度合わせる。後で自分で動かした地図は戻さない
            if nav.phase == .choose, let r, key == lineKey, insets != fitInsets, Date().timeIntervalSince(fitAt) < 3 { fit(m, r, insets) }
            guard key != lineKey else { return }
            lineKey = key
            let old = m.overlays.filter { $0 is RouteLine }
            func add(_ pts: [GeoPoint], main: Bool) {
                guard pts.count > 1 else { return }
                let c = pts.map(\.coordinate)
                let a = RouteLine(coordinates: c, count: c.count); a.main = main; a.casing = true
                let b = RouteLine(coordinates: c, count: c.count); b.main = main
                m.addOverlay(a, level: ownMap == nil ? .aboveRoads : .aboveLabels)
                m.addOverlay(b, level: ownMap == nil ? .aboveRoads : .aboveLabels)
            }
            if nav.phase == .choose { for c in nav.choices where c.id != r?.id { add(c.plan.points, main: false) } }
            if nav.phase != .place, let r { add(nav.phase == .guide ? r.plan.ahead(of: nav.guide?.along ?? 0) : r.plan.points, main: true) }
            m.removeOverlays(old)
            if nav.phase == .choose, fresh, let r { fitAt = Date(); fit(m, r, insets) }
        }
        private var fitAt = Date.distantPast, fitInsets = UIEdgeInsets.zero
        private func fit(_ m: MKMapView, _ r: RouteChoice, _ insets: UIEdgeInsets) {
            fitInsets = insets
            let c = r.plan.points.map(\.coordinate)
            // 上の知らせと下の札の分は layoutMargins に入れてある。ここでも足すと2重に引かれて、ルートが小さくなる
            let box = MKPolyline(coordinates: c, count: c.count).boundingMapRect
            m.setVisibleMapRect(box, edgePadding: UIEdgeInsets(top: 100, left: 40, bottom: 30, right: 40), animated: true)
            #if DEBUG
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                let a = m.convert(MKMapPoint(x: box.minX, y: box.minY).coordinate, toPointTo: m), b = m.convert(MKMapPoint(x: box.maxX, y: box.maxY).coordinate, toPointTo: m)
                DebugLog.add("ルートの枠 上\(Int(a.y)) 下\(Int(b.y)) 左\(Int(a.x)) 右\(Int(b.x)) 画面\(Int(m.bounds.width))x\(Int(m.bounds.height)) 余白 上\(Int(insets.top)) 下\(Int(insets.bottom))")
            }
            #endif
        }

        private func pinsSync(_ m: MKMapView, _ results: [Place], _ insets: UIEdgeInsets) {
            let list = nav.target.map { [$0] } ?? results
            // 自分で付けた名前があれば、印にもその名前を出す
            func name(_ p: Place) -> String { nav.saved.find(p)?.place.name ?? p.name }
            let spot = list.map(\.id).joined(), key = spot + list.map(name).joined()
            let moved = spot != pinSpot
            pinSpot = spot
            defer { lastPhase = nav.phase }
            if key == pinKey {
                if let t = nav.target, nav.phase == .place, lastPhase == .choose { focus(m, t) }
                return
            }
            pinKey = key
            m.removeAnnotations(pins)
            places = [:]
            pins = list.map { p in
                let a = MKPointAnnotation()
                a.coordinate = p.coordinate
                a.title = name(p)
                places[ObjectIdentifier(a)] = p
                return a
            }
            m.addAnnotations(pins)
            guard moved else { return }   // 名前だけ変わった時は、地図を動かさない
            if nav.target == nil, !list.isEmpty {
                nav.follow = false
                wasFollow = false
                m.showAnnotations(pins, animated: true)
            } else if let t = nav.target, nav.phase == .place { focus(m, t) }
        }

        private var lastPhase = NavModel.Phase.browse
        /// 建物が見分けられるくらい近づける
        private func focus(_ m: MKMapView, _ t: Place) {
            m.setCamera(MKMapCamera(lookingAtCenter: t.coordinate, fromDistance: 550, pitch: 0, heading: 0), animated: true)
        }

        // MARK: 指で触った時

        @objc func long(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let m = g.view as? MKMapView else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            nav.pickOnMap(m.convert(g.location(in: m), toCoordinateFrom: m))
        }

        func mapViewDidChangeVisibleRegion(_ m: MKMapView) {
            guard !nav.follow, let p = shownPuck else { return }
            m.view(for: puck)?.transform = CGAffineTransform(rotationAngle: (p.heading - m.camera.heading) * .pi / 180)
        }

        func mapView(_ m: MKMapView, didSelect v: MKAnnotationView) {
            if let c = v.annotation as? CameraAnnotation {
                m.deselectAnnotation(c, animated: false)
                Task { @MainActor in self.nav.cams.picked = c.camera }
                return
            }
            if nav.phase == .browse, let s = v.annotation as? SavedAnnotation {
                m.deselectAnnotation(s, animated: false)
                Task { @MainActor in self.nav.show(s.saved.place) }
                return
            }
            guard nav.phase == .browse, let a = v.annotation, let p = places[ObjectIdentifier(a)] else { return }
            Task { @MainActor in self.nav.show(p) }
        }

        func mapView(_ m: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
            if a is PuckAnnotation {
                let v = MKAnnotationView(annotation: a, reuseIdentifier: "puck")
                v.image = PuckArt.image(nav.prefs.icon)
                v.displayPriority = .required
                v.zPriority = .max
                v.isEnabled = false
                v.accessibilityLabel = "現在地"
                return v
            }
            if let c = a as? CameraAnnotation {
                let v = m.dequeueReusableAnnotationView(withIdentifier: "camera") ?? MKAnnotationView(annotation: a, reuseIdentifier: "camera")
                v.annotation = a
                v.image = c.camera.maybe == true ? CameraAnnotation.old : CameraAnnotation.image
                v.displayPriority = .required
                v.accessibilityLabel = c.camera.maybe == true ? "昔の情報のオービス" : c.camera.own ? "自分で足したオービス" : "オービス"
                return v
            }
            if let t = a as? TollAnnotation {
                let v = m.dequeueReusableAnnotationView(withIdentifier: "toll") ?? MKAnnotationView(annotation: a, reuseIdentifier: "toll")
                v.annotation = a
                v.image = TollAnnotation.image
                v.canShowCallout = true
                v.displayPriority = .defaultHigh
                v.accessibilityLabel = t.gate.name
                return v
            }
            if let s = a as? SavedAnnotation {
                let v = MKMarkerAnnotationView(annotation: a, reuseIdentifier: "saved")
                v.markerTintColor = UIColor(s.saved.kind.color)
                v.glyphImage = UIImage(systemName: s.saved.kind.icon)
                v.displayPriority = .defaultHigh
                return v
            }
            if let l = a as? LabelAnnotation {
                let v = m.dequeueReusableAnnotationView(withIdentifier: "name") as? LabelView ?? LabelView(annotation: a, reuseIdentifier: "name")
                v.annotation = a
                v.show(l.label)
                return v
            }
            if let b = a as? BanchiAnnotation {
                let v = m.dequeueReusableAnnotationView(withIdentifier: "banchi") as? BanchiView ?? BanchiView(annotation: a, reuseIdentifier: "banchi")
                v.annotation = a
                v.show(b.label)
                return v
            }
            let v = MKMarkerAnnotationView(annotation: a, reuseIdentifier: "pin")
            v.markerTintColor = .systemRed
            v.displayPriority = .required
            return v
        }

        func mapView(_ m: MKMapView, rendererFor o: MKOverlay) -> MKOverlayRenderer {
            if let f = o as? OfflineOverlay { return MKTileOverlayRenderer(tileOverlay: f) }
            if let f = o as? CameraFan {
                let r = MKPolygonRenderer(polygon: f)
                r.fillColor = UIColor.systemRed.withAlphaComponent(0.28)
                r.strokeColor = UIColor.systemRed.withAlphaComponent(0.8)
                r.lineWidth = 1.5
                return r
            }
            guard let l = o as? RouteLine else { return MKOverlayRenderer(overlay: o) }
            let r = MKPolylineRenderer(polyline: l)
            r.lineCap = .round
            r.lineJoin = .round
            r.lineWidth = l.casing ? 11 : 7
            if l.main {
                r.strokeColor = l.casing ? UIColor(red: 0.05, green: 0.22, blue: 0.55, alpha: 1) : UIColor(red: 0.25, green: 0.60, blue: 1, alpha: 1)
            } else {
                r.strokeColor = l.casing ? .systemGray : .systemGray3
            }
            return r
        }
    }
}
