import CoreFoundation
import Darwin
import Foundation

/// Accesses Control Center's container preference containing menu-bar application switches.
/// Instances are intentionally not internally synchronized; callers must serialize all use.
final class SwitchStore: @unchecked Sendable {
    enum StoreError: Error {
        case missingAccess
        case unsupportedFormat
        case concurrentChange
        case rejected
        case forbiddenIdentifier
        case writerBusy
        case corruptJournal
    }

    private struct Override: Codable, Equatable {
        let bundleID: String
        let original: Bool
        let applied: Bool
        var addedLocation: Bool?
    }

    private struct Pending: Codable, Equatable {
        let bundleID: String
        let original: Bool
        let before: Bool
        let after: Bool
        var addedLocation: Bool?
    }

    private struct Journal: Codable, Equatable {
        var overrides: [Override]
        var pending: [Pending]
        var released: [String]

        init(overrides: [Override], pending: [Pending], released: [String] = []) {
            self.overrides = overrides
            self.pending = pending
            self.released = released
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            self.overrides = try values.decode([Override].self, forKey: .overrides)
            self.pending = try values.decode([Pending].self, forKey: .pending)
            self.released = try values.decodeIfPresent([String].self, forKey: .released) ?? []
        }

        static let empty = Journal(overrides: [], pending: [])
        var isEmpty: Bool { overrides.isEmpty && pending.isEmpty && released.isEmpty }
        var owned: Set<String> {
            Set(overrides.lazy.map(\.bundleID)).union(pending.lazy.map(\.bundleID))
        }
    }

    struct Parsed {
        var contents: [Any]
        var positions: [String: Int]
        var values: [String: Bool]
    }

    private let readValue: () throws -> Data
    private let replaceValue: (_ expected: Data, _ replacement: Data) throws -> Void
    private let journalURL: URL
    private let lockDescriptor: Int32

    init() throws {
        let preferences = try ControlCenterPreferences()
        self.readValue = preferences.readValue
        self.replaceValue = preferences.replaceValue

        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = support.appendingPathComponent("d.iota.AbsolutelyInvisible", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.journalURL = directory.appendingPathComponent("SwitchOverrides.plist", isDirectory: false)
        self.lockDescriptor = try Self.acquireLock(in: directory)
    }

    /// Test-only dependency seam. The supplied replacement must compare `expected` before writing.
    init(
        directory: URL,
        read: @escaping () throws -> Data,
        replace: @escaping (_ expected: Data, _ replacement: Data) throws -> Void
    ) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.readValue = read
        self.replaceValue = replace
        self.journalURL = directory.appendingPathComponent("SwitchOverrides.plist", isDirectory: false)
        self.lockDescriptor = try Self.acquireLock(in: directory)
    }

    deinit { _ = Darwin.close(lockDescriptor) }
    func snapshot(recover: Bool) throws -> Snapshot {
        if recover {
            do {
                return try snapshotPass(recover: true)
            } catch StoreError.concurrentChange {
                return try snapshotPass(recover: true)
            }
        }
        return try snapshotPass(recover: false)
    }

    @discardableResult
    func apply(_ changes: [String: Bool], resuming: Set<String> = [], expectedOwners: [String: String]? = nil,
               installed: (String) -> Bool = { _ in false }) throws -> Snapshot {
        guard !changes.keys.contains(where: Self.isApple) else { throw StoreError.forbiddenIdentifier }

        let originalData = try readValue()
        var parsed = try parse(originalData)
        let storedJournal = try loadJournal()
        var journal = storedJournal
        try reconcile(&journal, against: parsed.values)
        let registry = parsed.iconRegistry()
        // An update may move a helper between switches while a batch is queued. Replan before writing.
        if let expectedOwners, expectedOwners != registry.switchByIcon {
            if journal != storedJournal { try persist(journal) }
            return state(parsed: parsed, journal: journal, registry: registry)
        }
        // Reconciliation can discover external edits after the caller planned this batch.
        journal.released.removeAll { resuming.contains($0) && changes[$0] != nil && parsed.values[$0] != nil }
        let protected = Set(journal.released)

        var overrides = Dictionary(uniqueKeysWithValues: journal.overrides.map { ($0.bundleID, $0) })
        var pending: [Pending] = []
        for (bundleID, desired) in changes.sorted(by: { $0.key < $1.key }) {
            guard !protected.contains(bundleID), let before = parsed.values[bundleID],
                  before != desired else { continue }
            let original = overrides[bundleID]?.original ?? before
            // A reveal must target the same signed binary as the hide. Only restorePass removes our location.
            let added = overrides[bundleID]?.addedLocation ?? parsed.attachLocation(bundleID, installed: installed)
            pending.append(Pending(bundleID: bundleID, original: original, before: before, after: desired,
                                   addedLocation: added))
            if desired == original, added != true {
                overrides.removeValue(forKey: bundleID)
            } else {
                overrides[bundleID] = Override(bundleID: bundleID, original: original, applied: desired,
                                               addedLocation: added)
            }
            set(desired, for: bundleID, in: &parsed)
        }

        guard !pending.isEmpty else {
            if journal != storedJournal { try persist(journal) }
            return state(parsed: parsed, journal: journal, registry: registry)
        }

        let finalOverrides = overrides.values.sorted { $0.bundleID < $1.bundleID }
        let pendingJournal = Journal(
            overrides: journal.overrides, pending: journal.pending + pending, released: journal.released
        )
        try persist(pendingJournal)
        let replacement = try serialize(parsed)
        try replaceValue(originalData, replacement)
        journal = Journal(overrides: finalOverrides, pending: journal.pending, released: journal.released)
        try persist(journal)
        return state(parsed: parsed, journal: journal, registry: registry)
    }

