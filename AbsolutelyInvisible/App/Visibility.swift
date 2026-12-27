import Foundation

extension Snapshot {
    func changesToApply(off: Set<String>, resuming: Set<String>) -> [String: Bool] {
        var changes: [String: Bool] = [:]
        for id in owned.subtracting(off) where states[id] == false { changes[id] = true }
        for id in resuming where states[id] == true { changes[id] = true }
        for id in off where states[id] == true { changes[id] = false }
        return changes
    }
}

struct Snapshot: Sendable {
    var states: [String: Bool]
    var owned: Set<String>
    var released: Set<String> = []
}

/// All store access, including the termination barrier, runs on the same queue.
final class Visibility: @unchecked Sendable {
    private let queue = DispatchQueue(label: "d.iota.AbsolutelyInvisible.visibility", qos: .userInitiated)
    /// Queue-confined. A second instance can acquire the writer lock on a later refresh.
    private var store: SwitchStore?

    func read(recover: Bool) async throws -> Snapshot {
        try await perform { store in
            let state = try store.snapshot(recover: recover)
            return Snapshot(states: state.states, owned: state.owned, released: state.released)
        }
    }

    func apply(_ changes: [String: Bool], resuming: Set<String>) async throws -> Snapshot {
        try await perform { store in
            let state = try store.apply(changes, resuming: resuming)
            return Snapshot(states: state.states, owned: state.owned, released: state.released)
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

    func restore() throws {
        try queue.sync { try store?.restore() }
    }
}
