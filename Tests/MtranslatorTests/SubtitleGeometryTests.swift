import XCTest
@testable import Mtranslator

final class SubtitleGeometryTests: XCTestCase {
    typealias Layout = SubtitleGeometry
    typealias Edges = Layout.Edges

    private let screen = CGRect(x: 0, y: 32, width: 1400, height: 900)
    private let box = CGRect(x: 180, y: 160, width: 740, height: 185)

    func testTransparencyControlsReserveTheResizeCornerAndLeaveRoomToDrag() {
        let buttonsX = Layout.minimumSize.width - Layout.cornerWidth - 116
        let compact = Layout.transparencyWidth(before: buttonsX)
        XCTAssertGreaterThan(compact, 0)
        XCTAssertEqual(buttonsX - compact, Layout.cornerWidth)
        XCTAssertLessThan(Layout.transparencyWidth(before: 680), 680 - Layout.cornerWidth)
        XCTAssertEqual(Layout.transparencyWidth(before: 0), 0)
    }

    func testHitTargetsIncludeWholeGripAndAllEightDirections() {
        let size = box.size
        let samples: [(CGFloat, CGFloat, Edges)] = [
            (370, 160, []), (240, 60, []), (15, 42, []),
            (9, 110, .left), (732, 145, .right), (130, 7, .bottom), (103, 176, .top),
            (18, 14, [.left, .bottom]), (725, 16, [.right, .bottom]),
            (19, 171, [.left, .top]), (730, 169, [.right, .top])
        ]
        for (x, y, expected) in samples {
            XCTAssertEqual(Layout.edges(at: CGPoint(x: x, y: y), in: size), expected, "\(x), \(y)")
        }
    }

    func testMovementDoesNotAccumulateLocalFrameChanges() {
        let down = CGPoint(x: 410, y: 320)
        let drag = Layout.Drag(edges: [], initialFrame: box, start: down, screen: screen)
        XCTAssertEqual(drag.frame(at: CGPoint(x: 540, y: 390)), box.offsetBy(dx: 130, dy: 70))
        XCTAssertEqual(drag.frame(at: CGPoint(x: 430, y: 309)), box.offsetBy(dx: 20, dy: -11))
        XCTAssertEqual(drag.frame(at: down), box)
    }

    func testResizingKeepsOppositeEdgesFixed() {
        let all: [Edges] = [.left, .right, .top, .bottom, [.top, .left], [.top, .right],
                            [.bottom, .left], [.bottom, .right]]
        for edges in all {
            let drag = Layout.Drag(edges: edges, initialFrame: box, start: .zero, screen: screen)
            for delta in [CGPoint(x: 44, y: 30), CGPoint(x: -65, y: -48)] {
                let result = drag.frame(at: delta)
                XCTAssertEqual(result.minX, box.minX + (edges.contains(.left) ? delta.x : 0))
                XCTAssertEqual(result.maxX, box.maxX + (edges.contains(.right) ? delta.x : 0))
                XCTAssertEqual(result.minY, box.minY + (edges.contains(.bottom) ? delta.y : 0))
                XCTAssertEqual(result.maxY, box.maxY + (edges.contains(.top) ? delta.y : 0))
            }
        }
    }

    func testMinimumSizeAndDisplayLimitsDoNotFlipOrDisplaceOppositeCorner() {
        let bottomLeft = Layout.Drag(edges: [.bottom, .left], initialFrame: box, start: .zero, screen: screen)
        let small = bottomLeft.frame(at: CGPoint(x: 1800, y: 1800))
        XCTAssertEqual(small.size, Layout.minimumSize)
        XCTAssertEqual(small.maxX, box.maxX)
        XCTAssertEqual(small.maxY, box.maxY)
        XCTAssertEqual(bottomLeft.frame(at: CGPoint(x: -2000, y: -2000)).origin, screen.origin)

        let topRight = Layout.Drag(edges: [.top, .right], initialFrame: box, start: .zero, screen: screen)
        let expanded = topRight.frame(at: CGPoint(x: 1700, y: 1700))
        XCTAssertEqual(expanded.maxX, screen.maxX)
        XCTAssertEqual(expanded.maxY, screen.maxY)
        XCTAssertEqual(expanded.origin, box.origin)
        XCTAssertEqual(topRight.frame(at: CGPoint(x: -1700, y: -1700)).size, Layout.minimumSize)
    }

    func testDisplayChangeAndResetUseDestinationDisplayCoordinates() {
        let other = CGRect(x: -1280, y: -120, width: 1280, height: 752)
        let original = Layout.initial(in: other)
        XCTAssertTrue(other.contains(original))
        XCTAssertEqual(original.midX, other.midX, accuracy: 0.5)
        XCTAssertLessThan(original.midY, other.midY)
        XCTAssertEqual(Layout.fitting(original, in: other), original)
        XCTAssertTrue(screen.contains(Layout.fitting(original, in: screen)))
        let oversized = CGRect(x: -1450, y: -160, width: 2048, height: 1152)
        XCTAssertEqual(Layout.fitting(oversized, in: other), other)
    }
}