    func restore() throws {
        do {
            try restorePass()
        } catch StoreError.concurrentChange {
            try restorePass()
        }
    }

    private func snapshotPass(recover: Bool) throws -> Snapshot {
        let originalData = try readValue()
        var parsed = try parse(originalData)
        let storedJournal = try loadJournal()
        var journal = storedJournal
        try reconcile(&journal, against: parsed.values)

        if recover {
            try restorePresent(originalData, parsed: &parsed, previous: storedJournal, journal: &journal)
        } else if journal != storedJournal { try persist(journal) }
        return state(parsed: parsed, journal: journal, registry: parsed.iconRegistry())
    }

    private func restorePass() throws {
        let storedJournal = try loadJournal()
        guard !storedJournal.overrides.isEmpty || !storedJournal.pending.isEmpty else {
            try validate(storedJournal)
            return
        }

        let originalData = try readValue()
        var parsed = try parse(originalData)
        var journal = storedJournal
        try reconcile(&journal, against: parsed.values)
        try restorePresent(originalData, parsed: &parsed, previous: storedJournal, journal: &journal)
    }

    private func restorePresent(
        _ originalData: Data,
        parsed: inout Parsed,
        previous storedJournal: Journal,
        journal: inout Journal
    ) throws {
        let restoring = presentOverrides(in: journal, parsed: &parsed)
        if !restoring.isEmpty {
            let pendingJournal = journalPreparingRestore(restoring, from: journal)
            if pendingJournal != storedJournal { try persist(pendingJournal) }
            try replaceValue(originalData, serialize(parsed))
            journal.overrides.removeAll { parsed.positions[$0.bundleID] != nil }
        }
        if journal != storedJournal { try persist(journal) }
    }

    /// Resolves completed or abandoned transactions per identifier, and releases only identifiers
    /// whose current value proves another writer reclaimed them. Missing identifiers remain journaled.
    private func reconcile(_ journal: inout Journal, against values: [String: Bool]) throws {
        try validate(journal)
        var overrides = Dictionary(uniqueKeysWithValues: journal.overrides.map { ($0.bundleID, $0) })
        var unresolved: [Pending] = []

        for item in journal.pending {
            guard let current = values[item.bundleID] else {
                unresolved.append(item)
                continue
            }
            if current == item.after {
                if item.after == item.original, item.addedLocation != true {
                    overrides.removeValue(forKey: item.bundleID)
                } else {
                    overrides[item.bundleID] = Override(bundleID: item.bundleID, original: item.original,
                                                        applied: item.after, addedLocation: item.addedLocation)
                }
            } else if current != item.before {
                throw StoreError.corruptJournal
            }
        }

        let unresolvedIDs = Set(unresolved.map(\.bundleID))
        var released = Set(journal.released)
        for (bundleID, item) in overrides where !unresolvedIDs.contains(bundleID) {
            guard let current = values[bundleID] else { continue }
            guard current != item.applied else { continue }
            overrides.removeValue(forKey: bundleID)
            released.insert(bundleID)
        }

        journal.overrides = overrides.values.sorted { $0.bundleID < $1.bundleID }
        journal.pending = unresolved.sorted { $0.bundleID < $1.bundleID }
        journal.released = released.sorted()
    }

    private func presentOverrides(in journal: Journal, parsed: inout Parsed) -> [Override] {
        let restoring = journal.overrides.filter { parsed.positions[$0.bundleID] != nil }
        for item in restoring {
            if item.addedLocation == true {
                parsed.detachLocation(item.bundleID)
            }
            set(item.original, for: item.bundleID, in: &parsed)
        }
        return restoring
    }

    private func journalPreparingRestore(_ restoring: [Override], from journal: Journal) -> Journal {
        let pending = restoring.filter { $0.original != $0.applied }.map {
            Pending(bundleID: $0.bundleID, original: $0.original, before: $0.applied, after: $0.original)
        }
        return Journal(overrides: journal.overrides, pending: journal.pending + pending, released: journal.released)
    }
}

