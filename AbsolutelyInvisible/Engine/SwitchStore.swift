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
        case missingApplication
        case recoveryRequired
        case corruptJournal
    }

    private let domain = "group.com.apple.controlcenter" as CFString
    private let key = "trackedApplications" as CFString
    private let container =
        (NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter") as CFString
    private let user = kCFPreferencesCurrentUser
    private let host = kCFPreferencesAnyHost

    private typealias Read = @convention(c) (CFString, CFString, CFString, CFString, CFString)
        -> Unmanaged<CFPropertyList>?
    private typealias Write = @convention(c) (CFString, CFPropertyList, CFString, CFString, CFString, CFString)
        -> Void
    private typealias Flush = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean

    private struct Override: Codable {
        let bundleID: String
        let original: Bool
        let applied: Bool
    }

    private struct Pending: Codable {
        let bundleID: String
        let original: Bool
        let before: Bool
        let after: Bool
    }

    private struct Journal: Codable {
        var overrides: [Override]
        var pending: [Pending]
    }

    private struct Parsed {
        var contents: [Any]
        var positions: [String: Int]
        var values: [String: Bool]
    }

    private let copyValue: Read
    private let setValue: Write
    private let flush: Flush
    private let journalURL: URL

    init() throws {
        guard let library = dlopen(nil, RTLD_NOW),
              let read = dlsym(library, "_CFPreferencesCopyValueWithContainer"),
              let write = dlsym(library, "_CFPreferencesSetValueWithContainer"),
              let synchronize = dlsym(library, "_CFPreferencesSynchronizeWithContainer") else {
            throw StoreError.unsupportedFormat
        }
        self.copyValue = unsafeBitCast(read, to: Read.self)
        self.setValue = unsafeBitCast(write, to: Write.self)
        self.flush = unsafeBitCast(synchronize, to: Flush.self)

        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let directory = support.appendingPathComponent("d.iota.AbsolutelyInvisible", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        self.journalURL = directory.appendingPathComponent("SwitchOverrides.plist", isDirectory: false)
    }

    func states() throws -> [String: Bool] {
        let parsed = try parse(current())
        return parsed.values.filter { !Self.isApple($0.key) }
    }

    /// Bundle identifiers whose values this store is responsible for restoring.
    func owned() throws -> Set<String> {
        let journal = try loadJournal()
        return Set(journal.overrides.map(\.bundleID) + journal.pending.map(\.bundleID))
    }

    func apply(_ changes: [String: Bool]) throws {
        guard !changes.keys.contains(where: Self.isApple) else { throw StoreError.forbiddenIdentifier }
        let journal = try loadJournal()
        guard journal.pending.isEmpty else { throw StoreError.recoveryRequired }

        let originalData = try current()
        var parsed = try parse(originalData)
        try validate(journal.overrides, against: parsed.values)
        for bundleID in changes.keys where parsed.positions[bundleID] == nil {
            throw StoreError.missingApplication
        }

        var oldOverrides = Dictionary(uniqueKeysWithValues: journal.overrides.map { ($0.bundleID, $0) })
        var pending: [Pending] = []
        for (bundleID, desired) in changes.sorted(by: { $0.key < $1.key }) {
            guard let before = parsed.values[bundleID], before != desired else { continue }
            let original = oldOverrides[bundleID]?.original ?? before
            pending.append(Pending(bundleID: bundleID, original: original, before: before, after: desired))
            if desired == original {
                oldOverrides.removeValue(forKey: bundleID)
            } else {
                oldOverrides[bundleID] = Override(bundleID: bundleID, original: original, applied: desired)
            }
            set(desired, for: bundleID, in: &parsed)
        }
        guard !pending.isEmpty else { return }

        let finalOverrides = oldOverrides.values.sorted { $0.bundleID < $1.bundleID }
        try persist(Journal(overrides: journal.overrides, pending: pending))
        let replacement = try PropertyListSerialization.data(
            fromPropertyList: parsed.contents,
            format: .binary,
            options: 0
        )
        try replace(originalData, with: replacement)
        try persist(Journal(overrides: finalOverrides, pending: []))
    }

    func restore() throws {
        let journal = try loadJournal()
        guard !journal.overrides.isEmpty || !journal.pending.isEmpty else { return }

        let originalData = try current()
        var parsed = try parse(originalData)
        var originals: [String: Bool] = [:]
        var permitted: [String: Set<Bool>] = [:]
        for item in journal.overrides {
            try mergeOriginal(item.original, for: item.bundleID, into: &originals)
            permitted[item.bundleID, default: []].formUnion([item.original, item.applied])
        }
        for item in journal.pending {
            try mergeOriginal(item.original, for: item.bundleID, into: &originals)
            permitted[item.bundleID, default: []].formUnion([item.original, item.before, item.after])
        }
        for (bundleID, allowed) in permitted {
            guard let value = parsed.values[bundleID],
                  allowed.contains(value) else { throw StoreError.concurrentChange }
        }
        for (bundleID, value) in originals {
            set(value, for: bundleID, in: &parsed)
        }

        let replacement = try PropertyListSerialization.data(
            fromPropertyList: parsed.contents,
            format: .binary,
            options: 0
        )
        try replace(originalData, with: replacement)
        try removeJournal()
    }

    private func current() throws -> Data {
        guard flush(domain, user, host, container).boolValue,
              let data = copyValue(key, domain, user, host, container)?.takeRetainedValue() as? Data else {
            throw StoreError.missingAccess
        }
        return data
    }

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
                  let allowed = entry["isAllowed"] as? Bool,
                  positions[identifier] == nil else { throw StoreError.unsupportedFormat }
            positions[identifier] = index + 1
            values[identifier] = allowed
        }
        return Parsed(contents: contents, positions: positions, values: values)
    }

    private func set(_ value: Bool, for bundleID: String, in parsed: inout Parsed) {
        guard let index = parsed.positions[bundleID],
              var entry = parsed.contents[index] as? [String: Any] else { return }
        entry["isAllowed"] = value
        parsed.contents[index] = entry
        parsed.values[bundleID] = value
    }

    private func replace(_ expected: Data, with replacement: Data) throws {
        guard try current() == expected else { throw StoreError.concurrentChange }
        setValue(key, replacement as CFData, domain, user, host, container)
        guard flush(domain, user, host, container).boolValue else { throw StoreError.rejected }
        guard try current() == replacement else { throw StoreError.concurrentChange }
    }

    private func validate(_ overrides: [Override], against values: [String: Bool]) throws {
        for item in overrides {
            guard values[item.bundleID] == item.applied else { throw StoreError.concurrentChange }
        }
    }

    private func mergeOriginal(_ value: Bool, for bundleID: String, into originals: inout [String: Bool]) throws {
        guard !Self.isApple(bundleID) else { throw StoreError.corruptJournal }
        if let existing = originals[bundleID], existing != value { throw StoreError.corruptJournal }
        originals[bundleID] = value
    }

    private func loadJournal() throws -> Journal {
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return Journal(
            overrides: [],
            pending: []
        ) }
        do {
            let journal = try PropertyListDecoder().decode(Journal.self, from: Data(contentsOf: journalURL))
            let overrideIDs = journal.overrides.map(\.bundleID)
            let pendingIDs = journal.pending.map(\.bundleID)
            guard Set(overrideIDs).count == overrideIDs.count,
                  Set(pendingIDs).count == pendingIDs.count,
                  !(overrideIDs + pendingIDs).contains(where: { $0.isEmpty || Self.isApple($0) }) else {
                throw StoreError.corruptJournal
            }
            return journal
        } catch let error as StoreError {
            throw error
        } catch {
            throw StoreError.corruptJournal
        }
    }

    private func persist(_ journal: Journal) throws {
        if journal.overrides.isEmpty, journal.pending.isEmpty {
            try removeJournal()
            return
        }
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
        guard FileManager.default.fileExists(atPath: journalURL.path) else { return }
        try FileManager.default.removeItem(at: journalURL)
        try synchronizeDirectory()
    }

    private func synchronizeDirectory() throws {
        let descriptor = open(journalURL.deletingLastPathComponent().path, O_RDONLY)
        guard descriptor >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
    }

    private static func isApple(_ bundleID: String) -> Bool {
        let normalized = bundleID.lowercased()
        return normalized == "com.apple" || normalized.hasPrefix("com.apple.")
    }
}
