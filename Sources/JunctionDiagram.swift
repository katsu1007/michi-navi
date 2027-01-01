import SwiftUI

struct JunctionDiagram: View {
    let plan: RoutePlan
    let update: GuidanceTracker.Update
    let roads: Roads?
    let lanes: RoadGuide.Lanes?
    @State private var branches: [[GeoPoint]] = []

    var body: some View {
        Canvas { context, size in
            guard let scene = JunctionScene(plan: plan, update: update, branches: branches, lanes: lanes) else { return }
            context.scaleBy(x: size.width / 360, y: size.height / 210)
            for face in scene.faces {
                var path = Path()
                path.addLines(face.points)
                path.closeSubpath()
                let rgb = Int(face.color, radix: 16) ?? 0
                let color = Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                                  blue: Double(rgb & 255) / 255)
                context.fill(path, with: .color(color))
                context.stroke(path, with: .color(color), lineWidth: 0.6)
            }
            if let hint = scene.approachHint, scene.signs.isEmpty {
                let panel = Path(roundedRect: CGRect(x: 53, y: 6, width: 254, height: 50), cornerRadius: 14)
                context.fill(panel, with: .color(.black.opacity(0.82)))
                let text = Text(hint).font(.system(size: 30, weight: .bold)).foregroundColor(.white)
                context.draw(text, at: CGPoint(x: 180, y: 31))
            }
            for sign in scene.signs {
                let bounds = CGRect(x: sign.x - 81, y: 12, width: 162, height: 36)
                let panel = Path(roundedRect: bounds, cornerRadius: 4)
                context.fill(panel, with: .color(Color(red: 0.08, green: 0.38, blue: 0.67)))
                context.stroke(panel, with: .color(.white), lineWidth: 1.3)
                context.draw(Text(sign.text).font(.system(size: 16, weight: .bold)).foregroundColor(.white),
                             at: CGPoint(x: sign.x, y: 30))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .task(id: roads.map { ObjectIdentifier($0) }) {
            guard let roads else { branches = []; return }
            let corner = JunctionScene.corner(plan: plan, turn: update.next)
            let route = plan
            let result = await Task.detached {
                JunctionScene.branches(plan: route, corner: corner, roads: roads)
            }.value
            if !Task.isCancelled { branches = result }
        }
    }
}
