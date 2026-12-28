import SwiftUI

/// 車線1本の矢印。行ける向きを1つの絵にまとめる
private struct LaneArrow: View {
    let ways: [String]
    let good: Bool
    let kind: TurnKind

    var body: some View {
        Canvas { c, size in
            let s = size.width / 28
            c.scaleBy(x: s, y: s)
            let w = ways.filter { $0 != "none" && !$0.isEmpty }
            let list = w.isEmpty ? ["through"] : w
            // 今回使わない向きを先に薄く描いて、使う向きを上に重ねる
            let sorted = list.sorted { !on($0) && on($1) }
            for d in sorted {
                let color = good && on(d) ? Color.white : Color.white.opacity(0.35)
                let (line, head) = path(d)
                c.stroke(line, with: .color(color), style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round))
                c.stroke(head, with: .color(color), style: StrokeStyle(lineWidth: 3.6, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: 34, height: 41)
    }
    private func on(_ d: String) -> Bool { d == "none" || RoadGuide.fits([d], kind) }

    /// 28×34 の中に描く
    private func path(_ d: String) -> (Path, Path) {
        let left = d.contains("left"), right = d.contains("right")
        let m: CGFloat = left ? -1 : 1
        func x(_ v: CGFloat) -> CGFloat { 14 + v * m }
        var p = Path(), h = Path()
        p.move(to: CGPoint(x: 14, y: 31))
        if d == "reverse" {
            p.addLine(to: CGPoint(x: 14, y: 12))
            p.addArc(center: CGPoint(x: 18.5, y: 12), radius: 4.5, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            p.addLine(to: CGPoint(x: 23, y: 19))
            h.addLines([CGPoint(x: 19.5, y: 16.5), CGPoint(x: 23, y: 20), CGPoint(x: 26.5, y: 16.5)])
        } else if d.hasPrefix("slight") || d.hasPrefix("merge") {
            p.addLine(to: CGPoint(x: 14, y: 19))
            p.addLine(to: CGPoint(x: x(9), y: 9))
            h.addLines([CGPoint(x: x(2.5), y: 8), CGPoint(x: x(9.5), y: 8), CGPoint(x: x(9.5), y: 15)])
        } else if left || right {
            p.addLine(to: CGPoint(x: 14, y: 20))
            p.addQuadCurve(to: CGPoint(x: x(10), y: 14), control: CGPoint(x: 14, y: 14))
            h.addLines([CGPoint(x: x(6), y: 9), CGPoint(x: x(11), y: 14), CGPoint(x: x(6), y: 19)])
        } else {
            p.addLine(to: CGPoint(x: 14, y: 4))
            h.addLines([CGPoint(x: 9, y: 9), CGPoint(x: 14, y: 4), CGPoint(x: 19, y: 9)])
        }
        return (p, h)
    }
}

/// 案内の下に出す車線。白い矢印が、走ってよい車線
struct LaneRow: View {
    let lanes: RoadGuide.Lanes
    let kind: TurnKind
    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            ForEach(lanes.lanes.indices, id: \.self) { i in
                if i > 0 { Rectangle().fill(.white.opacity(0.3)).frame(width: 1, height: 34) }
                LaneArrow(ways: lanes.lanes[i], good: lanes.good[i], kind: kind)
                    .padding(.horizontal, lanes.lanes.count > 5 ? 2 : 7).padding(.vertical, 5)
                    .background(lanes.good[i] ? Color.white.opacity(0.16) : .clear)
            }
            Spacer(minLength: 0)
        }
        .background(.black.opacity(0.22))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("左から" + lanes.good.indices.filter { lanes.good[$0] }.map { "\($0 + 1)" }.joined(separator: "、") + "番目の車線を走れます。全部で\(lanes.lanes.count)車線")
    }
}

/// 制限速度のしるし
struct LimitSign: View {
    let limit: Int
    var body: some View {
        Text("\(limit)").font(.system(size: limit > 99 ? 17 : 21, weight: .heavy)).monospacedDigit().foregroundStyle(Color(red: 0.05, green: 0.2, blue: 0.55))
            .frame(width: 46, height: 46)
            .background(.white, in: Circle())
            .overlay(Circle().strokeBorder(Color(red: 0.85, green: 0.1, blue: 0.12), lineWidth: 5))
            .accessibilityLabel("制限速度 \(limit)キロ")
    }
}
