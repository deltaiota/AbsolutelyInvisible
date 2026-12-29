import Foundation
import XCTest

extension StoreTests {
    func testRegistrationsFollowTheIconAndSurviveManagedHiding() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        func bundle(_ id: String) -> [String: [String: String]] { ["bundle": ["_0": id]] }
        let entries: [Any] = [
            bundle("chat"), ["isAllowed": true, "menuItemLocations": [bundle("chat")]],
            bundle("disabled"), ["isAllowed": false, "menuItemLocations": [bundle("disabled")]],
            bundle("other"), ["isAllowed": true, "menuItemLocations": [bundle("helper")]],
            bundle("switch"), ["isAllowed": true, "location": bundle("switch")]
        ]
        let preferences = MemoryPreferences([:])
        let data = try PropertyListSerialization.data(fromPropertyList: entries, format: .binary, options: 0)
        try preferences.replace(preferences.read(), with: data)
        let store = try makeStore(directory: directory, preferences: preferences)
        let initial = try store.snapshot(recover: false)
        XCTAssertTrue(initial.isRegistered("chat"))
        XCTAssertTrue(initial.isRegistered("helper"))
        XCTAssertFalse(initial.isRegistered("other"))
        XCTAssertFalse(initial.isRegistered("disabled"))
        XCTAssertFalse(initial.isRegistered("switch"))
        XCTAssertTrue(try store.apply(["chat": false]).isRegistered("chat"))
        XCTAssertTrue(try store.snapshot(recover: false).isRegistered("chat"))
    }

    func testSignedReplacementLocationSurvivesInterruptedWriteAndRestores() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["tool": true])
        let owner = ["bundle": ["_0": "tool"]]
        let old = ["adhocBinary": ["_0": ["relative": "file:///tmp/Debug/Tool"]]]
        let entry: [String: Any] = ["isAllowed": true, "menuItemLocations": [old]]
        let data = try PropertyListSerialization.data(fromPropertyList: [owner, entry], format: .binary, options: 0)
        try preferences.replace(preferences.read(), with: data)
        let store = try makeStore(directory: directory, preferences: preferences)
        func locations() throws -> NSArray {
            let raw = try PropertyListSerialization.propertyList(from: preferences.read(), format: nil)
            return try XCTUnwrap((raw as? [[String: Any]])?.last?["menuItemLocations"] as? NSArray)
        }
        try store.apply(["tool": false])
        XCTAssertEqual(try locations(), [old] as NSArray)
        try store.restore()
        try store.apply(["tool": false], installed: { $0 == "tool" })
        XCTAssertFalse(try store.apply(["tool": true]).isRegistered("tool"))
        XCTAssertEqual(try locations(), [old, owner] as NSArray)
        XCTAssertEqual(try store.snapshot(recover: false).states["tool"], true)
        try store.apply(["tool": false])
        XCTAssertEqual(try locations(), [old, owner] as NSArray)
        preferences.fault = .afterWrite
        XCTAssertThrowsError(try store.apply(["tool": true]))
        preferences.fault = nil
        XCTAssertEqual(try store.snapshot(recover: false).owned, ["tool"])
        XCTAssertEqual(try locations(), [old, owner] as NSArray)
        try store.restore()
        XCTAssertEqual(try locations(), [old] as NSArray)
        preferences.fault = .afterWrite
        XCTAssertThrowsError(try store.apply(["tool": false], installed: { $0 == "tool" }))
        XCTAssertEqual(try locations(), [old, owner] as NSArray)
        preferences.fault = nil
        XCTAssertEqual(try store.snapshot(recover: true).states["tool"], true)
        XCTAssertEqual(try locations(), [old] as NSArray)
    }

    func testDamagedJournalBlocksWritesAndPreservesEvidence() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["tool": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        let url = directory.appendingPathComponent("SwitchOverrides.plist")
        let damaged = Data("bplist00".utf8)
        try damaged.write(to: url)
        XCTAssertThrowsError(try store.apply(["tool": false])) {
            XCTAssertEqual($0 as? SwitchStore.StoreError, .corruptJournal)
        }
        XCTAssertEqual(try Data(contentsOf: url), damaged)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        XCTAssertThrowsError(try store.apply(["tool": false])) { XCTAssertNil($0 as? SwitchStore.StoreError) }
        XCTAssertEqual(preferences.read(), MemoryPreferences(["tool": true]).read())
    }

    func testLegacyJournalWithoutReleasedRestoresOriginal() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["tool": false])
        let store = try makeStore(directory: directory, preferences: preferences)
        let entry: [String: Any] = ["bundleID": "tool", "original": true, "applied": false]
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["overrides": [entry], "pending": []], format: .binary, options: 0
        )
        try data.write(to: directory.appendingPathComponent("SwitchOverrides.plist"))
        let state = try store.snapshot(recover: true)
        XCTAssertEqual(state.states["tool"], true)
        XCTAssertTrue(state.owned.isEmpty)
    }

}

