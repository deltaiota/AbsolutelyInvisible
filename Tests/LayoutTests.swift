import Foundation
import XCTest

final class LayoutTests: XCTestCase {
    func testReorderChangesRulePriorityWithoutMovingManualAssignments() throws {
        var layout = Layout()
        let ids = layout.sections.map(\.id)
        layout.sections[0].rule = "Editor"
        layout.sections[1].rule = "Editor"
        layout.assignments["manual"] = ids[0]
        XCTAssertTrue(layout.reorderSection(ids[0], before: nil))
        XCTAssertEqual(layout.section(for: "app", name: "Editor"), ids[1])
        XCTAssertEqual(layout.section(for: "manual", name: "Editor"), ids[0])
        layout = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(layout.sections.map(\.id), [ids[1], ids[2], ids[0]])
        XCTAssertFalse(layout.reorderSection(ids[0], before: UUID()))
        XCTAssertFalse(layout.reorderSection(ids[1], before: ids[2]))
        XCTAssertTrue(layout.reorderSection(ids[0], before: ids[1]))
        XCTAssertEqual(layout.sections.map(\.id), ids)
    }

    func testAnyKeywordMatchesAndClearingRestoresNextRule() throws {
        var layout = Layout()
        layout.sections[0].keywords = [" Docker ", "", "orb", "docker", "A,B"]
        layout.sections[1].rule = "Docker"
        layout = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        let first = layout.sections[0]
        XCTAssertEqual(first.keywords, ["Docker", "orb", "A,B"])
        XCTAssertEqual(layout.section(for: "com.orb.app", name: "Tool"), first.id)
        XCTAssertEqual(layout.section(for: "tool", name: "Docker Desktop"), first.id)
        XCTAssertNil(layout.section(for: "tool", name: "A"))
        layout.sections[0].keywords = [" ", ""]
        XCTAssertEqual(layout.section(for: "tool", name: "Docker"), layout.sections[1].id)
    }

    func testLaunchInterestPreservesRecoveryAndIgnoresDormantAssignments() {
        var layout = Layout()
        func interest(managing: Bool = true) -> Layout.LaunchInterest {
            layout.launchInterest(inspecting: false, managing: managing, hasOverrides: false)
        }
        XCTAssertEqual(interest(), .none)
        layout.assignments["tool"] = layout.sections[1].id
        XCTAssertEqual(interest(), .catalog)
        XCTAssertEqual(interest(managing: false), .none)
        layout.pinned.insert("tool")
        XCTAssertEqual(interest(), .none)
        layout.sections[1].policy = .running
        layout.sections[1].triggers = ["editor": "Editor"]
        XCTAssertEqual(interest(), .conditions)
        layout.sections[1].rule = "Tool"
        XCTAssertEqual(interest(), .catalog)
        XCTAssertEqual(interest(managing: false), .none)
        XCTAssertEqual(layout.launchInterest(inspecting: true, managing: false, hasOverrides: false), .catalog)
        XCTAssertEqual(layout.launchInterest(inspecting: false, managing: false, hasOverrides: true), .catalog)
    }

    func testDefaultLayoutUsesFlexiblePolicies() {
        let layout = Layout()

        XCTAssertEqual(layout.sections.map(\.policy), [.whenAppearing, .onDemand, .searchOnly])
        XCTAssertEqual(layout.sections[1].name, String(localized: "Infrequent"))
        XCTAssertEqual(layout.sections[2].name, String(localized: "Always Invisible"))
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

        XCTAssertEqual(layout.sections.map(\.policy), [.always, .whenAppearing, .onDemand, .searchOnly])
        XCTAssertEqual(layout.sections[2].name, "Demand")
        XCTAssertEqual(layout.sections[1].rule, "notice")
    }

    func testCurrentSectionRoundTripsStringPolicyAndDuration() throws {
        let original = BarSection(
            name: "Temporary",
            symbol: "bolt",
            rule: "sync",
            policy: .temporarily,
            duration: 30
        )

        let data = try JSONEncoder().encode(original)
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let decoded = try JSONDecoder().decode(BarSection.self, from: data)

        XCTAssertEqual(encoded["policy"] as? String, "temporarily")
        XCTAssertNil(encoded["collapsed"])
        XCTAssertNil(encoded["transient"])
        XCTAssertEqual(decoded, original)
    }

