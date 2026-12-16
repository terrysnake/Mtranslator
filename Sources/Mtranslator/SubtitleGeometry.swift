import Foundation

/// Window and hit-test coordinates use AppKit's bottom-left origin.
enum SubtitleGeometry {
    static let minimumSize = CGSize(width: 280, height: 88)
    static let edgeWidth: CGFloat = 10
    static let cornerWidth: CGFloat = 22

    /// Keep the slider and its AppKit hit target clear of the top-left resize corner.
    static func transparencyWidth(before buttonsX: CGFloat) -> CGFloat {
        min(320, max(0, buttonsX - cornerWidth))
    }

    struct Edges: OptionSet {
        let rawValue: Int
        static let left = Self(rawValue: 1)
        static let right = Self(rawValue: 2)
        static let bottom = Self(rawValue: 4)
        static let top = Self(rawValue: 8)
    }

    static func edges(at point: CGPoint, in size: CGSize) -> Edges {
        let x = min(point.x, size.width - point.x)
        let y = min(point.y, size.height - point.y)
        let corner = max(x, y) <= cornerWidth
        var result: Edges = []
        if corner || x <= edgeWidth { result.insert(point.x < size.width / 2 ? .left : .right) }
        if corner || y <= edgeWidth { result.insert(point.y < size.height / 2 ? .bottom : .top) }
        return result
    }

    static func initial(in screen: CGRect) -> CGRect {
        let width = min(820, (screen.width * 0.82).rounded())
        return fitting(CGRect(x: (screen.midX - width / 2).rounded(), y: screen.minY + 52,
                              width: width, height: 144), in: screen)
    }

    static func fitting(_ rect: CGRect, in screen: CGRect) -> CGRect {
        let width = min(screen.width, max(minimumSize.width, rect.width))
        let height = min(screen.height, max(minimumSize.height, rect.height))
        return CGRect(x: min(max(rect.minX, screen.minX), screen.maxX - width),
                      y: min(max(rect.minY, screen.minY), screen.maxY - height),
                      width: width, height: height)
    }

    struct Drag {
        let edges: Edges
        let initialFrame: CGRect
        let start: CGPoint
        let screen: CGRect

        /// Always measure from mouse-down in screen coordinates. Local coordinates
        /// change under the pointer when dragging the left or bottom of the window.
        func frame(at location: CGPoint) -> CGRect {
            let dx = (location.x - start.x).rounded()
            let dy = (location.y - start.y).rounded()
            // A move may cross a display boundary. Fit it to the destination on release.
            if edges.isEmpty { return initialFrame.offsetBy(dx: dx, dy: dy) }

            var left = initialFrame.minX
            var right = initialFrame.maxX
            var bottom = initialFrame.minY
            var top = initialFrame.maxY
            if edges.contains(.left) { left = min(right - minimumSize.width, max(screen.minX, left + dx)) }
            if edges.contains(.right) { right = max(left + minimumSize.width, min(screen.maxX, right + dx)) }
            if edges.contains(.bottom) { bottom = min(top - minimumSize.height, max(screen.minY, bottom + dy)) }
            if edges.contains(.top) { top = max(bottom + minimumSize.height, min(screen.maxY, top + dy)) }
            return CGRect(x: left, y: bottom, width: right - left, height: top - bottom)
        }
    }
}
