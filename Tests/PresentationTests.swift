import XCTest

final class PresentationTests: XCTestCase {
    private let group = BarSection(name: "Events", policy: .temporarily, duration: 15)
    private var items: [BarItem] {
        [item("first", pid: 1), item("second", pid: 2)]
    }

    private func item(_ id: String, pid: Int32) -> BarItem {
        BarItem(id: id, name: id, processIdentifier: pid, manageable: true, visible: true, sectionID: group.id)
    }

    func testArrivalDoesNotRestartOnRefreshAndUsesIndependentDeadlines() {
        let now = ContinuousClock.now
        var state = Presentation()
        state.observe(items: [], sections: [group], now: now)
        state.observe(items: [items[0]], sections: [group], now: now)
        state.observe(items: items, sections: [group], now: now + .seconds(5))
        XCTAssertEqual(state.nextExpiry, now + .seconds(15))
        state.expire(at: now + .seconds(15))
        XCTAssertEqual(state.hidden(items, sections: [group], revealing: nil, suspended: []), ["first"])
        XCTAssertEqual(state.nextExpiry, now + .seconds(20))
        state.expire(at: now + .seconds(20))
        XCTAssertNil(state.nextExpiry)
        XCTAssertEqual(state.hidden(items, sections: [group], revealing: nil, suspended: []), ["first", "second"])
        XCTAssertTrue(state.hidden(items, sections: [group], revealing: "first", suspended: ["second"]).isEmpty)
    }

    func testSearchOnlyIgnoresToggleRelaunchAndPendingTimersButRevealsOneResult() {
        var state = Presentation()
        var section = group
        state.observe(items: [], sections: [section])
        state.observe(items: items, sections: [section])
        section.policy = .searchOnly
        state.toggle(section, members: items)
        XCTAssertFalse(state.expanded(section))
        XCTAssertEqual(
            state.hidden(items, sections: [section], revealing: nil, suspended: []),
            ["first", "second"]
        )
        state.observe(items: [item("first", pid: 5), items[1]], sections: [section])
        XCTAssertEqual(state.hidden(items, sections: [section], revealing: "first", suspended: []), ["second"])
        XCTAssertEqual(
            state.hidden(items, sections: [section], revealing: nil, suspended: []),
            ["first", "second"]
        )
    }

    func testStartupIsNotANewAppearanceAndRelaunchIs() {
        var state = Presentation()
        var section = group
        section.policy = .whenAppearing
        state.observe(items: items, sections: [section])
        XCTAssertEqual(
            state.hidden(items, sections: [section], revealing: nil, suspended: []),
            ["first", "second"]
        )
        state.observe(items: [item("first", pid: 3), items[1]], sections: [section])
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
