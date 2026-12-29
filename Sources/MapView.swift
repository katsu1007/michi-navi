import MapKit
import SwiftUI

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

        func mapView(_ m: MKMapView, regionDidChangeAnimated animated: Bool) { numbersSync(m); namesSync(m) }

        private func puckSync(_ m: MKMapView) {
            guard let p = nav.puck, UIApplication.shared.applicationState != .background else { return }
            let guide = nav.phase == .guide
            let first = shownPuck == nil
            let changed = p != shownPuck || nav.follow != wasFollow || nav.prefs.northUp != wasNorth || guide != wasGuide
            guard changed else { return }
            let entering = first || (nav.follow && !wasFollow) || guide != wasGuide || nav.prefs.northUp != wasNorth
            shownPuck = p; wasFollow = nav.follow; wasNorth = nav.prefs.northUp; wasGuide = guide
            if first { puck.coordinate = p.coordinate; m.addAnnotation(puck) }

            let northUp = nav.prefs.northUp
            let heading = northUp ? 0 : p.heading
            var cam: MKMapCamera?
            if nav.follow {
                // 速いほど遠くまで見せる
                let far = guide ? 700 + Double(min(nav.speedKmh, 100)) * 14 : 2200
                let pitch: CGFloat = guide && !northUp ? 50 : 0
                // 見る場所を、進む方へ少しずらす。向きは地図の上ではなく「進む方」。
                // 北を上にしている時に上へずらすと、車が下の枠に隠れ、南へ走ると通り過ぎた所ばかり見える
                let a = p.heading * .pi / 180, d = far * (guide ? (northUp ? 0.07 : 0.16) : 0)
                let k = 6_371_000.0 * Double.pi / 180
                let c = CLLocationCoordinate2D(latitude: p.lat + cos(a) * d / k,
                                               longitude: p.lon + sin(a) * d / (k * cos(p.lat * .pi / 180)))
                cam = MKMapCamera(lookingAtCenter: c, fromDistance: far, pitch: pitch, heading: heading)
            }
            let mapHeading = cam?.heading ?? m.camera.heading
            let turn = {
                self.puck.coordinate = p.coordinate
                m.view(for: self.puck)?.transform = CGAffineTransform(rotationAngle: (p.heading - mapHeading) * .pi / 180)
            }
            if first {
                if let c = cam { m.setCamera(c, animated: false) }
                turn()
            } else {
                UIView.animate(withDuration: entering ? 0.6 : 1.0, delay: 0,
                               options: [entering ? .curveEaseInOut : .curveLinear, .beginFromCurrentState, .allowUserInteraction]) {
                    turn()
                    if let c = cam { m.camera = c }
                }
            }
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

        private static func touched(_ m: MKMapView) -> Bool {
            m.subviews.first?.gestureRecognizers?.contains { $0.state == .began || $0.state == .changed || $0.state == .ended } ?? false
        }
        func mapView(_ m: MKMapView, regionWillChangeAnimated animated: Bool) {
            guard Self.touched(m), nav.follow || nav.phase == .guide else { return }
            Task { @MainActor in self.nav.follow = false }
            back?.cancel()
            guard nav.phase == .guide else { return }
            back = Task { @MainActor [weak self, weak m] in
                try? await Task.sleep(for: .seconds(10))
                // まだ指で触っている間は戻さない
                while !Task.isCancelled, let v = m, Self.touched(v) { try? await Task.sleep(for: .seconds(3)) }
                guard !Task.isCancelled, let self, self.nav.phase == .guide else { return }
                self.nav.follow = true
            }
        }

        func mapViewDidChangeVisibleRegion(_ m: MKMapView) {
            guard !nav.follow, let p = shownPuck else { return }
            m.view(for: puck)?.transform = CGAffineTransform(rotationAngle: (p.heading - m.camera.heading) * .pi / 180)
        }

        func mapView(_ m: MKMapView, didSelect v: MKAnnotationView) {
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
