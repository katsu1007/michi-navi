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
final class RouteLine: MKPolyline { var main = true; var casing = false }

/// 上から見た車のしるし
enum PuckArt {
    static let image: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 44, height: 64)).image { c in
        let g = c.cgContext
        func box(_ r: CGRect, _ k: CGFloat, _ color: UIColor) { color.setFill(); UIBezierPath(roundedRect: r, cornerRadius: k).fill() }
        g.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        box(CGRect(x: 7, y: 4, width: 30, height: 56), 11, .white)
        g.setShadow(offset: .zero, blur: 0, color: nil)
        box(CGRect(x: 9.5, y: 6.5, width: 25, height: 51), 9, UIColor(red: 0.95, green: 0.45, blue: 0.16, alpha: 1))
        let glass = UIColor(red: 0.10, green: 0.17, blue: 0.24, alpha: 1)
        box(CGRect(x: 12, y: 19, width: 20, height: 10), 4, glass)
        box(CGRect(x: 13, y: 45, width: 18, height: 6), 3, glass)
        box(CGRect(x: 11.5, y: 8.5, width: 6, height: 4), 2, UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1))
        box(CGRect(x: 26.5, y: 8.5, width: 6, height: 4), 2, UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1))
    }
}

struct MapView: UIViewRepresentable {
    @ObservedObject var nav: NavModel
    @ObservedObject var search: SearchModel
    var insets: UIEdgeInsets

