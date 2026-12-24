import Foundation

enum Target: String, CaseIterable {
    case first = "A", second = "B"

    var bundleID: String { "d.iota.SwitchProbe" + rawValue }
}

enum ProbeError: Error {
    case missingAccess, unsupportedFormat, concurrentChange, unexpectedState, rejected, noObservation, usage
}

/// Experimental macOS 27 container preferences. Never write the backing file or replace a saved snapshot.
struct Switches {
    private let domain = "group.com.apple.controlcenter" as CFString
    private let key = "trackedApplications" as CFString
    private let container = (NSHomeDirectory() + "/Library/Group Containers/group.com.apple.controlcenter") as CFString
    private let user = kCFPreferencesCurrentUser
    private let host = kCFPreferencesAnyHost
    private typealias Read = @convention(c) (
        CFString, CFString, CFString, CFString, CFString
    ) -> Unmanaged<CFPropertyList>?
    private typealias Write = @convention(c) (
        CFString, CFPropertyList, CFString, CFString, CFString, CFString
    ) -> Void
    private typealias Flush = @convention(c) (CFString, CFString, CFString, CFString) -> DarwinBoolean
    private let copyValue: Read
    private let setValue: Write
    private let flush: Flush

    init() throws {
        guard let library = dlopen(nil, RTLD_NOW),
              let read = dlsym(library, "_CFPreferencesCopyValueWithContainer"),
              let write = dlsym(library, "_CFPreferencesSetValueWithContainer"),
              let sync = dlsym(library, "_CFPreferencesSynchronizeWithContainer") else {
            throw ProbeError.unsupportedFormat
        }
        self.copyValue = unsafeBitCast(read, to: Read.self)
        self.setValue = unsafeBitCast(write, to: Write.self)
        self.flush = unsafeBitCast(sync, to: Flush.self)
    }

    private func current() throws -> Data {
        guard flush(domain, user, host, container).boolValue,
              let data = copyValue(key, domain, user, host, container)?.takeRetainedValue() as? Data else {
            throw ProbeError.missingAccess
        }
        return data
    }

    private func parse(_ data: Data) throws -> ([Any], [Target: Int]) {
        guard let contents = try PropertyListSerialization.propertyList(from: data, format: nil) as? [Any],
              contents.count.isMultiple(of: 2) else { throw ProbeError.unsupportedFormat }
        var positions: [Target: Int] = [:]
        for index in stride(from: 0, to: contents.count, by: 2) {
            guard let owner = contents[index] as? [String: Any],
                  let bundle = owner["bundle"] as? [String: Any],
                  let identifier = bundle["_0"] as? String,
                  let target = Target.allCases.first(where: { $0.bundleID == identifier }) else { continue }
            guard positions[target] == nil, let entry = contents[index + 1] as? [String: Any],
                  entry["isAllowed"] is Bool else { throw ProbeError.unsupportedFormat }
            positions[target] = index + 1
        }
        return (contents, positions)
    }

    func states() throws -> [Target: Bool] {
        let (contents, positions) = try parse(current())
        return positions.compactMapValues { (contents[$0] as? [String: Any])?["isAllowed"] as? Bool }
    }

    func change(_ targets: [Target], to enabled: Bool) throws {
        let original = try current()
        let (snapshot, positions) = try parse(original)
        var contents = snapshot
        for target in targets {
            guard let index = positions[target], var entry = contents[index] as? [String: Any],
                  entry["isAllowed"] as? Bool == !enabled else { throw ProbeError.unexpectedState }
            entry["isAllowed"] = enabled
            contents[index] = entry
        }
        let data = try PropertyListSerialization.data(fromPropertyList: contents, format: .binary, options: 0)
        guard try current() == original else { throw ProbeError.concurrentChange }
        setValue(key, data as CFData, domain, user, host, container)
        guard flush(domain, user, host, container).boolValue else { throw ProbeError.rejected }
    }
}
