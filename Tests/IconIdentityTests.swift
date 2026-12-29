import Foundation
import XCTest

final class IconIdentityTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let preferences = MemoryPreferences([:])

    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.removeItem(at: directory)
        }
    }

    private func register(_ groups: [String: [String]], enabled: Bool = true) throws {
        func bundle(_ id: String) -> [String: [String: String]] { ["bundle": ["_0": id]] }
        var entries: [Any] = []
        for (owner, icons) in groups {
            entries.append(bundle(owner))
            entries.append(["isAllowed": enabled, "menuItemLocations": icons.map(bundle)] as [String: Any])
        }
        let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        try preferences.replace(preferences.read(), with: data)
    }

    private func makeStore() throws -> SwitchStore {
        try SwitchStore(directory: directory, read: preferences.read, replace: preferences.replace)
    }

    private func icon(_ id: String, in section: BarSection) -> BarItem {
        BarItem(id: id, name: id, processIdentifier: 7, manageable: true, visible: true, sectionID: section.id)
    }

    func testNestedAppUsesHostSwitchButNotHostIcon() throws {
        let owner = "com.docker.docker"
        let helper = "com.electron.dockerdesktop"
        try register([owner: [helper]])
        let store = try makeStore()
        let initial = try store.snapshot(recover: false)
        XCTAssertNil(initial.visibility(for: owner, observed: true))
        XCTAssertFalse(initial.needsDiscovery(helper))
        XCTAssertTrue(initial.isRegistered(helper))
        XCTAssertFalse(initial.isRegistered(owner))
        let iconState = try XCTUnwrap(initial.visibility(for: helper, observed: false))
        XCTAssertTrue(iconState.manageable && iconState.visible)
        let item = icon(helper, in: BarSection(name: "Tools"))
        let changes = initial.changesToApply(items: [item], off: [helper], resuming: [])
        XCTAssertEqual(changes, [owner: false])
        let hidden = try store.apply(changes)
        XCTAssertEqual(hidden.owned, [owner])
        XCTAssertEqual(hidden.visibility(for: helper, observed: false)?.visible, false)
        XCTAssertTrue(hidden.isRegistered(helper))
        XCTAssertTrue(hidden.changesToApply(items: [item], off: [helper], resuming: []).isEmpty)
        XCTAssertEqual(hidden.changesToApply(items: [], off: [], resuming: []), [owner: true])
        try store.restore()
        XCTAssertEqual(try store.snapshot(recover: false).states, [owner: true])
    }

    func testSharedSwitchOnlyHidesWhenAllLiveIconsAgree() throws {
        try register(["suite": ["suite", "helper", "helper"]])
        let store = try makeStore()
        let initial = try store.snapshot(recover: false)
        let first = BarSection(name: "First")
        let second = BarSection(name: "Second")
        let primary = icon("suite", in: first)
        let helper = icon("helper", in: second)
        let items = [primary, helper]
        var presentation = Presentation()
        func plan(_ snapshot: Snapshot, revealing: String? = nil) -> [String: Bool] {
            let hidden = presentation.hidden(items, sections: [first, second], revealing: revealing, suspended: [])
            return snapshot.changesToApply(items: items, off: hidden, resuming: [])
        }
        XCTAssertEqual(plan(initial), ["suite": false])
        let hidden = try store.apply(plan(initial))
        XCTAssertEqual(plan(hidden, revealing: helper.id), ["suite": true])
        XCTAssertEqual(plan(hidden, revealing: primary.id), ["suite": true])
        presentation.toggle(first, members: [primary])
        XCTAssertEqual(plan(hidden), ["suite": true])
        XCTAssertTrue(plan(initial).isEmpty)
        presentation.selectExclusively(second)
        XCTAssertTrue(plan(initial).isEmpty)
        XCTAssertEqual(initial.changesToApply(items: [helper], off: [helper.id], resuming: []), ["suite": false])
    }

    func testExternalChangeSuspendsAllSiblingsUntilExplicitAction() throws {
        let registration = ["suite": ["one", "two"]]
        try register(registration)
        let store = try makeStore()
        try store.apply(["suite": false])
        try register(registration)
        let released = try store.snapshot(recover: false)
        XCTAssertEqual(released.suspendedIcons(resuming: []), ["one", "two"])
        let resume = released.releasedSwitches(for: ["two"])
        XCTAssertEqual(resume, ["suite"])
        XCTAssertTrue(released.suspendedIcons(resuming: resume).isEmpty)
        let changes = released.changesToApply(items: [], off: [], resuming: resume)
        XCTAssertTrue(try store.apply(changes, resuming: resume).released.isEmpty)
        try register(registration, enabled: false)
        let disabled = try store.snapshot(recover: false)
        XCTAssertNil(disabled.visibility(for: "one", observed: true))
        XCTAssertFalse(disabled.isRegistered("two"))
        XCTAssertFalse(disabled.needsDiscovery("two"))
    }

    func testConflictingOwnersDoNotRedirectIndependentOrSystemSwitches() throws {
        try register(["one": ["conflict", "direct", "com.apple.system"], "two": ["conflict"],
                      "direct": ["direct"], "com.apple.controlcenter": ["foreign"]])
        let state = try makeStore().snapshot(recover: false)
        XCTAssertFalse(state.isRegistered("conflict"))
        XCTAssertEqual(state.visibility(for: "conflict", observed: true)?.manageable, false)
        XCTAssertFalse(state.isRegistered("com.apple.system"))
        XCTAssertFalse(state.isRegistered("foreign"))
        let item = icon("direct", in: BarSection(name: "Tools"))
        XCTAssertEqual(state.changesToApply(items: [item], off: [item.id], resuming: []), ["direct": false])
    }

    func testReassignedHelperDoesNotWriteStaleSwitch() throws {
        try register(["old": ["helper"]])
        let store = try makeStore()
        let original = try store.snapshot(recover: false)
        try register(["old": ["other"], "new": ["helper"]])
        let refreshed = try store.apply(["old": false], expectedOwners: original.registry.switchByIcon)
        XCTAssertEqual(refreshed.states, ["old": true, "new": true])
        XCTAssertTrue(refreshed.owned.isEmpty)
        let item = icon("helper", in: BarSection(name: "Tools"))
        let changes = refreshed.changesToApply(items: [item], off: [item.id], resuming: [])
        XCTAssertEqual(changes, ["new": false])
        let applied = try store.apply(changes, expectedOwners: refreshed.registry.switchByIcon)
        XCTAssertEqual(applied.states, ["old": true, "new": false])
    }
}