extension SwitchStore {
    private func parse(_ data: Data) throws -> Parsed {
        guard let contents = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              contents.count.isMultiple(of: 2) else { throw StoreError.unsupportedFormat }
        var positions: [String: Int] = [:]
        var values: [String: Bool] = [:]
        for index in stride(from: 0, to: contents.count, by: 2) {
            guard let owner = contents[index] as? [String: Any],
                  let bundle = owner["bundle"] as? [String: Any],
                  let identifier = bundle["_0"] as? String,
                  !identifier.isEmpty,
                  let entry = contents[index + 1] as? [String: Any],
                  let allowed = entry["isAllowed"] as? NSNumber, CFGetTypeID(allowed) == CFBooleanGetTypeID(),
                  positions[identifier] == nil else { throw StoreError.unsupportedFormat }
            positions[identifier] = index + 1
            values[identifier] = allowed.boolValue
        }
        return Parsed(contents: contents, positions: positions, values: values)
    }

    private func serialize(_ parsed: Parsed) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: parsed.contents, format: .binary, options: 0)
    }

    private func set(_ value: Bool, for bundleID: String, in parsed: inout Parsed) {
        guard let index = parsed.positions[bundleID],
              var entry = parsed.contents[index] as? [String: Any] else { return }
        entry["isAllowed"] = value
        parsed.contents[index] = entry
        parsed.values[bundleID] = value
    }

    private func state(parsed: Parsed, journal: Journal, registry: IconRegistry) -> Snapshot {
        let states = parsed.values.filter { !Self.isApple($0.key) }
        var registry = registry
        // Locations attached for a signed replacement are ours, not evidence from macOS.
        for item in journal.overrides where item.addedLocation == true { registry.registered.remove(item.bundleID) }
        return Snapshot(states: states, owned: journal.owned, released: Set(journal.released), registry: registry)
    }

    private func validate(_ journal: Journal) throws {
        let overrideIDs = journal.overrides.map(\.bundleID)
        let pendingIDs = journal.pending.map(\.bundleID)
        let releasedIDs = journal.released
        guard Set(overrideIDs).count == overrideIDs.count,
              Set(pendingIDs).count == pendingIDs.count,
              Set(releasedIDs).count == releasedIDs.count,
              !(overrideIDs + pendingIDs + releasedIDs).contains(where: { $0.isEmpty || Self.isApple($0) }),
              Set(releasedIDs).isDisjoint(with: overrideIDs + pendingIDs),
              journal.overrides.allSatisfy({ $0.original != $0.applied || ($0.original && $0.addedLocation == true) }),
              journal.pending.allSatisfy({ $0.before != $0.after }) else {
            throw StoreError.corruptJournal
        }

        let overrides = Dictionary(uniqueKeysWithValues: journal.overrides.map { ($0.bundleID, $0) })
        for item in journal.pending {
            if let existing = overrides[item.bundleID] {
                guard existing.original == item.original, existing.applied == item.before else {
                    throw StoreError.corruptJournal
                }
            } else if item.original != item.before {
                throw StoreError.corruptJournal
            }
        }
    }

    private func loadJournal() throws -> Journal {
        do {
            return try PropertyListDecoder().decode(Journal.self, from: Data(contentsOf: journalURL))
        } catch CocoaError.fileReadNoSuchFile { return .empty } catch is DecodingError {
            throw StoreError.corruptJournal
        }
    }

    private func persist(_ journal: Journal) throws {
        if journal.isEmpty { return try removeJournal() }
        let data = try PropertyListEncoder().encode(journal)
        let temporary = journalURL.deletingLastPathComponent()
            .appendingPathComponent(".SwitchOverrides.\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: temporary)
            try handle.synchronize()
            try handle.close()
            guard rename(temporary.path, journalURL.path) == 0
            else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            try synchronizeDirectory()
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private func removeJournal() throws {
        guard unlink(journalURL.path) == 0 else {
            if errno == ENOENT { return }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        try synchronizeDirectory()
    }

    private func synchronizeDirectory() throws {
        let descriptor = open(journalURL.deletingLastPathComponent().path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    private static func acquireLock(in directory: URL) throws -> Int32 {
        let path = directory.appendingPathComponent("SwitchOverrides.lock", isDirectory: false).path
        let flags = O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK
        let descriptor = open(path, flags, mode_t(S_IRUSR | S_IWUSR))
        guard descriptor >= 0 else {
            if errno == EWOULDBLOCK { throw StoreError.writerBusy }
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        return descriptor
    }

    static func isApple(_ bundleID: String) -> Bool {
        let normalized = bundleID.lowercased()
        return normalized == "com.apple" || normalized.hasPrefix("com.apple.")
    }
}
