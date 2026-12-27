import XCTest

final class SearchTests: XCTestCase {
    func testRecentTriggersIgnoreExpiredAndForgottenMenus() {
        var usage = MenuUsage()
        let now = Date.now
        usage.record("old", context: nil, now: now.addingTimeInterval(-6_000_000))
        usage.record("tool", context: "editor", now: now.addingTimeInterval(-3))
        usage.record("other", context: nil, now: now.addingTimeInterval(-2))
        usage.record("tool", context: "browser", now: now)
        XCTAssertEqual(usage.recentMenus(now: now), ["tool", "other"])
        _ = usage.forget(["tool"])
        XCTAssertEqual(usage.recentMenus(now: now), ["other"])
    }

    func testBackgroundRefreshDoesNotRetargetReturn() {
        let index = SearchIndex()
        let first = item("first", "Alpha")
        let second = item("second", "Beta")
        index.update(items: [first, second], sections: [])
        let original = index.matches("")
        index.update(items: [second], sections: [])
        let remaining = index.matches("")
        XCTAssertNil(SearchIndex.refreshedSelection(first.id, from: original, to: remaining))
        XCTAssertEqual(SearchIndex.refreshedSelection(second.id, from: original, to: remaining), second.id)
        XCTAssertNil(SearchIndex.refreshedSelection(nil, from: remaining, to: original))
        XCTAssertEqual(SearchIndex.refreshedSelection(nil, from: [], to: remaining), second.id)
        let restarted = BarItem(
            id: first.id, name: first.name, processIdentifier: first.processIdentifier + 1,
            manageable: true, visible: true, sectionID: nil
        )
        index.update(items: [restarted], sections: [])
        XCTAssertNil(SearchIndex.refreshedSelection(first.id, from: original, to: index.matches("")))
    }

    func testFuzzyMatchingAcrossNameSectionAndBundle() {
        let utilities = BarSection(name: "Utilities")
        let index = SearchIndex()
        index.update(
            items: [
                item("com.apple.Spotlight", "Spotlight", section: utilities.id),
                item("com.example.Calendar", "Calendar")
            ],
            sections: [utilities],
            scores: [:]
        )

        XCTAssertEqual(index.matches("spotligt").first?.id, "com.apple.Spotlight")
        XCTAssertEqual(index.matches("utilites").first?.id, "com.apple.Spotlight")
        XCTAssertEqual(index.matches("comapplespot").first?.id, "com.apple.Spotlight")
    }

    func testCompoundNameInitialsBeatBundleMatches() {
        let index = SearchIndex()
        index.update(items: [
            item("com.mbe.pr.wxw", "Other"),
            item("menu", "MenuBar Extra"),
            item("reader", "PDFReader"),
            item("work", "微信 Work")
        ], sections: [])
        XCTAssertEqual(index.matches("mbe").first?.id, "menu")
        XCTAssertEqual(index.matches("pr").first?.id, "reader")
        XCTAssertEqual(index.matches("wxw").first?.id, "work")
    }

    func testPinyinInitialsAndDiacriticNormalization() {
        let index = SearchIndex()
        index.update(
            items: [
                item("com.example.wechat", "微信"),
                item("com.example.settings", "Réglages")
            ],
            sections: [],
            scores: [:]
        )

        XCTAssertEqual(index.matches("weixn").first?.id, "com.example.wechat")
        XCTAssertEqual(index.matches("wx").first?.id, "com.example.wechat")
        XCTAssertEqual(index.matches("reglages").first?.id, "com.example.settings")
    }

    func testExactAndPrefixMatchesPrecedeFuzzyMatches() {
        let index = SearchIndex()
        index.update(
            items: [
                item("typo", "Calender"),
                item("prefix", "Calendar Plus"),
                item("exact", "Calendar")
            ],
            sections: [],
            scores: [:]
        )

        XCTAssertEqual(index.matches("calendar").map(\.id), ["exact", "prefix", "typo"])
    }

