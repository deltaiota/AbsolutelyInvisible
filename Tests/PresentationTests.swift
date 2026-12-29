import XCTest

final class PresentationTests: XCTestCase {
    private let group = BarSection(name: "Events", policy: .temporarily, duration: 15)
    private var items: [BarItem] {
        [item("first", pid: 1), item("second", pid: 2)]
    }

    private func item(_ id: String, pid: Int32) -> BarItem {
        BarItem(id: id, name: id, processIdentifier: pid, manageable: true, visible: true, sectionID: group.id)
    }

    func testExclusiveSelectionMasksOtherSectionsUntilFinished() {
        var state = Presentation()
        let pinned = BarSection(name: "Pinned", policy: .always)
        let search = BarSection(name: "Search", policy: .searchOnly)
        let sections = [group, pinned, search]
        func icon(_ id: String, _ section: BarSection?, manageable: Bool = true) -> BarItem {
            BarItem(
                id: id, name: id, processIdentifier: 4, manageable: manageable, visible: true, sectionID: section?.id
            )
        }
        let other = [icon("loose", nil), icon("pinned", pinned), icon("search", search),
                     icon("system", nil, manageable: false), icon("external", nil)]
        let all = items + other
        func hidden(_ revealing: String? = nil) -> Set<String> {
            state.hidden(all, sections: sections, revealing: revealing, suspended: ["external"])
        }
        state.observe(items: other, sections: sections)
        state.observe(items: all, sections: sections)
        state.selectExclusively(pinned)
        XCTAssertTrue(state.isTemporaryExpansion(pinned))
        XCTAssertEqual(hidden(), ["loose", "first", "second", "search"])
        XCTAssertEqual(hidden("search"), ["loose", "first", "second"])
        state.selectExclusively(group)
        state.selectExclusively(search)
        XCTAssertFalse(state.expanded(pinned))
        XCTAssertEqual(hidden(), ["loose", "pinned", "search"])
        state.finish(group)
        XCTAssertEqual(hidden(), ["search"])
        state.selectExclusively(group)
        state.selectExclusively(group)
        XCTAssertEqual(hidden(), ["search"])
    }

    func testExclusiveSelectionEndsWhenLastMemberLeavesOrModeChanges() {
        var state = Presentation()
        let other = BarSection(name: "Other", policy: .always)
        state.selectExclusively(group)
        state.observe(items: [], sections: [group, other])
        XCTAssertTrue(state.expanded(other))
        state.selectExclusively(group)
        state.endExpansions()
        XCTAssertFalse(state.expanded(group))
        XCTAssertTrue(state.expanded(other))
        state.selectExclusively(group)
        state.changed(group, members: items)
        XCTAssertTrue(state.expanded(other))
    }
}

extension PresentationTests {
    func testTriggerChangesWithoutClosingSection() {
        var rule = group
        rule.policy = .foreground
        rule.triggers = ["a": "A", "b": "B"]
        var state = Presentation()
        XCTAssertTrue(state.activate("a", sections: [rule]))
        XCTAssertFalse(state.activate("b", sections: [rule]))
        XCTAssertFalse(state.triggered(by: "a", in: rule))
        XCTAssertTrue(state.triggered(by: "b", in: rule))
        XCTAssertTrue(state.activate("other", sections: [rule]))
        XCTAssertTrue(state.waitingToHide(rule))
        XCTAssertFalse(state.triggered(by: "b", in: rule))
        rule.policy = .running
        XCTAssertTrue(state.running(["a", "b"], sections: [rule]))
        XCTAssertTrue(state.triggered(by: "a", in: rule))
        XCTAssertTrue(state.triggered(by: "b", in: rule))
        state.toggle(rule, members: [])
        XCTAssertFalse(state.triggered(by: "a", in: rule))
    }

