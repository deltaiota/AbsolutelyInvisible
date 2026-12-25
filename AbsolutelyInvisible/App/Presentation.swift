import Foundation

/// Runtime policy is separate from persisted rules. A different PID is a new appearance,
/// while a layout change, refresh, or temporary reveal is not.
struct Presentation {
    private var applications: [String: Int32]?
    private var appeared: Set<String> = []
    private var deadlines: [String: ContinuousClock.Instant] = [:]
    private var overrides: [UUID: Bool] = [:]

    var nextExpiry: ContinuousClock.Instant? { deadlines.values.min() }

    func expanded(_ section: BarSection) -> Bool {
        section.policy != .searchOnly && (overrides[section.id] ?? (section.policy == .always))
    }

    mutating func toggle(_ section: BarSection, members: [BarItem]) {
        guard section.policy != .searchOnly else { return }
        let active = members.contains { appeared.contains($0.id) || deadlines[$0.id] != nil }
        overrides[section.id] = !(expanded(section) || active)
        for item in members { reset(item.id) }
    }

    mutating func reset(_ id: String) {
        appeared.remove(id)
        deadlines[id] = nil
    }

    mutating func changed(_ section: BarSection, members: [BarItem]) {
        overrides[section.id] = nil
        for item in members { reset(item.id) }
    }

    mutating func observe(
        items: [BarItem],
        sections: [BarSection],
        now: ContinuousClock.Instant = .now
    ) {
        let live = Dictionary(uniqueKeysWithValues: items.lazy.map { ($0.id, $0.processIdentifier) })
        defer { applications = live }
        guard let previous = applications else { return }
        for id in previous.keys where live[id] == nil { reset(id) }
        for item in items where live[item.id] != previous[item.id] {
            reset(item.id)
            guard let section = sections.first(where: { $0.id == item.sectionID }) else { continue }
            switch section.policy {
            case .whenAppearing:
                appeared.insert(item.id)
            case .temporarily:
                deadlines[item.id] = now.advanced(by: .seconds(max(1, section.duration)))
            case .always, .onDemand, .searchOnly:
                break
            }
        }
    }

    mutating func expire(at now: ContinuousClock.Instant) {
        deadlines = deadlines.filter { $0.value > now }
    }

    func hidden(
        _ items: [BarItem],
        sections: [BarSection],
        revealing: String?,
        suspended: Set<String>
    ) -> Set<String> {
        let collapsed = Dictionary(uniqueKeysWithValues: sections.lazy.filter { !expanded($0) }.map { (
            $0.id,
            $0.policy
        ) })
        return Set(items.compactMap { item in
            guard item.manageable, item.id != revealing, !suspended.contains(item.id),
                  let group = item.sectionID, let policy = collapsed[group] else { return nil }
            if policy != .searchOnly, appeared.contains(item.id) || deadlines[item.id] != nil { return nil }
            return item.id
        })
    }
}
