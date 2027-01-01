import MapKit
import SwiftUI

/// 曲がり角を中央、進入方向を上にして、手前75mと出口40mを描く。
struct JunctionDiagram: View {
    private let route: [CGPoint]

    private let center: CLLocationCoordinate2D
    private let heading: Double
    private let coordinates: [CLLocationCoordinate2D]
    private let exitAngle: Double
    let useMap: Bool
    let roads: Roads?
    let current: GeoPoint?
    @State private var nearby: [[CGPoint]] = []

    init?(plan: RoutePlan, corner: Double, useMap: Bool, roads: Roads?, current: GeoPoint?) {
        self.roads = roads
        self.current = current
        guard let index = plan.cum.firstIndex(of: corner),
              index > 0, index + 1 < plan.points.count else { return nil }
        let center = plan.points[index]
        func arm(_ step: Int) -> [GeoPoint] {
            let reach: Double = step < 0 ? 75 : 40
            var points = [center]
            var i = index
            while plan.points.indices.contains(i + step) {
                let j = i + step
                let a = plan.points[i], b = plan.points[j]
                let distance = abs(plan.cum[j] - corner)
                if distance >= reach {
                    let fraction = (reach - abs(plan.cum[i] - corner)) / abs(plan.cum[j] - plan.cum[i])
                    points.append(GeoPoint(lat: a.lat + fraction * (b.lat - a.lat),
                                           lon: a.lon + fraction * (b.lon - a.lon)))
                    break
                }
                points.append(b)
                i = j
            }
            return points
        }
        let approach = arm(-1), exit = arm(1)
        guard let start = approach.last, start.distance(to: center) > 1 else { return nil }
        self.useMap = useMap
        self.center = center.coordinate
        let bearing = start.bearing(to: center)
        heading = bearing
        let localRoute = Array(approach.reversed()) + exit.dropFirst()
        coordinates = localRoute.map { $0.coordinate }
        guard let tip = exit.last, let tail = exit.dropLast().last(where: { $0.distance(to: tip) > 1 }) else { return nil }
        exitAngle = tail.bearing(to: tip) - bearing
        let angle = bearing * .pi / 180
        route = localRoute.map {
            let p = center.offset(to: $0)
            return CGPoint(x: p.x * cos(angle) - p.y * sin(angle),
                           y: -p.x * sin(angle) - p.y * cos(angle))
        }
    }

    var body: some View {
        Group {
            if useMap, let tip = coordinates.last {
                Map(initialPosition: .camera(MapCamera(centerCoordinate: center, distance: 265,
                                                       heading: heading, pitch: 45)), interactionModes: []) {
                    if let current {
                        Annotation("", coordinate: current.coordinate) {
                            Circle().fill(.blue).overlay(Circle().strokeBorder(.white, lineWidth: 2)).frame(width: 10, height: 10)
                        }
                    }
                    MapPolyline(coordinates: coordinates)
                        .stroke(.black.opacity(0.8), lineWidth: 8)
                    MapPolyline(coordinates: coordinates)
                        .stroke(.mint, lineWidth: 5)
                    Annotation("", coordinate: tip) {
                        Image(systemName: "location.north.fill")
                            .font(.caption.bold()).foregroundStyle(.white)
                            .rotationEffect(.degrees(exitAngle)).shadow(radius: 2)
                    }
                }
                .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                .mapControls {}
                .allowsHitTesting(false)
            } else {
                schematic.task(id: roads.map { ObjectIdentifier($0) }) {
                    guard let roads else { nearby = []; return }
                    let origin = GeoPoint(center)
                    let radians = heading * .pi / 180
                    let shapes = await Task.detached(priority: .userInitiated) {
                        roads.near(origin, within: 120).map { hit in
                            roads.shape(hit.line).map { point in
                                let p = origin.offset(to: point)
                                return CGPoint(x: p.x * cos(radians) - p.y * sin(radians),
                                               y: -p.x * sin(radians) - p.y * cos(radians))
                            }
                        }
                    }.value
                    if !Task.isCancelled { nearby = shapes }
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var schematic: some View {
        Canvas { context, size in
            let scale = min(size.width / 115, size.height / 130)
            func screen(_ p: CGPoint) -> CGPoint {
                CGPoint(x: size.width / 2 + p.x * scale, y: size.height * 0.36 + p.y * scale)
            }
            for road in nearby {
                var path = Path()
                path.addLines(road.map(screen))
                context.stroke(path, with: .color(.white.opacity(0.33)), lineWidth: 4)
            }
            let points = route.map(screen)
            var line = Path()
            line.addLines(points)
            context.stroke(line, with: .color(.white.opacity(0.25)),
                           style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
            context.stroke(line, with: .color(.mint),
                           style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            if let current {
                let p = GeoPoint(center).offset(to: current)
                let a = heading * .pi / 180
                let dot = screen(CGPoint(x: p.x * cos(a) - p.y * sin(a), y: -p.x * sin(a) - p.y * cos(a)))
                context.fill(Path(ellipseIn: CGRect(x: dot.x - 4, y: dot.y - 4, width: 8, height: 8)), with: .color(.white))
            }
            guard let tip = points.last,
                  let tail = points.dropLast().last(where: { hypot(tip.x - $0.x, tip.y - $0.y) > 3 }) else { return }
            let angle = atan2(tip.y - tail.y, tip.x - tail.x)
            var arrow = Path()
            arrow.move(to: tip)
            for side in [-1.0, 1.0] {
                arrow.addLine(to: CGPoint(x: tip.x - 10 * cos(angle + side * 0.55),
                                          y: tip.y - 10 * sin(angle + side * 0.55)))
            }
            arrow.closeSubpath()
            context.fill(arrow, with: .color(.white))
        }
        .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }
}