    func testEqualMatchesPreserveItemOrder() {
        let tools = BarSection(name: "Tools")
        let index = SearchIndex()
        index.update(
            items: [
                item("second.lexically", "Alpha", section: tools.id),
                item("first.lexically", "Beta", section: tools.id)
            ],
            sections: [tools],
            scores: [:]
        )

        XCTAssertEqual(index.matches("tools").map(\.id), ["second.lexically", "first.lexically"])
    }

    func testEmptyQueryOrdersRecentHiddenThenHiddenThenVisible() {
        let index = SearchIndex()
        index.update(
            items: [
                item("visible-a", "Visible A", visible: true),
                item("hidden-b", "Hidden B", visible: false),
                item("hidden-c", "Hidden C", visible: false),
                item("hidden-e", "Hidden E", visible: false),
                item("visible-d", "Visible D", visible: true)
            ],
            sections: [],
            scores: MenuUsage(recent: ["hidden-c", "visible-a", "hidden-b", "hidden-c"]).scores(context: nil)
        )

        let expected = ["hidden-c", "hidden-b", "hidden-e", "visible-a", "visible-d"]
        XCTAssertEqual(index.matches("").map(\.id), expected)
        XCTAssertEqual(index.matches(" \n— ").map(\.id), expected)
    }

    func testSearchOnlyRequiresMeaningfulQueryEvenWhenRecentOrTemporarilyVisible() {
        var group = BarSection(name: "Projects", policy: .searchOnly)
        let index = SearchIndex()
        let items = [item("private", "Calendar", section: group.id), item("regular", "Mail")]
        index.update(items: items, sections: [group], scores: ["private": 100])
        XCTAssertEqual(index.matches("").map(\.id), ["regular"])
        XCTAssertEqual(index.matches(" — ").map(\.id), ["regular"])
        XCTAssertEqual(index.matches("calendar").first?.id, "private")
        XCTAssertEqual(index.matches("projects").first?.id, "private")
        group.policy = .onDemand
        index.update(items: items, sections: [group])
        XCTAssertEqual(index.matches("").map(\.id), ["private", "regular"])
    }

    func testUpdateReflectsNameSectionAssignmentAndVisibilityEdits() {
        let workID = UUID()
        let focusID = UUID()
        let index = SearchIndex()
        index.update(
            items: [
                item("app", "Mercury", section: workID, visible: true),
                item("other", "Other", visible: false)
            ],
            sections: [BarSection(id: workID, name: "Work")],
            scores: [:]
        )
        XCTAssertEqual(index.matches("mercury").first?.id, "app")
        XCTAssertEqual(index.matches("work").first?.id, "app")

        index.update(
            items: [
                item("app", "Quartz", section: focusID, visible: false),
                item("other", "Other", visible: true)
            ],
            sections: [BarSection(id: focusID, name: "Focus")],
            scores: ["app": 1]
        )

        XCTAssertTrue(index.matches("mercury").isEmpty)
        XCTAssertTrue(index.matches("work").isEmpty)
        XCTAssertEqual(index.matches("quartz").first?.id, "app")
        XCTAssertEqual(index.matches("focus").first?.id, "app")
        XCTAssertEqual(index.matches("").map(\.id), ["app", "other"])
    }

    func testLongQueriesUseSafeLiteralMatchingWithoutEnteringFuseBitMasks() {
        let longName = String(repeating: "a", count: 96)
        let index = SearchIndex()
        index.update(items: [item("long", longName)], sections: [])

        XCTAssertEqual(index.matches(longName).map(\.id), ["long"])
        XCTAssertEqual(index.matches(String(repeating: "a", count: 64)).map(\.id), ["long"])
        XCTAssertTrue(index.matches(String(repeating: "z", count: 96)).isEmpty)
    }

