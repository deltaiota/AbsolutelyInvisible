import Foundation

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

    func apply(_ changes: [String: Bool]) async throws -> Snapshot {
        try await perform { store in
            let state = try store.apply(changes)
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
