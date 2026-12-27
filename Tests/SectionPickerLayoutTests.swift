import CoreGraphics
import XCTest

final class SectionPickerLayoutTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 870)
    private let widths: [CGFloat] = [24, 400, 24]

    func testSlideKeepsExpandedTargetUntilCrossingItsEdge() throws {
        let layout = SectionPickerLayout(
            anchor: CGRect(x: 708, y: 870, width: 24, height: 30),
            screen: screen,
            labelWidths: widths
        )
        let middle = CGPoint(x: 720, y: 843)
        let active = try XCTUnwrap(layout.target(at: middle, active: nil))
        XCTAssertEqual(active.index, 1)
        XCTAssertEqual(layout.target(at: CGPoint(x: 770, y: 843), active: active), active)
        let right = try XCTUnwrap(layout.target(at: CGPoint(x: 790, y: 843), active: active))
        XCTAssertEqual(right.index, 2)
        XCTAssertNil(layout.target(at: CGPoint(x: 720, y: 810), active: right))
        XCTAssertNil(layout.target(at: CGPoint(x: 720, y: 879), active: right))
    }

    func testNoSelectionJumpsWhenSwitchingLabelWidthsAtDisplayEdges() throws {
        for display in [screen, screen.offsetBy(dx: -1440, dy: 500), screen.offsetBy(dx: 1440, dy: -870)] {
            for edge in [display.minX, display.maxX - 24] {
                let anchor = CGRect(x: edge, y: display.maxY, width: 24, height: 30)
                let layout = SectionPickerLayout(anchor: anchor, screen: display, labelWidths: widths)
                XCTAssertTrue(display.contains(layout.frame))
                XCTAssertLessThan(layout.frame.width, 260)
                let midY = layout.frame.midY
                let start = layout.frame.minX + layout.restingX(in: 0) + 76
                let middle = try XCTUnwrap(layout.target(at: CGPoint(x: start, y: midY), active: nil))
                for (offset, expected) in [(8, 0), (224, 2)] {
                    let point = CGPoint(x: layout.frame.minX + CGFloat(offset), y: midY)
                    let next = try XCTUnwrap(layout.target(at: point, active: middle))
                    XCTAssertEqual(next.index, expected)
                    XCTAssertEqual(layout.target(at: point, active: next), next)
                }
            }
        }
    }

    func testVerticalDriftKeepsSelectionButCannotStartInPaddingOrCrossGaps() throws {
        let layout = SectionPickerLayout(
            anchor: CGRect(x: 148, y: 500, width: 24, height: 30),
            screen: CGRect(x: 0, y: 0, width: 320, height: 500),
            labelWidths: Array(repeating: 24, count: 6)
        )
        let active = try XCTUnwrap(layout.target(at: CGPoint(x: 160, y: 473), active: nil))
        for vertical in [493, 453] {
            let point = CGPoint(x: 160, y: vertical)
            XCTAssertNil(layout.target(at: point, active: nil))
            XCTAssertEqual(layout.target(at: point, active: active), active)
        }
        XCTAssertNil(layout.target(at: CGPoint(x: 160, y: 449), active: active))
        XCTAssertNil(layout.target(at: CGPoint(x: 160, y: 445), active: active))
        XCTAssertEqual(layout.target(at: CGPoint(x: 160, y: 425), active: active)?.index, 5)
    }

    func testWrappedRowsAndGapsOnSmallDisplay() {
        let display = CGRect(x: -320, y: 0, width: 320, height: 500)
        let layout = SectionPickerLayout(
            anchor: CGRect(x: -172, y: 500, width: 24, height: 30),
            screen: display,
            labelWidths: Array(repeating: 24, count: 6)
        )
        XCTAssertTrue(display.contains(layout.frame))
        XCTAssertEqual(layout.target(at: CGPoint(x: -160, y: 425), active: nil)?.index, 5)
        XCTAssertNil(layout.target(at: CGPoint(x: -160, y: 449), active: nil))
    }
}
