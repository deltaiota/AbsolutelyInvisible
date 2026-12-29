import Foundation
import AppKit
import Security

struct IconRegistry: Sendable {
    var switchByIcon: [String: String] = [:]
    var registered: Set<String> = []
}

struct Snapshot: Sendable {
    // These three collections and the journal use switch IDs. The UI always uses icon IDs.
    let states: [String: Bool]
    let owned: Set<String>
    var released: Set<String> = []
    var registry = IconRegistry()

    func isSwitchOnly(_ id: String) -> Bool {
        states[id] != nil && registry.switchByIcon[id] == nil
    }

    func needsDiscovery(_ id: String) -> Bool {
        guard let owner = registry.switchByIcon[id] else { return !isSwitchOnly(id) }
        return states[owner] == true && !registry.registered.contains(id)
    }

    func isRegistered(_ id: String) -> Bool {
        guard registry.registered.contains(id), let owner = registry.switchByIcon[id] else { return false }
        return states[owner] == true || owned.contains(owner)
    }

    func visibility(for id: String, observed: Bool) -> (manageable: Bool, visible: Bool)? {
        guard let owner = registry.switchByIcon[id], let visible = states[owner] else {
            return observed && !isSwitchOnly(id) ? (false, true) : nil
        }
        return visible || owned.contains(owner) ? (true, visible) : nil
    }

    func suspendedIcons(resuming: Set<String>) -> Set<String> {
        guard !released.isEmpty else { return [] }
        var result = Set<String>()
        for (id, owner) in registry.switchByIcon where released.contains(owner) && !resuming.contains(owner) {
            result.insert(id)
        }
        return result
    }

    func releasedSwitches(for icons: [String]) -> Set<String> {
        guard !released.isEmpty else { return [] }
        return released.intersection(icons.lazy.compactMap { registry.switchByIcon[$0] })
    }

    func changesToApply(items: [BarItem], off: Set<String>, resuming: Set<String>) -> [String: Bool] {
        var hidden = Set(off.lazy.compactMap { registry.switchByIcon[$0] })
        // macOS cannot hide siblings independently. A visible or temporarily revealed icon wins.
        if !hidden.isEmpty {
            for item in items where item.manageable && !off.contains(item.id) {
                if let owner = registry.switchByIcon[item.id] { hidden.remove(owner) }
            }
        }
        var changes: [String: Bool] = [:]
        for id in owned where !hidden.contains(id) && states[id] == false { changes[id] = true }
        for id in resuming where states[id] == true { changes[id] = true }
        for id in hidden where states[id] == true { changes[id] = false }
        return changes
    }
}

/// All store access, including the termination barrier, runs on the same queue.
final class Visibility: @unchecked Sendable {
    private let queue = DispatchQueue(label: "d.iota.AbsolutelyInvisible.visibility", qos: .userInitiated)
    /// Queue-confined. A second instance can acquire the writer lock on a later refresh.
    private var store: SwitchStore?

    func read(recover: Bool) async throws -> Snapshot {
        try await perform { try $0.snapshot(recover: recover) }
    }

    func apply(_ changes: [String: Bool], resuming: Set<String>, registry: IconRegistry) async throws -> Snapshot {
        try await perform { store in
            try store.apply(changes, resuming: resuming, expectedOwners: registry.switchByIcon,
                            installed: Self.isInstalledBuild)
        }
    }

    private func perform(_ body: @escaping @Sendable (SwitchStore) throws -> Snapshot) async throws -> Snapshot {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                continuation.resume(with: Result {
                    if let store { return try body(store) }
                    let newStore = try SwitchStore()
                    store = newStore
                    return try body(newStore)
                })
            }
        }
    }

    private static func isInstalledBuild(_ id: String) -> Bool {
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: id)
        guard apps.count == 1, let url = apps.first?.bundleURL,
              url.path.hasPrefix("/Applications/") else { return false }
        var code: SecStaticCode?
        var info: CFDictionary?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code,
              SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
              == errSecSuccess,
              let fields = info as? [String: Any] else { return false }
        return fields[kSecCodeInfoIdentifier as String] as? String == id &&
            fields[kSecCodeInfoTeamIdentifier as String] != nil
    }
    func restore() throws {
        try queue.sync { try store?.restore() }
    }
}
