import Foundation

final class MemoryPreferences: @unchecked Sendable {
    enum Fault {
        case beforeWrite
        case afterWrite
    }

    private let lock = NSLock()
    private var data: Data
    var fault: Fault?

    init(_ values: [String: Bool]) {
        self.data = Self.encode(values)
    }

    func read() -> Data {
        lock.lock()
        defer { lock.unlock() }
        return data
    }

    func set(_ values: [String: Bool]) {
        lock.lock()
        data = Self.encode(values)
        lock.unlock()
    }

    func replace(_ expected: Data, with replacement: Data) throws {
        lock.lock()
        defer { lock.unlock() }
        guard data == expected else { throw SwitchStore.StoreError.concurrentChange }
        if fault == .beforeWrite { throw SwitchStore.StoreError.concurrentChange }
        data = replacement
        if fault == .afterWrite { throw SwitchStore.StoreError.concurrentChange }
    }

    private static func encode(_ values: [String: Bool]) -> Data {
        var contents: [Any] = []
        for (identifier, value) in values.sorted(by: { $0.key < $1.key }) {
            contents.append(["bundle": ["_0": identifier]])
            contents.append(["isAllowed": value])
        }
        do {
            return try PropertyListSerialization.data(fromPropertyList: contents, format: .binary, options: 0)
        } catch {
            preconditionFailure("Invalid preference fixture: \(error)")
        }
    }
}