    func testRunningAndDisplayGraceAreIndependent() {
        let now = ContinuousClock.now
        let apps = BarSection(name: "Apps", policy: .running, duration: 5)
        let display = BarSection(name: "Display", policy: .externalDisplay, duration: 10)
        let sections = [apps, display]
        var state = Presentation()
        for policy in [DisplayPolicy.running, .externalDisplay] {
            XCTAssertTrue(state.evaluate(policy, sections: sections, now: now) { _ in true })
            XCTAssertTrue(state.evaluate(policy, sections: sections, now: now) { _ in false })
        }
        XCTAssertTrue(state.expanded(apps))
        state.expire(at: now + .seconds(5))
        XCTAssertFalse(state.expanded(apps))
        XCTAssertTrue(state.expanded(display))
        XCTAssertTrue(state.evaluate(.externalDisplay, sections: sections, now: now + .seconds(6)) { _ in true })
        XCTAssertNil(state.nextExpiry)
        state.toggle(display, members: [])
        XCTAssertFalse(state.evaluate(.externalDisplay, sections: sections) { _ in true })
        XCTAssertFalse(state.expanded(display))
    }

    func testEitherTriggerKeepsSectionOpen() throws {
        var rule = group
        rule.policy = .foreground
        rule.orDisplay = true
        rule.triggers = ["editor": "Editor"]
        XCTAssertEqual(try JSONDecoder().decode(BarSection.self, from: JSONEncoder().encode(rule)), rule)
        var state = Presentation()
        state.externalConnected = true
        XCTAssertTrue(state.activate("browser", sections: [rule]))
        XCTAssertTrue(state.expanded(rule))
        state.externalConnected = false
        XCTAssertFalse(state.activate("editor", sections: [rule]))
        XCTAssertNil(state.nextExpiry)
        XCTAssertTrue(state.activate("browser", sections: [rule]))
        XCTAssertNotNil(state.nextExpiry)
    }

    func testForegroundReturnJustBeforeExpiryCancelsOldDeadline() {
        var rule = group
        rule.policy = .foreground
        rule.triggers = ["calculator": "Calculator"]
        var state = Presentation()
        let start = ContinuousClock.now
        XCTAssertTrue(state.activate("calculator", sections: [rule], now: start))
        XCTAssertTrue(state.activate("settings", sections: [rule], now: start))
        XCTAssertFalse(state.activate("finder", sections: [rule], now: start + .seconds(8)))
        XCTAssertEqual(state.nextExpiry, start + .seconds(15))
        let back = start + .milliseconds(14999)
        XCTAssertTrue(state.activate("calculator", sections: [rule], now: back))
        state.expire(at: start + .milliseconds(15166))
        XCTAssertTrue(state.expanded(rule))
        XCTAssertNil(state.nextExpiry)
        XCTAssertTrue(state.activate("finder", sections: [rule], now: start + .seconds(16)))
        state.expire(at: start + .milliseconds(30999))
        XCTAssertTrue(state.expanded(rule))
        state.expire(at: start + .seconds(31))
        XCTAssertFalse(state.expanded(rule))
    }

    func testForegroundGraceAndManualPriority() throws {
        var rule = group
        rule.policy = .foreground
        rule.triggers = ["editor": "Editor", "shell": "Terminal"]
        XCTAssertEqual(try JSONDecoder().decode(BarSection.self, from: JSONEncoder().encode(rule)), rule)
        var state = Presentation()
        let now = ContinuousClock.now
        XCTAssertTrue(state.activate("editor", sections: [rule], now: now))
        XCTAssertTrue(state.expanded(rule))
        state.toggle(rule, members: items)
        XCTAssertFalse(state.activate("shell", sections: [rule], now: now))
        XCTAssertFalse(state.expanded(rule))
        XCTAssertTrue(state.activate("browser", sections: [rule], now: now))
        XCTAssertNil(state.nextExpiry)
        XCTAssertTrue(state.activate("shell", sections: [rule], now: now))
        XCTAssertTrue(state.activate("browser", sections: [rule], now: now))
        XCTAssertTrue(state.expanded(rule))
        XCTAssertTrue(state.activate("editor", sections: [rule], now: now + .seconds(5)))
        XCTAssertNil(state.nextExpiry)
        XCTAssertTrue(state.activate("browser", sections: [rule], now: now + .seconds(6)))
        state.expire(at: now + .seconds(21))
        XCTAssertFalse(state.expanded(rule))
    }