final class StoreTests: XCTestCase {
    func testAccessLossBlocksRestoreUntilPermissionReturns() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true, "example.two": true])
        var allowed = true
        let store = try SwitchStore(directory: directory, read: {
            guard allowed else { throw SwitchStore.StoreError.missingAccess }
            return preferences.read()
        }, replace: { try preferences.replace($0, with: $1) })
        try store.apply(["example.one": false, "example.two": false])
        allowed = false
        XCTAssertThrowsError(try store.restore()) {
            XCTAssertEqual($0 as? SwitchStore.StoreError, .missingAccess)
        }
        preferences.set(["example.one": true, "example.two": false])
        allowed = true
        let restored = try store.snapshot(recover: true)
        XCTAssertEqual(restored.states, ["example.one": true, "example.two": true])
        XCTAssertEqual(restored.released, ["example.one"])
        XCTAssertTrue(restored.owned.isEmpty)
    }

    func testPreferenceAccessAndFormatErrorsAreDistinct() throws {
        XCTAssertThrowsError(try ControlCenterPreferences.decodeValue(nil)) {
            XCTAssertEqual($0 as? SwitchStore.StoreError, .missingAccess)
        }
        XCTAssertThrowsError(try ControlCenterPreferences.decodeValue(["newFormat": true])) {
            XCTAssertEqual($0 as? SwitchStore.StoreError, .unsupportedFormat)
        }
        XCTAssertEqual(try ControlCenterPreferences.decodeValue(Data([1])), Data([1]))
    }

    func testNumericSwitchCannotBeRewrittenAsBooleanDuringRecovery() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])
        do {
            let store = try makeStore(directory: directory, preferences: preferences)
            try store.apply(["example.one": false])
        }
        let contents: [Any] = [["bundle": ["_0": "example.one"]], ["isAllowed": 0]]
        let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .binary, options: 0)
        do {
            let store = try SwitchStore(
                directory: directory,
                read: { data },
                replace: { _, _ in XCTFail("Unexpected write") }
            )
            XCTAssertThrowsError(try store.restore()) {
                XCTAssertEqual($0 as? SwitchStore.StoreError, .unsupportedFormat)
            }
            XCTAssertThrowsError(try store.apply(["example.one": true]))
        }
        let reopened = try makeStore(directory: directory, preferences: preferences)
        XCTAssertEqual(try reopened.snapshot(recover: true).states["example.one"], true)
    }

    func testPauseRestoresOnlyOwnedIconsAndAllowsReapplyingLayout() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true, "example.two": false])
        let store = try makeStore(directory: directory, preferences: preferences)
        try store.apply(["example.one": false])
        let paused = try store.snapshot(recover: true)
        XCTAssertEqual(paused.states, ["example.one": true, "example.two": false])
        XCTAssertTrue(paused.owned.isEmpty)
        XCTAssertEqual(try store.apply(["example.one": false]).owned, ["example.one"])
    }

    func testSecondWriterCannotUseSameJournalDirectory() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])
        let first = try makeStore(directory: directory, preferences: preferences)

        XCTAssertThrowsError(try makeStore(directory: directory, preferences: preferences)) { error in
            guard case SwitchStore.StoreError.writerBusy = error else {
                return XCTFail("Expected writerBusy, got \(error)")
            }
        }
        withExtendedLifetime(first) {}
    }

    func testExternalOverrideReleasesOnlyReclaimedIdentifier() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true, "example.two": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        _ = try store.apply(["example.one": false, "example.two": false])

        preferences.set(["example.one": true, "example.two": false])
        let state = try store.snapshot(recover: false)

        XCTAssertEqual(state.released, ["example.one"])
        XCTAssertEqual(state.owned, ["example.two"])
        XCTAssertEqual(state.states, ["example.one": true, "example.two": false])
    }

    func testExternalReleasePersistsAcrossStoreReopen() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])

        do {
            let store = try makeStore(directory: directory, preferences: preferences)
            _ = try store.apply(["example.one": false])
            preferences.set(["example.one": true])
            XCTAssertEqual(try store.snapshot(recover: false).released, ["example.one"])
        }

        let reopened = try makeStore(directory: directory, preferences: preferences)
        let state = try reopened.snapshot(recover: false)
        XCTAssertEqual(state.released, ["example.one"])
        XCTAssertTrue(state.owned.isEmpty)
    }

    func testRecoveryRestoresUnaffectedEntryWhileReleasingExternalOverride() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true, "example.two": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        _ = try store.apply(["example.one": false, "example.two": false])

        preferences.set(["example.one": true, "example.two": false])
        let state = try store.snapshot(recover: true)

        XCTAssertEqual(state.released, ["example.one"])
        XCTAssertTrue(state.owned.isEmpty)
        XCTAssertEqual(state.states, ["example.one": true, "example.two": true])
    }

    func testMissingOverrideRemainsOwnedUntilApplicationReturns() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true, "example.two": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        _ = try store.apply(["example.one": false, "example.two": false])

        preferences.set(["example.two": false])
        let missing = try store.snapshot(recover: true)
        XCTAssertEqual(missing.states, ["example.two": true])
        XCTAssertEqual(missing.owned, ["example.one"])
        XCTAssertTrue(missing.released.isEmpty)

        preferences.set(["example.one": false, "example.two": true])
        let returned = try store.snapshot(recover: true)
        XCTAssertEqual(returned.states, ["example.one": true, "example.two": true])
        XCTAssertTrue(returned.owned.isEmpty)
        XCTAssertTrue(returned.released.isEmpty)
    }

    func testWriteCompletedBeforeInterruptionBecomesOwnedOnNextOpen() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])
        preferences.fault = .afterWrite

        do {
            let store = try makeStore(directory: directory, preferences: preferences)
            XCTAssertThrowsError(try store.apply(["example.one": false])) { error in
                guard case SwitchStore.StoreError.concurrentChange = error else {
                    return XCTFail("Expected concurrentChange, got \(error)")
                }
            }
        }

        preferences.fault = nil
        let reopened = try makeStore(directory: directory, preferences: preferences)
        let recoveredTransaction = try reopened.snapshot(recover: false)
        XCTAssertEqual(recoveredTransaction.states, ["example.one": false])
        XCTAssertEqual(recoveredTransaction.owned, ["example.one"])

        let restored = try reopened.snapshot(recover: true)
        XCTAssertEqual(restored.states, ["example.one": true])
        XCTAssertTrue(restored.owned.isEmpty)
    }

    func testInterruptedRestoreIsRecognizedWithoutFalseExternalRelease() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        _ = try store.apply(["example.one": false])
        preferences.fault = .afterWrite

        let state = try store.snapshot(recover: true)

        XCTAssertEqual(state.states, ["example.one": true])
        XCTAssertTrue(state.owned.isEmpty)
        XCTAssertTrue(state.released.isEmpty)
    }

    func testWriteAbandonedBeforeMutationDoesNotCreateOwnership() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])
        preferences.fault = .beforeWrite

        do {
            let store = try makeStore(directory: directory, preferences: preferences)
            XCTAssertThrowsError(try store.apply(["example.one": false]))
        }

        preferences.fault = nil
        let reopened = try makeStore(directory: directory, preferences: preferences)
        let state = try reopened.snapshot(recover: false)
        XCTAssertEqual(state.states, ["example.one": true])
        XCTAssertTrue(state.owned.isEmpty)
        XCTAssertTrue(state.released.isEmpty)
    }

    func testMissingRequestedIdentifierDoesNotBlockIndependentChange() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.present": true])
        let store = try makeStore(directory: directory, preferences: preferences)

        let state = try store.apply(["example.missing": false, "example.present": false])

        XCTAssertEqual(state.states, ["example.present": false])
        XCTAssertEqual(state.owned, ["example.present"])
    }

    func testStaleBatchProtectsExternalEditAndAppliesOtherChanges() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true, "example.two": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        try store.apply(["example.one": false])
        preferences.set(["example.one": true, "example.two": true])
        let state = try store.apply(["example.one": false, "example.two": false])
        XCTAssertEqual(state.states, ["example.one": true, "example.two": false])
        XCTAssertEqual(state.owned, ["example.two"])
        XCTAssertEqual(try store.snapshot(recover: true).released, ["example.one"])
    }

    func testExplicitActionReclaimsAnExternallyReleasedIdentifier() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let preferences = MemoryPreferences(["example.one": true])
        let store = try makeStore(directory: directory, preferences: preferences)
        _ = try store.apply(["example.one": false])
        preferences.set(["example.one": true])

        let state = try store.apply(["example.one": false], resuming: ["example.one"])

        XCTAssertTrue(state.released.isEmpty)
        XCTAssertEqual(state.owned, ["example.one"])
        XCTAssertEqual(state.states, ["example.one": false])
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("AbsolutelyInvisible.StoreTests.\(UUID().uuidString)", isDirectory: true)
    }

    private func makeStore(directory: URL, preferences: MemoryPreferences) throws -> SwitchStore {
        try SwitchStore(
            directory: directory,
            read: { preferences.read() },
            replace: { expected, replacement in try preferences.replace(expected, with: replacement) }
        )
    }
}
