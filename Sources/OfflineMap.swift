import MapKit
import Network

/// 電波があるかどうか
final class Link: ObservableObject {
    @Published private(set) var online = true
    private let monitor = NWPathMonitor()
    init() {
        monitor.pathUpdateHandler = { [weak self] p in
            let ok = p.status == .satisfied
            DispatchQueue.main.async { if self?.online != ok { self?.online = ok } }
        }
        monitor.start(queue: DispatchQueue(label: "link"))
    }
}

/// 自前の地図。Apple の地図の代わりに、マスごとの絵を作って敷く
final class OfflineOverlay: MKTileOverlay {
    let dark: Bool
    private let painter: MapPainter
    private let cache = NSCache<NSString, NSData>()
    private let work = OperationQueue()

    init(_ m: MapData, _ r: Roads, dark: Bool) {
        self.dark = dark
        painter = MapPainter(map: m, roads: r, c: dark ? .dark : .light)
        super.init(urlTemplate: nil)
        canReplaceMapContent = true
        #if DEBUG
        if (ProcessInfo.processInfo.environment["DEMO_TILE"] ?? "").contains("c") { canReplaceMapContent = false }
        #endif
        tileSize = CGSize(width: 512, height: 512)
        minimumZ = 2
        maximumZ = 19
        cache.countLimit = 150
        work.maxConcurrentOperationCount = 3
        work.qualityOfService = .userInitiated
    }

    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        let key = "\(path.z)/\(path.x)/\(path.y)/\(path.contentScaleFactor)" as NSString
        if let d = cache.object(forKey: key) { result(d as Data, nil); return }
        work.addOperation { [self] in
            #if DEBUG
            let t = Date()
            #endif
            let d = painter.tile(path, 512)
            #if DEBUG
            DispatchQueue.main.async { DebugLog.tile("\(key) \(d.count / 1000)KB \(Int(Date().timeIntervalSince(t) * 1000))ms", d) }
            #endif
            cache.setObject(d as NSData, forKey: key)
            result(d, nil)
        }
    }
}

struct MapPainter {
    let map: MapData, roads: Roads, c: Palette