    func testFinishingOnlyCollapsesUsedGroupAndPreservesFreshNotifications() {
        var state = Presentation()
        var events = group
        events.policy = .whenAppearing
        let more = BarSection(name: "More")
        let permanent = BarSection(name: "Pinned", policy: .always)
        state.observe(items: [items[0]], sections: [events])
        state.toggle(events, members: [items[0]])
        state.toggle(more, members: [])
        state.observe(items: items, sections: [events])
        state.finish(events)
        state.finish(permanent)
        XCTAssertTrue(state.expanded(permanent))
        XCTAssertTrue(state.expanded(more))
        XCTAssertFalse(state.expanded(events))
        XCTAssertEqual(state.hidden(items, sections: [events], revealing: nil, suspended: []), ["first"])
        state.toggle(permanent, members: [])
        state.endExpansions()
        XCTAssertFalse(state.expanded(more))
        XCTAssertFalse(state.expanded(permanent))
    }

    func testSwitchingSearchTargetsDoesNotRearmTimedIcons() {
        var state = Presentation()
        let now = ContinuousClock.now
        state.observe(items: items, sections: [group], now: now)
        for (target, hidden) in [("first", "second"), ("second", "first"), ("first", "second")] {
            XCTAssertEqual(state.hidden(items, sections: [group], revealing: target, suspended: []), [hidden])
            state.observe(items: items, sections: [group], now: now + .seconds(1))
        }
        XCTAssertNil(state.nextExpiry)
        XCTAssertEqual(state.hidden(items, sections: [group], revealing: nil, suspended: []), ["first", "second"])
    }

    func testWakeExpiresOldArrivalsWithoutHidingRelaunchedApps() {
        var state = Presentation()
        let now = ContinuousClock.now
        state.observe(items: [], sections: [group], now: now)
        state.observe(items: items, sections: [group], now: now)
        let wake = now + .seconds(90)
        state.endExpansions()
        state.expire(at: wake)
        let resumed = [items[0], item("second", pid: 3)]
        state.observe(items: resumed, sections: [group], now: wake)
        XCTAssertEqual(state.hidden(resumed, sections: [group], revealing: nil, suspended: []), ["first"])
        XCTAssertEqual(state.nextExpiry, wake + .seconds(15))
        state.expire(at: wake + .seconds(15))
        XCTAssertEqual(
            state.hidden(resumed, sections: [group], revealing: nil, suspended: []),
            ["first", "second"]
        )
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

    func testRemovalArmsOnlyThatMenuUntilManuallyCollapsed() {
        var state = Presentation()
        var section = group
        section.policy = .whenAppearing
        let first = BarItem(
            id: "first",
            name: "first",
            processIdentifier: 1,
            manageable: true,
            visible: false,
            sectionID: section.id
        )
        let hidden = [first, items[1]]
        state.observe(items: hidden, sections: [section])
        XCTAssertFalse(state.armNextAppearance(first, pid: 5, sections: [section]))
        XCTAssertFalse(state.armNextAppearance(first, pid: 1, sections: [group]))
        XCTAssertFalse(state.armNextAppearance(items[0], pid: 1, sections: [section]))
        XCTAssertTrue(state.armNextAppearance(first, pid: 1, sections: [section]))
        XCTAssertFalse(state.armNextAppearance(first, pid: 1, sections: [section]))
        state.observe(items: items, sections: [section])
        XCTAssertEqual(state.hidden(items, sections: [section], revealing: nil, suspended: []), ["second"])
        state.toggle(section, members: items)
        state.observe(items: hidden, sections: [section])
        XCTAssertEqual(
            state.hidden(hidden, sections: [section], revealing: nil, suspended: []),
            ["first", "second"]
        )
        state.observe(items: [], sections: [section])
        XCTAssertFalse(state.armNextAppearance(first, pid: 1, sections: [section]))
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