    func makeCoordinator() -> Coordinator { Coordinator(nav) }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        let c = MKStandardMapConfiguration(elevationStyle: .flat)
        c.showsTraffic = true
        m.preferredConfiguration = c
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
        private var pins: [MKPointAnnotation] = []
        private var places: [ObjectIdentifier: Place] = [:]
        private var back: Task<Void, Never>?
        private var numbers: [BanchiAnnotation] = []
        private lazy var store: BanchiStore? = Bundle.main.url(forResource: "banchi", withExtension: "bin")
            .flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) }.flatMap(BanchiStore.init)

        init(_ n: NavModel) { nav = n }

        func sync(_ m: MKMapView, _ results: [Place], _ insets: UIEdgeInsets) {
            pinsSync(m, results, insets)
            linesSync(m, insets)
            puckSync(m)
            if nav.banchiOn != numbersOn || nav.phase != numbersPhase { numbersSync(m) }
        }

        private var numbersOn = false
        private var numbersPhase = NavModel.Phase.browse

        /// ぐっと拡大した時だけ番地を出す。走っている間は、自分で地図を触った時と、着く手前だけ
        private func numbersSync(_ m: MKMapView) {
            numbersOn = nav.banchiOn
            numbersPhase = nav.phase
            let driving = nav.phase == .guide && nav.follow && (nav.guide?.remaining ?? .infinity) > 400
            var want: [BanchiPoint] = []
            if nav.banchiOn, !driving, m.camera.centerCoordinateDistance < 1100 {
                let r = m.region
                want = store?.points(south: r.center.latitude - r.span.latitudeDelta / 2, west: r.center.longitude - r.span.longitudeDelta / 2,
                                     north: r.center.latitude + r.span.latitudeDelta / 2, east: r.center.longitude + r.span.longitudeDelta / 2) ?? []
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

        func mapView(_ m: MKMapView, regionDidChangeAnimated animated: Bool) { numbersSync(m) }

        private func puckSync(_ m: MKMapView) {
            guard let p = nav.puck else { return }
            let guide = nav.phase == .guide
            let first = shownPuck == nil
            let changed = p != shownPuck || nav.follow != wasFollow || nav.northUp != wasNorth || guide != wasGuide
            guard changed else { return }
            let entering = first || (nav.follow && !wasFollow) || guide != wasGuide || nav.northUp != wasNorth
            shownPuck = p; wasFollow = nav.follow; wasNorth = nav.northUp; wasGuide = guide
            if first { puck.coordinate = p.coordinate; m.addAnnotation(puck) }

            let heading = nav.northUp ? 0 : p.heading
            var cam: MKMapCamera?
            if nav.follow {
                // 速いほど遠くまで見せる
                let far = guide ? 700 + Double(min(nav.speedKmh, 100)) * 14 : 2200
                let pitch: CGFloat = guide && !nav.northUp ? 50 : 0
                // 自分が画面の下寄りに来るように、見る場所を少し前へ
                let a = heading * .pi / 180, d = far * (guide ? 0.16 : 0)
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
            guard key != lineKey else { return }
            lineKey = key
            let old = m.overlays.filter { $0 is RouteLine }
            func add(_ pts: [GeoPoint], main: Bool) {
                guard pts.count > 1 else { return }
                let c = pts.map(\.coordinate)
                let a = RouteLine(coordinates: c, count: c.count); a.main = main; a.casing = true
                let b = RouteLine(coordinates: c, count: c.count); b.main = main
                m.addOverlay(a, level: .aboveRoads)
                m.addOverlay(b, level: .aboveRoads)
            }
            if nav.phase == .choose { for c in nav.choices where c.id != r?.id { add(c.plan.points, main: false) } }
            if let r { add(nav.phase == .guide ? r.plan.ahead(of: nav.guide?.along ?? 0) : r.plan.points, main: true) }
            m.removeOverlays(old)
            if nav.phase == .choose, fresh, let r {
                let c = r.plan.points.map(\.coordinate)
                m.setVisibleMapRect(MKPolyline(coordinates: c, count: c.count).boundingMapRect,
                                    edgePadding: UIEdgeInsets(top: insets.top + 60, left: 50, bottom: insets.bottom + 30, right: 50), animated: true)
            }
        }

        private func pinsSync(_ m: MKMapView, _ results: [Place], _ insets: UIEdgeInsets) {
            let list = nav.target.map { [$0] } ?? results
            let key = list.map(\.id).joined()
            guard key != pinKey else { return }
            pinKey = key
            m.removeAnnotations(pins)
            places = [:]
            pins = list.map { p in
                let a = MKPointAnnotation()
                a.coordinate = p.coordinate
                a.title = p.name
                places[ObjectIdentifier(a)] = p
                return a
            }
            m.addAnnotations(pins)
            if nav.target == nil, !list.isEmpty {
                nav.follow = false
                wasFollow = false
                m.showAnnotations(pins, animated: true)
            } else if let t = nav.target, nav.phase == .choose {
                m.setRegion(MKCoordinateRegion(center: t.coordinate, latitudinalMeters: 1500, longitudinalMeters: 1500), animated: true)
            }
        }

        // MARK: 指で触った時

        @objc func long(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let m = g.view as? MKMapView else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            nav.pickOnMap(m.convert(g.location(in: m), toCoordinateFrom: m))
        }

        func mapView(_ m: MKMapView, regionWillChangeAnimated animated: Bool) {
            let touched = m.subviews.first?.gestureRecognizers?.contains { $0.state == .began || $0.state == .changed || $0.state == .ended } ?? false
            guard touched, nav.follow || nav.phase == .guide else { return }
            Task { @MainActor in self.nav.follow = false }
            back?.cancel()
            guard nav.phase == .guide else { return }
            back = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard !Task.isCancelled, let self, self.nav.phase == .guide else { return }
                self.nav.follow = true
            }
        }

        func mapViewDidChangeVisibleRegion(_ m: MKMapView) {
            guard !nav.follow, let p = shownPuck else { return }
            m.view(for: puck)?.transform = CGAffineTransform(rotationAngle: (p.heading - m.camera.heading) * .pi / 180)
        }

        func mapView(_ m: MKMapView, didSelect v: MKAnnotationView) {
            guard nav.phase == .browse, let a = v.annotation, let p = places[ObjectIdentifier(a)] else { return }
            Task { @MainActor in self.nav.choose(p) }
        }

        func mapView(_ m: MKMapView, viewFor a: MKAnnotation) -> MKAnnotationView? {
            if a is PuckAnnotation {
                let v = MKAnnotationView(annotation: a, reuseIdentifier: "puck")
                v.image = PuckArt.image
                v.displayPriority = .required
                v.zPriority = .max
                v.isEnabled = false
                v.accessibilityLabel = "現在地"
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