    func tile(_ p: MKTileOverlayPath, _ size: Double) -> Data {
        let side = MKMapSize.world.width / pow(2, Double(p.z))
        let rect = MKMapRect(x: Double(p.x) * side, y: Double(p.y) * side, width: side, height: side)
        let f = UIGraphicsImageRendererFormat()
        f.scale = min(2, p.contentScaleFactor)
        f.opaque = true
        // データの外は、地面の色だけ
        let a = MKMapPoint(CLLocationCoordinate2D(latitude: 35.6, longitude: 136.5)), b = MKMapPoint(CLLocationCoordinate2D(latitude: 34.4, longitude: 138))
        let inside = rect.intersects(MKMapRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y))
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: f).pngData {
            guard inside else { $0.cgContext.setFillColor(c.land); $0.cgContext.fill(CGRect(x: 0, y: 0, width: size, height: size)); return }
            paint($0.cgContext, rect, size / side, size)
        }
    }

    struct Palette {
        var land, water, park, wood, farm, building, edge, school, lot, sand, rail, casing, small, main, big, high, highCase: CGColor
        private static func h(_ v: Int) -> CGColor { CGColor(red: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1) }
        static let light = Palette(land: h(0xF4F1EA), water: h(0xA9D3EC), park: h(0xCDE6BE), wood: h(0xBFDDB2), farm: h(0xEAEFD8), building: h(0xE0DACE), edge: h(0xC6BEAF),
                                   school: h(0xEFE6D2), lot: h(0xE8E8EC), sand: h(0xF3E6BF), rail: h(0x8C8C94), casing: h(0xC9C4B8), small: h(0xFFFFFF), main: h(0xFFF0B8),
                                   big: h(0xFFD98A), high: h(0x8FB8E8), highCase: h(0x4F7FB8))
        static let dark = Palette(land: h(0x23262B), water: h(0x17344A), park: h(0x26382A), wood: h(0x223326), farm: h(0x272C28), building: h(0x32363D), edge: h(0x454B54),
                                  school: h(0x322F2A), lot: h(0x2C2F36), sand: h(0x3A362A), rail: h(0x7A7E88), casing: h(0x17191D), small: h(0x4A505A), main: h(0x6A6450),
                                  big: h(0x85744A), high: h(0x3F6FA8), highCase: h(0x1F3A5C))
    }

    /// 道の太さ（画面の pt）。拡大するほど太く
    private static func width(_ k: Int, _ z: Double) -> Double {
        let at16 = [11.0, 10, 9.5, 8.5, 7, 4.6, 4.2, 2.6][k]
        return max(k < 4 ? 1.6 : 0.7, at16 * pow(1.55, z - 16))
    }

    /// scale＝地図の目盛り1つが画面の何 pt か
    private func paint(_ g: CGContext, _ r: MKMapRect, _ scale: Double, _ size: Double) {
        let z = 20 + log2(scale)
        func at(_ p: GeoPoint) -> CGPoint { let m = MKMapPoint(p.coordinate); return CGPoint(x: (m.x - r.minX) * scale, y: (m.y - r.minY) * scale) }
        let near = z >= 13.5
        // 太い道がとなりのマスで切れないように、少し広く読む
        let e = r.insetBy(dx: -24 / scale, dy: -24 / scale)
        let a = MKMapPoint(x: e.minX, y: e.maxY).coordinate, b = MKMapPoint(x: e.maxX, y: e.minY).coordinate
        g.setFillColor(c.land)
        g.fill(CGRect(x: 0, y: 0, width: size, height: size))
        g.setLineCap(.round); g.setLineJoin(.round)

        var areas: [Int: CGMutablePath] = [:], holed: [Int: [CGPath]] = [:], lines: [Int: CGMutablePath] = [:]
        map.shapes(south: a.latitude, west: a.longitude, north: b.latitude, east: b.longitude, near: near, want: { k in
            k == 5 ? z >= 14.5 : k == 7 ? z >= 15 : k == 21 ? z >= 14.5 : k == 34 ? z >= 11 : k == 33 ? z >= 9.5 : true
        }) { k, rings in
            if k < 20 {
                // 穴のある形は1つずつ塗る。まとめて塗ると、マスをまたいで2回入っている形が消える
                let p = rings.count > 1 ? CGMutablePath() : areas[k] ?? CGMutablePath()
                for q in rings {
                    var s = q.map(at)
                    // 回る向きをそろえる。逆向きの形が重なると、そこだけ塗られなくなる
                    if rings.count == 1, k != 5 {
                        var area = 0.0
                        for i in s.indices { let u = s[i], v = s[(i + 1) % s.count]; area += u.x * v.y - v.x * u.y }
                        if area < 0 { s.reverse() }
                    }
                    p.addLines(between: s); p.closeSubpath()
                }
                if rings.count > 1 { holed[k, default: []].append(p) } else { areas[k] = p }
            } else {
                let p = lines[k] ?? CGMutablePath(); lines[k] = p
                for q in rings { p.addLines(between: q.map(at)) }
            }
        }
        func fill(_ k: Int, _ col: CGColor) {
            g.setFillColor(col)
            if let p = areas[k] { g.addPath(p); g.fillPath(using: .winding) }
            for p in holed[k] ?? [] { g.addPath(p); g.fillPath(using: .evenOdd) }
        }
        func stroke(_ p: CGPath?, _ col: CGColor, _ w: Double) { guard let p else { return }; g.addPath(p); g.setStrokeColor(col); g.setLineWidth(w); g.strokePath() }
        fill(4, c.farm); fill(8, c.sand); fill(3, c.wood); fill(2, c.park); fill(6, c.school); fill(7, c.lot); fill(1, c.water)
        stroke(lines[21], c.water, max(0.8, pow(1.5, z - 15)))
        stroke(lines[20], c.water, max(1.2, 2.5 * pow(1.4, z - 14)))
        fill(5, c.building)
        if z >= 16 { stroke(areas[5], c.edge, 0.7); for p in holed[5] ?? [] { stroke(p, c.edge, 0.7) } }
        g.setLineDash(phase: 0, lengths: [5, 4])
        stroke(lines[23], c.rail, 1.2)
        g.setLineDash(phase: 0, lengths: [])

        if near { roadsNear(g, z, a, b, at) } else {
            for k in [34, 33, 32, 31, 30] { stroke(lines[k], k == 30 ? c.highCase : c.casing, Self.width(k - 30, max(z, 12)) * 0.62 + 1.2) }
            for (k, col) in [(34, c.small), (33, c.main), (32, c.main), (31, c.big), (30, c.high)] { stroke(lines[k], col, Self.width(k - 30, max(z, 12)) * 0.62) }
        }
        // 線路は、白黒のしま
        stroke(lines[22], c.rail, max(1.6, min(4, z - 11)))
        if z >= 14 {
            g.setLineCap(.butt); g.setLineDash(phase: 0, lengths: [7, 7])
            stroke(lines[22], c.small, max(1, min(2.4, z - 13)))
            g.setLineDash(phase: 0, lengths: [])
        }
    }

    private func roadsNear(_ g: CGContext, _ z: Double, _ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D, _ at: (GeoPoint) -> CGPoint) {
        // 地面の道と、橋・高架を分けて、高架を上に描く
        let low = (0..<8).map { _ in CGMutablePath() }, high = (0..<8).map { _ in CGMutablePath() }, under = CGMutablePath()
        for i in roads.inside(south: a.latitude, west: a.longitude, north: b.latitude, east: b.longitude) {
            let d = i << 1, k = roads.kind(d), f = roads.flags(d)
            if k == 7, z < 15 { continue }
            if k == 6 || k == 5, z < 14 { continue }
            let q = roads.shape(d).map(at)
            if f & 32 != 0 { under.addLines(between: q) } else if f & 64 != 0 { high[k].addLines(between: q) } else { low[k].addLines(between: q) }
        }
        g.setLineDash(phase: 0, lengths: [6, 5]); g.addPath(under); g.setStrokeColor(c.casing); g.setLineWidth(3); g.strokePath()
        g.setLineDash(phase: 0, lengths: [])
        let order = [7, 6, 5, 4, 3, 2, 1, 0], col = [c.high, c.big, c.main, c.main, c.small, c.small, c.small, c.small]
        for set in [low, high] {
            for k in order { g.addPath(set[k]); g.setStrokeColor(k == 0 ? c.highCase : c.casing); g.setLineWidth((Self.width(k, z) + (z >= 15 ? 1.6 : 1))); g.strokePath() }
            for k in order { g.addPath(set[k]); g.setStrokeColor(col[k]); g.setLineWidth(Self.width(k, z)); g.strokePath() }
        }
    }
}

