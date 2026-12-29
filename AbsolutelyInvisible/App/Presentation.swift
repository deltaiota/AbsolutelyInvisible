import Foundation

/// An arrival can be a new process or a status item returning within the same process.
/// A layout change, refresh or temporary reveal is not an arrival.
struct Presentation {
    private var applications: [String: Int32]?
    private var appeared: Set<String> = []
    private var deadlines: [String: ContinuousClock.Instant] = [:]
    private var overrides: [UUID: Bool] = [:]
    private var exclusive: UUID?

    private var matching: Set<UUID> = []
    private var foregroundID: String?
    private var runningIDs: Set<String> = []

    func triggered(by id: String, in section: BarSection) -> Bool {
        guard section.triggers[id] != nil, expanded(section), matching.contains(section.id) else { return false }
        return section.policy == .foreground ? foregroundID == id : section.policy == .running && runningIDs
            .contains(id)
    }

    mutating func running(_ ids: Set<String>, sections: [BarSection]) -> Bool {
        runningIDs = ids
        return evaluate(.running, sections: sections) { !ids.isDisjoint(with: $0.triggers.keys) }
    }

    var externalConnected = false
    private var grace: [UUID: ContinuousClock.Instant] = [:]

    var nextExpiry: ContinuousClock.Instant? {
        [deadlines.values.min(), grace.values.min()].compactMap(\.self).min()
    }

    mutating func activate(_ app: String, sections: [BarSection], now: ContinuousClock.Instant = .now) -> Bool {
        foregroundID = app
        return evaluate(.foreground, sections: sections, now: now) { $0.triggers[app] != nil }
    }

    mutating func evaluate(
        _ policy: DisplayPolicy,
        sections: [BarSection],
        now: ContinuousClock.Instant = .now,
        matchingRule: (BarSection) -> Bool
    ) -> Bool {
        var changed = false
        for section in sections where section.policy == policy {
            let id = section.id
            let matches = matchingRule(section) || (section.orDisplay && externalConnected)
            guard matches != matching.contains(id) else { continue }
            changed = true
            if matches {
                matching.insert(id)
                grace[id] = nil
                overrides[id] = nil
            } else {
                matching.remove(id)
                if overrides[id] == nil { grace[id] = now + .seconds(section.duration) }
                if overrides[id] == false { overrides[id] = nil }
            }
        }
        return changed
    }

    func waitingToHide(_ section: BarSection) -> Bool {
        grace[section.id] != nil && overrides[section.id] == nil
    }

    func expanded(_ section: BarSection) -> Bool {
        if let exclusive { return section.id == exclusive }
        let automatic = section.policy == .always || (section.policy.conditional &&
            (matching.contains(section.id) || grace[section.id] != nil))
        return section.policy != .searchOnly && (overrides[section.id] ?? automatic)
    }

    mutating func selectExclusively(_ section: BarSection) {
        guard section.policy != .searchOnly else { return }
        exclusive = exclusive == section.id ? nil : section.id
    }

    mutating func toggle(_ section: BarSection, members: [BarItem]) {
        guard section.policy != .searchOnly else { return }
        let active = members.contains { appeared.contains($0.id) || deadlines[$0.id] != nil }
        overrides[section.id] = !(expanded(section) || active)
        grace[section.id] = nil
        if section.policy.conditional, !matching.contains(section.id), overrides[section.id] == false {
            overrides[section.id] = nil
        }
        for item in members { reset(item.id) }
    }

    func isTemporaryExpansion(_ section: BarSection) -> Bool {
        if let exclusive { return exclusive == section.id }
        return section.policy != .always && section.policy != .searchOnly && overrides[section.id] == true
    }

    mutating func finish(_ section: BarSection) {
        if exclusive == section.id { exclusive = nil; return }
        if isTemporaryExpansion(section) { overrides[section.id] = nil }
    }

    mutating func endExpansions() {
        exclusive = nil
        overrides = overrides.filter { !$0.value }
    }

    mutating func reset(_ id: String) {
        appeared.remove(id)
        deadlines[id] = nil
    }

    mutating func changed(_ section: BarSection, members: [BarItem]) {
        if exclusive == section.id { exclusive = nil }
        matching.remove(section.id)
        grace[section.id] = nil
        overrides[section.id] = nil
        for item in members { reset(item.id) }
    }

    mutating func observe(
        items: [BarItem],
        sections: [BarSection],
        now: ContinuousClock.Instant = .now
    ) {
        if let exclusive, !items.contains(where: { $0.manageable && $0.sectionID == exclusive }) {
            self.exclusive = nil
        }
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
            case .always, .onDemand, .searchOnly, .foreground, .running, .externalDisplay:
                break
            }
        }
    }

    mutating func armNextAppearance(_ item: BarItem, pid: Int32, sections: [BarSection]) -> Bool {
        guard item.manageable, !item.visible, item.processIdentifier == pid, applications?[item.id] == pid,
              sections.contains(where: { $0.id == item.sectionID && $0.policy == .whenAppearing })
        else { return false }
        return appeared.insert(item.id).inserted
    }

    mutating func expire(at now: ContinuousClock.Instant) {
        deadlines = deadlines.filter { $0.value > now }
        grace = grace.filter { $0.value > now }
    }

    func hidden(
        _ items: [BarItem],
        sections: [BarSection],
        revealing: String?,
        suspended: Set<String>
    ) -> Set<String> {
        // Apply exclusivity before automatic appearances, including ungrouped and pinned icons.
        if let exclusive {
            return Set(items.compactMap { item in
                guard item.manageable, item.sectionID != exclusive, item.id != revealing,
                      !suspended.contains(item.id) else { return nil }
                return item.id
            })
        }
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
