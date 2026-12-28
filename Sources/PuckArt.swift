import UIKit

/// 地図に出す自分のしるし。どれも上から見た形で、上が前
enum PuckArt {
    static let all: [(id: String, name: String)] = [("car", "車"), ("truck", "軽トラ"), ("dog", "犬"), ("arrow", "矢印")]
    private static var cache: [String: UIImage] = [:]

    static func image(_ id: String) -> UIImage {
        if let i = cache[id] { return i }
        let i = UIGraphicsImageRenderer(size: CGSize(width: 48, height: 68)).image { c in draw(id, c.cgContext) }
        cache[id] = i
        return i
    }

    private static func rgb(_ h: Int) -> UIColor {
        UIColor(red: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
    private static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ k: CGFloat, _ color: Int) {
        rgb(color).setFill()
        UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: k).fill()
    }
    private static func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: Int) {
        rgb(color).setFill()
        UIBezierPath(ovalIn: CGRect(x: x, y: y, width: w, height: h)).fill()
    }

    private static func draw(_ id: String, _ g: CGContext) {
        // 白い縁と影は、全体を1つの形として付ける
        g.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        g.beginTransparencyLayer(auxiliaryInfo: nil)
        switch id {
        case "truck":
            box(8, 4, 32, 60, 7, 0xFFFFFF)
            box(10, 6, 28, 21, 5, 0xE9EEF2)      // 運転席
            box(12.5, 10, 23, 8, 3, 0x1B2B3A)
            box(12, 6.5, 6, 3, 1.5, 0xFFE9A8); box(30, 6.5, 6, 3, 1.5, 0xFFE9A8)
            box(10, 29, 28, 33, 2, 0x9AA7B2)     // 荷台
            box(12.5, 31.5, 23, 28, 1, 0x5F6E7B)
            for i in 0..<4 { box(12.5, 36 + CGFloat(i) * 6, 23, 1.2, 0, 0x7B8995) }
        case "dog":
            let line = 0x4A2F1D, fur = 0xD9914A, pale = 0xF6E3C3
            box(21, 52, 6, 15, 3, line); box(22.3, 53, 3.4, 12.5, 1.7, pale)          // しっぽ
            for (x, y) in [(9.0, 27.0), (31, 27), (9, 47), (31, 47)] as [(CGFloat, CGFloat)] { oval(x, y, 8, 11, line); oval(x + 1.4, y + 1.4, 5.2, 8.2, pale) }
            box(12, 24, 24, 34, 12, line); box(13.6, 25.6, 20.8, 30.8, 10.4, fur)     // 胴
            box(20.5, 30, 7, 22, 3.5, 0xC27A36)
            oval(11.5, 6, 25, 24, line); oval(13.1, 7.6, 21.8, 20.8, fur)             // 頭
            oval(9, 12, 8, 14, line); oval(31, 12, 8, 14, line)                       // 耳
            oval(10.4, 13.4, 5.2, 11.2, 0x8A5528); oval(32.4, 13.4, 5.2, 11.2, 0x8A5528)
            box(18, 1.5, 12, 15, 6, line); box(19.5, 3, 9, 12, 4.5, pale)             // 鼻先
            oval(21, 2, 6, 4.5, line)
            box(14.5, 25.5, 19, 4, 2, 0xD8433B)                                        // 首輪
        case "arrow":
            let p = UIBezierPath()
            p.move(to: CGPoint(x: 24, y: 9)); p.addLine(to: CGPoint(x: 43, y: 57)); p.addLine(to: CGPoint(x: 24, y: 47)); p.addLine(to: CGPoint(x: 5, y: 57)); p.close()
            p.lineJoinStyle = .round; p.lineWidth = 7
            UIColor.white.setStroke(); p.stroke()
            rgb(0x1E78F0).setFill(); p.fill()
        default:
            box(9, 6, 30, 56, 11, 0xFFFFFF)
            box(11.5, 8.5, 25, 51, 9, 0xF27329)
            box(14, 21, 20, 10, 4, 0x1A2B3D); box(15, 47, 18, 6, 3, 0x1A2B3D)
            box(13.5, 10.5, 6, 4, 2, 0xFFF2B3); box(28.5, 10.5, 6, 4, 2, 0xFFF2B3)
        }
        g.endTransparencyLayer()
    }
}
