import Foundation

/// Coordinates within the safe area. Keep the middle of the map clear for tracking.
struct DriveLayout {
    let wide: Bool
    let turn, details, arrival, tools, menu, speed, weather: CGRect
    let previewWidth: CGFloat
    let mapLeft, mapTop, mapBottom: CGFloat

    init(_ size: CGSize) {
        let w = size.width, h = size.height
        wide = w > h
        let x: CGFloat = 10
        let column = wide ? min(360, floor(w * 0.455)) : w - 2*x
        previewWidth = min(164, floor(column * 0.435))
        let header = min(114, floor(previewWidth * 0.58) + 18)
        turn = CGRect(x: x, y: 6, width: column, height: header)
        let railWidth: CGFloat = 46
        let railHeight: CGFloat = 196
        let bottom = h - 8
        menu = CGRect(x: wide ? w - 242 : x, y: bottom - 48, width: wide ? 232 : column, height: 48)
        arrival = CGRect(x: x, y: (wide ? bottom : menu.minY - 8) - 64, width: column, height: 64)
        tools = CGRect(x: w - x - railWidth, y: wide ? 6 : arrival.minY - 10 - railHeight,
                       width: railWidth, height: railHeight)
        speed = CGRect(x: x, y: arrival.minY - 62, width: 108, height: 54)
        weather = CGRect(x: wide ? tools.minX - 118 : x, y: wide ? 6 : speed.minY - 76, width: 110, height: 70)
        let limit = wide ? speed.minY : min(weather.minY, tools.minY)
        details = CGRect(x: x, y: turn.maxY + 4, width: column,
                         height: max(0, min(145, limit - turn.maxY - 10)))
        mapLeft = wide ? turn.maxX - 54 : 8
        mapTop = wide ? 8 : turn.maxY
        mapBottom = wide ? 64 : h - arrival.minY
    }
}
