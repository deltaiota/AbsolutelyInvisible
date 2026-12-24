import XCTest

final class PresentationTests: XCTestCase {
    private let group = BarSection(name: "Events", policy: .temporarily, duration: 15)
    private var items: [BarItem] {
        ["first", "second"].map {
            BarItem(id: $0, name: $0, icon: nil, manageable: true, visible: true, sectionID: group.id)
        }
    }

    func testArrivalDoesNotRestartOnRefreshAndUsesIndependentDeadlines() {
        let now = ContinuousClock.now
        var state = Presentation()
        state.observe([:], items: [], sections: [group], now: now)
        state.observe(["first": 1], items: [items[0]], sections: [group], now: now)
        state.observe(["first": 1, "second": 2], items: items, sections: [group], now: now + .seconds(5))
        XCTAssertEqual(state.nextExpiry, now + .seconds(15))
        state.expire(at: now + .seconds(15))
        XCTAssertEqual(state.hidden(items, sections: [group], revealing: nil, suspended: []), ["first"])
        XCTAssertEqual(state.nextExpiry, now + .seconds(20))
        state.expire(at: now + .seconds(20))
        XCTAssertNil(state.nextExpiry)
        XCTAssertEqual(state.hidden(items, sections: [group], revealing: nil, suspended: []), ["first", "second"])
        XCTAssertTrue(state.hidden(items, sections: [group], revealing: "first", suspended: ["second"]).isEmpty)
    }

    func testStartupIsNotANewAppearanceAndRelaunchIs() {
        var state = Presentation()
        var section = group
        section.policy = .whenAppearing
        state.observe(["first": 1, "second": 2], items: items, sections: [section])
        XCTAssertEqual(
            state.hidden(items, sections: [section], revealing: nil, suspended: []),
            ["first", "second"]
        )
        state.observe(["first": 3, "second": 2], items: items, sections: [section])
        XCTAssertEqual(state.hidden(items, sections: [section], revealing: nil, suspended: []), ["second"])
        state.toggle(section, members: items)
        XCTAssertEqual(
            state.hidden(items, sections: [section], revealing: nil, suspended: []),
            ["first", "second"]
        )
        state.toggle(section, members: items)
        XCTAssertTrue(state.hidden(items, sections: [section], revealing: nil, suspended: []).isEmpty)
        XCTAssertNil(state.nextExpiry)
    }
}
