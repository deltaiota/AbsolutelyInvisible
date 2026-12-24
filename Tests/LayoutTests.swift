import Foundation
import XCTest

final class LayoutTests: XCTestCase {
    func testDefaultLayoutUsesFlexiblePolicies() {
        let layout = Layout()

        XCTAssertEqual(layout.sections.map(\.policy), [.whenAppearing, .onDemand])
        XCTAssertEqual(layout.sections.map(\.duration), [15, 15])
    }

    func testLegacySectionsMigrateDisplayPolicy() throws {
        let data = Data(
            #"""
            {
              "sections": [
                {"id":"00000000-0000-0000-0000-000000000001","name":"Visible",
                 "rule":"","collapsed":false,"transient":false},
                {"id":"00000000-0000-0000-0000-000000000002","name":"Appearing",
                 "rule":"notice","collapsed":true,"transient":true},
                {"id":"00000000-0000-0000-0000-000000000003","name":"Demand","collapsed":true,"transient":false}
              ],
              "assignments": {},
              "pinned": []
            }
            """#.utf8
        )

        let layout = try JSONDecoder().decode(Layout.self, from: data)

        XCTAssertEqual(layout.sections.map(\.policy), [.always, .whenAppearing, .onDemand])
        XCTAssertEqual(layout.sections.map(\.duration), [15, 15, 15])
        XCTAssertEqual(layout.sections[1].rule, "notice")
    }

    func testCurrentSectionRoundTripsStringPolicyAndDuration() throws {
        let original = BarSection(name: "Temporary", rule: "sync", policy: .temporarily, duration: 30)

        let data = try JSONEncoder().encode(original)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let decoded = try JSONDecoder().decode(BarSection.self, from: data)

        XCTAssertEqual(encoded["policy"] as? String, "temporarily")
        XCTAssertNil(encoded["collapsed"])
        XCTAssertNil(encoded["transient"])
        XCTAssertEqual(decoded, original)
    }

    func testManualPlacementAndPinningTakePriorityOverRules() {
        let automatic = BarSection(name: "Automatic", rule: "dock")
        let assigned = BarSection(name: "Assigned", rule: "other")
        var layout = Layout()
        layout.sections = [automatic, assigned]
        layout.assignments["com.example.dock"] = assigned.id

        XCTAssertEqual(
            layout.section(for: "com.example.dock", name: "Dock Utility"),
            assigned.id
        )

        layout.pinned.insert("com.example.dock")
        XCTAssertNil(layout.section(for: "com.example.dock", name: "Dock Utility"))
    }

    func testRulesMatchNameOrIdentifierInSectionOrder() {
        let first = BarSection(name: "First", rule: "MENU")
        let second = BarSection(name: "Second", rule: "menu")
        var layout = Layout()
        layout.sections = [first, second]

        XCTAssertEqual(
            layout.section(for: "com.example.utility", name: "Menu Helper"),
            first.id
        )
        XCTAssertEqual(
            layout.section(for: "com.example.menuagent", name: "Utility"),
            first.id
        )
    }
}
