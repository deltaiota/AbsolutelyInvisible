import Foundation

struct Snapshot: Sendable {
    var states: [String: Bool]
    var owned: Set<String>
}

/// All store access, including the termination barrier, runs on the same queue.
final class Visibility: Sendable {
    private let queue = DispatchQueue(label: "d.iota.AbsolutelyInvisible.visibility", qos: .userInitiated)
    private let store = Result { try SwitchStore() }

    func read(recover: Bool) async throws -> Snapshot {
        try await perform { store in
            if recover { try store.restore() }
            return try Snapshot(states: store.states(), owned: store.owned())
        }
    }

    func apply(_ changes: [String: Bool]) async throws -> Snapshot {
        try await perform { store in
            try store.apply(changes)
            return try Snapshot(states: store.states(), owned: store.owned())
        }
    }

    private func perform(_ body: @escaping @Sendable (SwitchStore) throws -> Snapshot) async throws -> Snapshot {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [store] in
                continuation.resume(with: Result { try body(store.get()) })
            }
        }
    }

    func restore() throws {
        try queue.sync { try store.get().restore() }
    }
}
