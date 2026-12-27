import Foundation

/// One aggregate per (menu, foreground app), never a log of searches or individual events.
struct MenuUsage: Codable {
    private struct Weight: Codable {
        let menu: String
        let context: String?
        let lastUse: Date
        let count: Double

        func value(at now: Date) -> Double {
            let age = max(0, now.timeIntervalSince(lastUse))
            guard age < MenuUsage.lifetime else { return 0 }
            return count * exp2(-age / (7 * 86400))
        }
    }

    private var weights: [Weight] = []
    private static let capacity = 128
    private static let lifetime: TimeInterval = 56 * 86400

    init(recent: [String] = [], now: Date = .now) {
        for (rank, id) in recent.prefix(5).enumerated() where !weights.contains(where: { $0.menu == id }) {
            weights.append(Weight(menu: id, context: nil, lastUse: now, count: 1 / Double(rank + 1)))
        }
    }

    func recentMenus(now: Date = .now) -> [String] {
        var ids: [String] = []
        for weight in weights.sorted(by: { $0.lastUse > $1.lastUse }) where weight.value(at: now) > 0 {
            if !ids.contains(weight.menu) { ids.append(weight.menu) }
            if ids.count == 5 { break }
        }
        return ids
    }

    mutating func record(_ menu: String, context: String?, now: Date = .now) {
        weights.removeAll { now.timeIntervalSince($0.lastUse) >= Self.lifetime }
        var count = 1.0
        if let index = weights.firstIndex(where: { $0.menu == menu && $0.context == context }) {
            count += weights.remove(at: index).value(at: now)
        }
        if weights.count >= Self.capacity { weights.removeFirst(weights.count - Self.capacity + 1) }
        weights.append(Weight(menu: menu, context: context, lastUse: now, count: min(count, 8)))
    }

    mutating func forget(_ ids: Set<String>) -> Bool {
        let before = weights.count
        weights.removeAll { ids.contains($0.menu) || $0.context.map(ids.contains) == true }
        return weights.count != before
    }

    func scores(context: String?, now: Date = .now, prioritizeRecent: Bool = false) -> [String: Double] {
        var result: [String: Double] = [:]
        var boosted = Set<String>()
        // Records are appended on use. Only the latest context gets the short-term bonus.
        for weight in weights.reversed() {
            let value = weight.value(at: now)
            guard value > 0 else { continue }
            let related = context != nil && weight.context == context
            result[weight.menu, default: 0] += value * (related ? 4 : 1)
            if prioritizeRecent {
                let age = max(0, now.timeIntervalSince(weight.lastUse))
                if age < 3600, boosted.insert(weight.menu).inserted {
                    result[weight.menu, default: 0] += 2 * (1 - age / 3600)
                }
            }
        }
        return result
    }
}
