import XCTest

final class SearchTests: XCTestCase {
    func testFuzzyMatchingAcrossNameSectionAndBundle() {
        let utilities = BarSection(name: "Utilities")
        let index = SearchIndex()
        index.update(
            items: [
                item("com.apple.Spotlight", "Spotlight", section: utilities.id),
                item("com.example.Calendar", "Calendar")
            ],
            sections: [utilities],
            recent: []
        )

        XCTAssertEqual(index.matches("spotligt").first?.id, "com.apple.Spotlight")
        XCTAssertEqual(index.matches("utilites").first?.id, "com.apple.Spotlight")
        XCTAssertEqual(index.matches("comapplespot").first?.id, "com.apple.Spotlight")
    }

    func testPinyinInitialsAndDiacriticNormalization() {
        let index = SearchIndex()
        index.update(
            items: [
                item("com.example.wechat", "微信"),
                item("com.example.settings", "Réglages")
            ],
            sections: [],
            recent: []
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
            recent: []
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
            recent: []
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
            recent: ["hidden-c", "visible-a", "hidden-b", "hidden-c"]
        )

        let expected = ["hidden-c", "hidden-b", "hidden-e", "visible-a", "visible-d"]
        XCTAssertEqual(index.matches("").map(\.id), expected)
        XCTAssertEqual(index.matches(" \n— ").map(\.id), expected)
    }

    func testSearchOnlyRequiresMeaningfulQueryEvenWhenRecentOrTemporarilyVisible() {
        var group = BarSection(name: "Projects", policy: .searchOnly)
        let index = SearchIndex()
        let items = [item("private", "Calendar", section: group.id), item("regular", "Mail")]
        index.update(items: items, sections: [group], recent: ["private"])
        XCTAssertEqual(index.matches("").map(\.id), ["regular"])
        XCTAssertEqual(index.matches(" — ").map(\.id), ["regular"])
        XCTAssertEqual(index.matches("calendar").first?.id, "private")
        XCTAssertEqual(index.matches("projects").first?.id, "private")
        group.policy = .onDemand
        index.update(items: items, sections: [group], recent: [])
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
            recent: []
        )
        XCTAssertEqual(index.matches("mercury").first?.id, "app")
        XCTAssertEqual(index.matches("work").first?.id, "app")

        index.update(
            items: [
                item("app", "Quartz", section: focusID, visible: false),
                item("other", "Other", visible: true)
            ],
            sections: [BarSection(id: focusID, name: "Focus")],
            recent: ["app"]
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
        index.update(items: [item("long", longName)], sections: [], recent: [])

        XCTAssertEqual(index.matches(longName).map(\.id), ["long"])
        XCTAssertEqual(index.matches(String(repeating: "a", count: 64)).map(\.id), ["long"])
        XCTAssertTrue(index.matches(String(repeating: "z", count: 96)).isEmpty)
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