    func testContextChangesTiesWithoutOverridingLiteralMatchesOrVisibility() {
        let index = SearchIndex()
        let items = [item("vm", "Docker VM", visible: false), item("hub", "Docker Hub", visible: false),
                     item("app", "Docker")]
        var usage = MenuUsage()
        usage.record("vm", context: "xcode")
        usage.record("hub", context: "safari")
        usage.record("hub", context: "safari")
        index.update(items: items, sections: [], scores: usage.scores(context: "xcode"))
        XCTAssertEqual(index.matches("").map(\.id), ["vm", "hub", "app"])
        XCTAssertEqual(index.matches("docker").map(\.id), ["app", "vm", "hub"])
        index.update(items: items, sections: [], scores: usage.scores(context: "safari"))
        XCTAssertEqual(index.matches("").first?.id, "hub")
        XCTAssertEqual(index.matches("docker").map(\.id), ["app", "hub", "vm"])
    }

    func testChangingForegroundAppsDoesNotMultiplyTheRecentBonus() {
        let now = Date.now
        var usage = MenuUsage()
        for context in ["editor", "browser", "terminal"] {
            usage.record("shared", context: context, now: now)
            usage.record("focused", context: "editor", now: now)
        }
        let scores = usage.scores(context: nil, now: now, prioritizeRecent: true)
        XCTAssertEqual(scores["shared"], scores["focused"])
        XCTAssertEqual(scores["shared"], 5)
    }

    func testShortTermPreferenceExpiresWithoutChangingFrequency() throws {
        let now = Date.now
        var usage = MenuUsage()
        for _ in 0 ..< 2 { usage.record("usual", context: nil, now: now.addingTimeInterval(-7200)) }
        usage.record("recent", context: nil, now: now)
        let fresh = usage.scores(context: nil, now: now, prioritizeRecent: true)
        XCTAssertGreaterThan(try XCTUnwrap(fresh["recent"]), try XCTUnwrap(fresh["usual"]))
        let later = usage.scores(context: nil, now: now.addingTimeInterval(3600), prioritizeRecent: true)
        XCTAssertLessThan(try XCTUnwrap(later["recent"]), try XCTUnwrap(later["usual"]))
    }

    func testPastHabitsFadeAndExcludedTargetsAreForgottenAcrossRelaunch() throws {
        let now = Date.now
        var usage = MenuUsage()
        for _ in 0 ..< 8 { usage.record("old", context: "work", now: now.addingTimeInterval(-28 * 86400)) }
        usage.record("new", context: "work", now: now)
        let scores = usage.scores(context: "work", now: now)
        XCTAssertGreaterThan(try XCTUnwrap(scores["new"]), try XCTUnwrap(scores["old"]))
        XCTAssertEqual(usage.scores(context: nil, now: now.addingTimeInterval(7 * 86400))["new"], 0.5)
        XCTAssertTrue(usage.forget(["old"]))
        var restored = try JSONDecoder().decode(MenuUsage.self, from: JSONEncoder().encode(usage))
        XCTAssertEqual(restored.scores(context: "work", now: now), ["new": 4])
        XCTAssertTrue(restored.forget(["work"]))
        XCTAssertTrue(restored.scores(context: nil).isEmpty)
    }

    func testUsageBoundAndExpiryRetainOnlyRecentAssociations() {
        let now = Date.now
        var usage = MenuUsage()
        for index in 0 ... 128 { usage.record("item-\(index)", context: nil, now: now) }
        let scores = usage.scores(context: nil, now: now)
        XCTAssertNil(scores["item-0"])
        XCTAssertEqual(scores["item-128"], 1)
        XCTAssertTrue(usage.scores(context: nil, now: now.addingTimeInterval(56 * 86400)).isEmpty)
    }

    private func item(
        _ id: String,
        _ name: String,
        section: UUID? = nil,
        visible: Bool = true
    ) -> BarItem {
        BarItem(
            id: id,
            name: name,
            processIdentifier: 1,
            manageable: true,
            visible: visible,
            sectionID: section
        )
    }
}