    func testMigrationPreservesAssignmentsAndDoesNotRecreateDeletedSection() throws {
        let data = Data(#"""
        {"sections":[{"name":"通知","policy":"whenAppearing"},
         {"name":"工具","id":"00000000-0000-0000-0000-000000000010","policy":"onDemand"},
         {"name":"Tools","rule":"custom"}],"pinned":[],
         "assignments":{"app":"00000000-0000-0000-0000-000000000010"}}
        """#.utf8)
        var layout = try JSONDecoder().decode(Layout.self, from: data)
        XCTAssertEqual(layout.sections[1].name, String(localized: "Infrequent"))
        XCTAssertEqual(layout.section(for: "app", name: "App"), layout.sections[1].id)
        XCTAssertEqual(layout.sections[2].name, "Tools")
        let invisible = try XCTUnwrap(layout.sections.first { $0.policy == .searchOnly })
        layout.remove(invisible)
        let restored = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        XCTAssertEqual(restored.sections, layout.sections)
    }

    func testMenuOmitsSearchOnlyAndEmptyGroupsAndRespectsUserOrdering() {
        var layout = Layout()
        let normal = layout.sections[1].id
        func item(_ id: String, _ section: UUID?) -> BarItem {
            BarItem(id: id, name: id, processIdentifier: 1, manageable: true, visible: false, sectionID: section)
        }
        let items = [
            item("secret", layout.sections[2].id),
            item("one", normal),
            item("two", normal),
            item("pinned", nil)
        ]
        layout.move("two", to: normal, before: "one", in: items)
        let groups = layout.menuGroups(items)
        XCTAssertEqual(groups.map { $0.items.map(\.id) }, [["pinned"], ["two", "one"]])
        layout.sections[1].policy = .searchOnly
        XCTAssertEqual(layout.menuGroups(items).flatMap(\.items).map(\.id), ["pinned"])
    }

    func testVersionedServiceIsNotASecondOfflineApp() {
        let root = URL(fileURLWithPath: "/Library/Application Support/com.example.editor")
        let service = root.appendingPathComponent("Server/Versions/42/Editor Server.app")
        XCTAssertTrue(InstalledIcon.isBundledService("com.example.editor.server", at: service))
        let main = root.appendingPathComponent("Editor.app")
        let standalone = URL(fileURLWithPath: "/Applications/Server.app")
        XCTAssertFalse(InstalledIcon.isBundledService("com.example.editor", at: main))
        XCTAssertFalse(InstalledIcon.isBundledService("com.example.editorial.server", at: service))
        XCTAssertFalse(InstalledIcon.isBundledService("com.example.editor.server", at: standalone))
    }

    func testInactivePlacementSurvivesRemovalAndRelaunch() throws {
        var layout = Layout()
        let target = layout.sections[1].id
        layout.sections[0].rule = "Editor"
        let installed = ["edit": InstalledIcon(name: "Editor", url: URL(fileURLWithPath: "/Apps/Editor.app"))]
        let live = BarItem(id: "other", name: "Browser", processIdentifier: 9, manageable: true,
                           visible: true, sectionID: target)
        let board = layout.placementItems([live], inactive: installed)
        let editor = try XCTUnwrap(board.first { $0.id == "edit" })
        XCTAssertTrue(editor.isInactive)
        XCTAssertEqual(editor.sectionID, layout.sections[0].id)
        XCTAssertTrue(layout.move("edit", to: target, before: live.id, in: board))
        XCTAssertEqual(layout.placementItems([live], inactive: [:]), [live])
        layout = try JSONDecoder().decode(Layout.self, from: JSONEncoder().encode(layout))
        let section = layout.section(for: editor.id, name: editor.name)
        XCTAssertEqual(section, target)
        let running = BarItem(id: editor.id, name: editor.name, processIdentifier: 42, manageable: true,
                              visible: false, sectionID: section)
        XCTAssertEqual(layout.placementItems([live, running], inactive: installed), [running, live])
        XCTAssertEqual(layout.placementItems([live], inactive: installed).map(\.id), [editor.id, live.id])
    }

    func testSearchOnlyPolicyExcludesOfflineAssignmentsAndRunningRuleMatches() {
        var layout = Layout()
        let group = layout.sections[1].id
        layout.assignments = ["offline": group, "visible": group]
        layout.pinned.insert("visible")
        XCTAssertTrue(layout.searchOnlyIDs([]).isEmpty)
        layout.sections[1].policy = .searchOnly
        let matched = BarItem(
            id: "rule",
            name: "Rule",
            processIdentifier: 1,
            manageable: true,
            visible: false,
            sectionID: group
        )
        XCTAssertEqual(layout.searchOnlyIDs([matched]), ["offline", "rule"])
    }

    func testPlacementPreviewShowsOnlyActualMovesAndFallbacks() {
        var layout = Layout()
        layout.sections[0].rule = "Old"
        layout.sections[1].rule = "Backup"
        let original = layout.sections[0]
        var draft = original
        draft.rule = "  fresh "
        layout.pinned.insert("fresh.pin")
        layout.assignments["fresh.manual"] = layout.sections[1].id
        let items = ["Old Backup", "Old", "fresh.pin", "fresh.manual", "fresh.app"].map { id in
            BarItem(
                id: id,
                name: id,
                processIdentifier: 1,
                manageable: true,
                visible: true,
                sectionID: layout.section(for: id, name: id)
            )
        }
        let changes = layout.placementChanges(for: draft, items: items)
        XCTAssertEqual(changes.map(\.item.id), ["Old Backup", "Old", "fresh.app"])
        XCTAssertEqual(changes.map(\.destination), [layout.sections[1].name, nil, original.name])
        XCTAssertTrue(layout.placementChanges(for: original, items: items).isEmpty)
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
