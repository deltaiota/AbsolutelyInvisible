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
        XCTAssertEqual(layout.target(at: CGPoint(x: 160, y: 425), active: active)?.index, 4)
    }

    func testBalancedCapsulesAndTransparentCorners() {
        let layout = SectionPickerLayout(anchor: screen, screen: screen, labelWidths: [])
        XCTAssertTrue(layout.frame.isEmpty)
        let anchor = CGRect(x: 708, y: 870, width: 24, height: 30)
        let nine = SectionPickerLayout(anchor: anchor, screen: screen, labelWidths: Array(repeating: 80, count: 9))
        XCTAssertEqual(nine.indices(in: 0), 0 ..< 5)
        XCTAssertEqual(nine.indices(in: 1), 5 ..< 9)
        let corner = CGPoint(x: nine.frame.minX + nine.restingX(in: 0) + 4, y: nine.frame.maxY - 5)
        XCTAssertNil(nine.target(at: corner, active: nil))
    }

    func testEverySectionReachableEvenOnShortSecondaryDisplay() {
        for display in [screen, CGRect(x: -320, y: -200, width: 320, height: 200)] {
            let anchor = CGRect(x: display.maxX - 22, y: display.maxY, width: 22, height: 30)
            for count in [1, 8, 9, 17, 39, 40, 41, 101, 1000] {
                let layout = SectionPickerLayout(
                    anchor: anchor, screen: display, labelWidths: Array(repeating: 999, count: count)
                )
                XCTAssertTrue(display.contains(layout.frame))
                var found = [Int]()
                for page in 0 ..< layout.pageCount {
                    let arrow = CGPoint(x: layout.frame.midX + 48, y: layout.frame.minY + 16)
                    XCTAssertEqual(layout.pageStep(at: arrow, page: page), page + 1 < layout.pageCount ? 1 : 0)
                    for (slot, row) in layout.visibleRange(page: page).enumerated() {
                        let x = layout.frame.minX + layout.restingX(in: row) + 28
                        let y = layout.frame.maxY - CGFloat(slot) * 48 - 22
                        for offset in 0 ..< layout.indices(in: row).count {
                            let point = CGPoint(x: x + CGFloat(offset) * 48, y: y)
                            if let hit = layout.target(at: point, active: nil, page: page) { found.append(hit.index) }
                        }
                    }
                }
                XCTAssertEqual(found, Array(0 ..< count))
            }
        }
    }

    func testPagingRequiresDwellAndCancelsOnExit() {
        var paging = SectionPickerLayout.Paging()
        XCTAssertFalse(paging.advance(1, at: .zero))
        XCTAssertFalse(paging.advance(0, at: .milliseconds(300)))
        XCTAssertFalse(paging.advance(1, at: .milliseconds(400)))
        XCTAssertTrue(paging.advance(1, at: .milliseconds(750)))
        XCTAssertFalse(paging.advance(1, at: .milliseconds(900)))
        XCTAssertTrue(paging.advance(1, at: .milliseconds(1250)))
        XCTAssertFalse(paging.advance(-1, at: .milliseconds(1300)))
        XCTAssertTrue(paging.advance(-1, at: .milliseconds(1650)))
        XCTAssertEqual(paging.page, 1)
    }

    func testWrappedRowsAndGapsOnSmallDisplay() {
        let display = CGRect(x: -320, y: 0, width: 320, height: 500)
        let layout = SectionPickerLayout(
            anchor: CGRect(x: -172, y: 500, width: 24, height: 30),
            screen: display,
            labelWidths: Array(repeating: 24, count: 6)
        )
        XCTAssertTrue(display.contains(layout.frame))
        XCTAssertEqual(layout.target(at: CGPoint(x: -160, y: 425), active: nil)?.index, 4)
        XCTAssertNil(layout.target(at: CGPoint(x: -160, y: 449), active: nil))
    }
}