final class LabelAnnotation: NSObject, MKAnnotation {
    let label: MapData.Label
    var coordinate: CLLocationCoordinate2D { label.at.coordinate }
    init(_ l: MapData.Label) { label = l }
}

/// 自前の地図の名前。地図を回しても字は立ったまま。重なる時は大きい物を残す
final class LabelView: MKAnnotationView {
    private let text = UILabel(), icon = UIImageView()
    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        text.numberOfLines = 2; text.textAlignment = .center
        text.layer.shadowOpacity = 1; text.layer.shadowRadius = 1.5; text.layer.shadowOffset = .zero
        icon.contentMode = .scaleAspectFit
        addSubview(icon); addSubview(text)
        isEnabled = false
        collisionMode = .rectangle
        zPriority = .min
    }
    required init?(coder: NSCoder) { fatalError() }

    static func icon(_ k: Int) -> (String, UIColor)? {
        switch k {
        case 4: ("tram.fill", .systemIndigo)
        case 6: ("cart.fill", .systemOrange)
        case 7: ("fuelpump.fill", .systemBlue)
        case 8: ("cross.fill", .systemRed)
        case 9: ("graduationcap.fill", .systemBrown)
        case 10: ("tree.fill", .systemGreen)
        case 11: ("building.columns.fill", .systemBrown)
        case 12: ("bag.fill", .systemOrange)
        case 13: ("fork.knife", .systemOrange)
        case 14: ("building.2.fill", .systemGray)
        case 15: ("cup.and.saucer.fill", .systemTeal)
        case 16: ("parkingsign", .systemBlue)
        case 17: ("mappin", .systemPurple)
        default: nil
        }
    }
    func show(_ l: MapData.Label) {
        let i = Self.icon(l.kind)
        text.text = l.name
        text.font = .systemFont(ofSize: [19, 17, 14, 12, 13, 11][min(l.kind, 5)], weight: l.kind < 2 || l.kind == 4 ? .bold : .medium)
        text.textColor = i?.1 ?? (l.kind == 5 ? .secondaryLabel : .label)
        text.layer.shadowColor = UIColor.systemBackground.resolvedColor(with: traitCollection).cgColor
        icon.image = i.map { UIImage(systemName: $0.0)! }
        icon.tintColor = i?.1
        let s = text.sizeThatFits(CGSize(width: 110, height: 60)), top: CGFloat = i == nil ? 0 : 17
        frame.size = CGSize(width: max(18, s.width + 4), height: s.height + top)
        icon.frame = CGRect(x: frame.width / 2 - 8, y: 0, width: 16, height: 16)
        text.frame = CGRect(x: 0, y: top, width: frame.width, height: s.height)
        displayPriority = MKFeatureDisplayPriority(rawValue: Float(max(100, 900 - l.zoom * 40 - l.kind)))
        accessibilityLabel = l.name
    }
}
